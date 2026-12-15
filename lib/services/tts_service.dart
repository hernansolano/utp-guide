import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

/// Texto a voz en español con el motor del sistema, por un canal nativo
/// propio (`utp_guide/tts`):
///
/// - Android: `TextToSpeech` en `android/app/.../TtsChannel.kt`.
/// - iOS: `AVSpeechSynthesizer` en `ios/Runner/AppDelegate.swift`.
///
/// Reemplaza a flutter_tts (2026-12-15): la app solo necesita configurar,
/// hablar y detener, y el plugin bloqueaba el Kotlin integrado de AGP 9. Todo
/// ocurre en el dispositivo; no hay llamadas de red.
///
/// Uso típico:
/// ```dart
/// final tts = TtsService();
/// await tts.hablar('Gira a la izquierda');
/// ```
///
/// Una nueva llamada a [hablar] interrumpe la locución anterior, así las
/// instrucciones no se solapan cuando el usuario avanza rápido entre pasos.
/// Mientras habla, el sistema baja el volumen de la música en lugar de
/// pausarla (modo de indicaciones de navegación).
class TtsService {
  TtsService({@visibleForTesting MethodChannel? canal})
      : _canal = canal ?? const MethodChannel('utp_guide/tts');

  final MethodChannel _canal;
  Future<bool>? _inicializacion;

  /// True si el motor respondió y hay una voz en español; false si no (sin
  /// motor, sin voz en español, o plataforma sin canal como la web). Null
  /// antes del primer intento.
  ///
  /// Cuando es false, [hablar] retorna sin lanzar: la voz es un accesorio y
  /// la navegación funciona sin ella.
  bool? _disponible;
  bool? get disponible => _disponible;

  /// Idioma de la voz elegida por el sistema (p. ej. `es-MX`), o null.
  String? _idioma;
  String? get idioma => _idioma;

  /// 1.0 = velocidad normal del motor. Se deja normal: las instrucciones son
  /// cortas y el usuario las oye mientras camina.
  static const _velocidad = 1.0;

  /// 1.0 = tono natural; subirlo o bajarlo suena artificial.
  static const _tono = 1.0;

  /// Volumen relativo dentro del rango del sistema.
  static const _volumen = 1.0;

  /// Configura el motor una sola vez (las llamadas concurrentes esperan la
  /// misma inicialización).
  Future<bool> _asegurarInicializado() =>
      _inicializacion ??= _inicializar();

  Future<bool> _inicializar() async {
    try {
      _idioma = await _canal.invokeMethod<String>('configurar', {
        'velocidad': _velocidad,
        'tono': _tono,
        'volumen': _volumen,
      });
      _disponible = _idioma != null;
      if (!_disponible!) {
        debugPrint('[TtsService] Sin voz en español en este dispositivo');
      }
    } on MissingPluginException {
      // Web o una plataforma sin canal nativo: la app sigue sin voz.
      debugPrint('[TtsService] Texto a voz no disponible en esta plataforma');
      _disponible = false;
    } on PlatformException catch (e) {
      debugPrint('[TtsService] El motor de voz falló al configurar: $e');
      _disponible = false;
    }
    return _disponible!;
  }

  /// Lee [texto] en voz alta, interrumpiendo cualquier locución en curso. Si
  /// el motor no está disponible no hace nada (sin lanzar).
  Future<void> hablar(String texto) async {
    if (texto.trim().isEmpty) return;
    if (!await _asegurarInicializado()) return;
    try {
      final ok = await _canal.invokeMethod<bool>('hablar', {'texto': texto});
      if (ok != true) debugPrint('[TtsService] El motor no aceptó: "$texto"');
    } on PlatformException catch (e) {
      debugPrint('[TtsService] falló hablar(): $e');
    }
  }

  /// Detiene la locución en curso (p. ej. al salir de la navegación).
  Future<void> detener() async {
    if (_disponible != true) return;
    try {
      await _canal.invokeMethod<void>('detener');
    } on PlatformException catch (e) {
      debugPrint('[TtsService] falló detener(): $e');
    }
  }

  void dispose() {
    detener();
  }
}
