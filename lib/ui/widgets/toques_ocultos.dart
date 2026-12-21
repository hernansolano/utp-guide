/// Cuenta toques seguidos para los accesos ocultos: 7 en el logo del inicio
/// abren el Modo Investigador y 7 en «Versión» (Ajustes) activan las opciones
/// de desarrollador. No se descubre por accidente: con más de 2 s entre dos
/// toques, la cuenta empieza de nuevo.
class ToquesOcultos {
  static const _necesarios = 7;
  static const _pausaMaxima = Duration(seconds: 2);

  int _cuenta = 0;
  DateTime? _ultimo;

  /// Registra un toque. Devuelve true en el que completa la serie.
  bool registrar() {
    final ahora = DateTime.now();
    final ultimo = _ultimo;
    if (ultimo == null || ahora.difference(ultimo) > _pausaMaxima) _cuenta = 0;
    _ultimo = ahora;
    _cuenta++;
    if (_cuenta < _necesarios) return false;
    _cuenta = 0;
    return true;
  }
}
