import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "UtpGuideTts") {
      TtsChannel.register(with: registrar)
    }
  }
}

/// Texto a voz con `AVSpeechSynthesizer` (en el dispositivo, sin red).
///
/// Reemplaza a flutter_tts. Mismo canal y métodos que `TtsChannel.kt`:
/// - `configurar` {velocidad, tono, volumen} → idioma elegido o nil.
/// - `hablar` {texto} → true si quedó encolado (interrumpe la locución anterior).
/// - `detener` → nil.
///
/// La sesión de audio usa el modo de indicaciones de voz: baja el volumen de
/// la música mientras habla y lo devuelve al terminar.
final class TtsChannel: NSObject, FlutterPlugin, AVSpeechSynthesizerDelegate {
  private let synth = AVSpeechSynthesizer()
  private var voz: AVSpeechSynthesisVoice?
  /// Locución en curso (ver `terminada`).
  private var actual: AVSpeechUtterance?
  private var velocidad: Float = 1.0
  private var tono: Float = 1.0
  private var volumen: Float = 1.0

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "utp_guide/tts", binaryMessenger: registrar.messenger())
    let instancia = TtsChannel()
    instancia.synth.delegate = instancia
    registrar.addMethodCallDelegate(instancia, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "configurar":
      velocidad = Float(args["velocidad"] as? Double ?? 1.0)
      tono = Float(args["tono"] as? Double ?? 1.0)
      volumen = Float(args["volumen"] as? Double ?? 1.0)
      voz = TtsChannel.elegirVoz()
      result(voz?.language)
    case "hablar":
      let texto = (args["texto"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !texto.isEmpty else {
        result(false)
        return
      }
      if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
      activarSesion()
      let u = AVSpeechUtterance(string: texto)
      u.voice = voz
      // 1.0 = velocidad normal del sistema (AVSpeechUtteranceDefaultSpeechRate).
      u.rate = min(max(AVSpeechUtteranceDefaultSpeechRate * velocidad,
                       AVSpeechUtteranceMinimumSpeechRate),
                   AVSpeechUtteranceMaximumSpeechRate)
      u.pitchMultiplier = tono
      u.volume = volumen
      actual = u
      synth.speak(u)
      result(true)
    case "detener":
      synth.stopSpeaking(at: .immediate)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Prefiere español latinoamericano (la app usa español neutro).
  private static func elegirVoz() -> AVSpeechSynthesisVoice? {
    for codigo in ["es-MX", "es-US", "es-419", "es-ES"] {
      if let v = AVSpeechSynthesisVoice(language: codigo) { return v }
    }
    return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("es") }
  }

  private func activarSesion() {
    let sesion = AVAudioSession.sharedInstance()
    do {
      try sesion.setCategory(
        .playback, mode: .voicePrompt,
        options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
      try sesion.setActive(true)
    } catch {
      NSLog("[UtpGuideTts] No se pudo activar la sesión de audio: \(error)")
    }
  }

  private func soltarSesion() {
    do {
      try AVAudioSession.sharedInstance().setActive(
        false, options: .notifyOthersOnDeactivation)
    } catch {
      NSLog("[UtpGuideTts] No se pudo liberar la sesión de audio: \(error)")
    }
  }

  // Solo la locución vigente suelta la sesión: al cortar una frase con otra,
  // el aviso de cancelación de la anterior llega cuando la nueva ya empezó.
  func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
    terminada(u)
  }

  func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
    terminada(u)
  }

  private func terminada(_ u: AVSpeechUtterance) {
    guard u === actual else { return }
    actual = nil
    soltarSesion()
  }
}
