/// Una voz en español instalada en el teléfono, tal como la informa el
/// motor de texto a voz (ver `TtsService`).
class VozSistema {
  /// Identificador del sistema (p. ej. `es-us-x-sfb-local` en Android o
  /// `com.apple.voice.enhanced.es-MX.Paulina` en iOS).
  final String id;

  /// Nombre propio de la voz ("Paulina"). Solo iOS lo tiene; en Android es
  /// null y la voz se muestra como "Voz 1", "Voz 2"…
  final String? nombre;

  /// Etiqueta BCP-47: `es-US`, `es-MX`, `es-ES`…
  final String idioma;

  /// 1 = normal, 2 = alta (iOS "mejorada"), 3 = muy alta (iOS "premium").
  final int calidad;

  /// False si el motor necesita internet para usarla.
  final bool sinConexion;

  /// True si es la que el sistema usaría para su idioma.
  final bool predeterminada;

  const VozSistema({
    required this.id,
    required this.idioma,
    this.nombre,
    this.calidad = 1,
    this.sinConexion = true,
    this.predeterminada = false,
  });

  factory VozSistema.fromMap(Map<Object?, Object?> m) => VozSistema(
        id: m['id'] as String,
        nombre: m['nombre'] as String?,
        idioma: m['idioma'] as String,
        calidad: m['calidad'] as int? ?? 1,
        sinConexion: m['sinConexion'] as bool? ?? true,
        predeterminada: m['predeterminada'] as bool? ?? false,
      );

  static const _regiones = {
    '419': 'Latinoamérica',
    'US': 'Estados Unidos',
    'MX': 'México',
    'ES': 'España',
    'AR': 'Argentina',
    'CO': 'Colombia',
    'CL': 'Chile',
    'PE': 'Perú',
    'VE': 'Venezuela',
    'PA': 'Panamá',
  };

  String get _region => idioma.replaceAll('_', '-').split('-').last;

  /// "México", "Estados Unidos"… o la etiqueta tal cual si no se conoce.
  String get region => _regiones[_region.toUpperCase()] ?? idioma;

  bool get esDeEspana => _region.toUpperCase() == 'ES';

  /// Voces utilizables, de la mejor a la peor: solo las que funcionan sin
  /// conexión, primero por calidad y después prefiriendo las
  /// latinoamericanas (la app habla español neutro) y la que el sistema
  /// trae por defecto. El id desempata para que el orden sea estable.
  static List<VozSistema> ordenar(Iterable<VozSistema> voces) =>
      voces.where((v) => v.sinConexion).toList()
        ..sort((a, b) {
          var c = b.calidad.compareTo(a.calidad);
          if (c == 0) c = _unoCero(a.esDeEspana) - _unoCero(b.esDeEspana);
          if (c == 0) {
            c = _unoCero(b.predeterminada) - _unoCero(a.predeterminada);
          }
          return c != 0 ? c : a.id.compareTo(b.id);
        });

  static int _unoCero(bool b) => b ? 1 : 0;
}
