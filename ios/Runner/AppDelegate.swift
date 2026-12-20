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
/// - `voces` → voces en español instaladas ({id, nombre, idioma, calidad,
///   sinConexion, predeterminada}); quién es la mejor lo decide `TtsService`.
/// - `hablar` {texto, voz} → true si quedó encolado (interrumpe la locución
///   anterior). Sin `voz`, o si ya no está instalada, usa la del idioma.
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
    case "voces":
      result(TtsChannel.listarVoces())
    case "hablar":
      let texto = (args["texto"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !texto.isEmpty else {
        result(false)
        return
      }
      if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
      activarSesion()
      let u = AVSpeechUtterance(string: texto)
      u.voice =
        (args["voz"] as? String).flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? voz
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

  /// Todas funcionan sin conexión. Se omiten las de Eloquence (sintetizador
  /// antiguo, muy robótico): iOS las informa con la misma calidad que las
  /// compactas y podrían salir elegidas.
  private static func listarVoces() -> [[String: Any]] {
    let porDefecto = elegirVoz()?.identifier
    return AVSpeechSynthesisVoice.speechVoices()
      .filter {
        $0.language.hasPrefix("es") && !$0.identifier.hasPrefix("com.apple.eloquence")
      }
      .map { (v) -> [String: Any] in
        var calidad = 1
        if v.quality == .enhanced { calidad = 2 }
        if #available(iOS 16.0, *), v.quality == .premium { calidad = 3 }
        return [
          "id": v.identifier,
          "nombre": v.name,
          "idioma": v.language,
          "calidad": calidad,
          "sinConexion": true,
          "predeterminada": v.identifier == porDefecto,
        ]
      }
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
