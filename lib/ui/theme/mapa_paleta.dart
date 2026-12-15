import 'package:material_ui/material_ui.dart';

import '../../models/recinto.dart';
import '../../models/tipo_nodo.dart';
import 'app_theme.dart';

/// Paleta del mapa, separada de la de la interfaz.
///
/// Criterio: el plano es un fondo tranquilo y casi neutro; el color fuerte
/// queda reservado para lo que importa en el momento (la ruta, el destino y
/// el punto del usuario). Los recintos se distinguen por un matiz suave, no
/// por saturación, para que nada compita con la ruta.
///
/// En oscuro el edificio es una "losa" más clara que el fondo (si no, el
/// contorno del piso se pierde) y los recintos van un escalón por encima de
/// los pasillos.
@immutable
class MapaPaleta {
  /// Fuera del edificio.
  final Color fondo;

  /// Puntos de la retícula del fondo (1 cada 2 m).
  final Color reticula;

  /// Sombra suave bajo el edificio.
  final Color sombra;

  /// Pasillos y vestíbulos (lo caminable).
  final Color circulacion;

  /// Muros (tinte del SVG).
  final Color muros;

  final Color salon;
  final Color oficina;
  final Color bano;
  final Color vertical; // escaleras y ascensor
  final Color servicio;
  final Color balcon;

  /// Texto de las etiquetas y su halo (para leerse sobre cualquier relleno).
  final Color texto;
  final Color textoSuave;
  final Color halo;

  /// Recinto seleccionado o destino.
  final Color resaltado;

  /// Texto sobre [resaltado] (la pastilla del recinto seleccionado).
  final Color sobreResaltado;

  final Color ruta;

  /// Borde de la ruta: la separa de los rellenos.
  final Color rutaBorde;

  /// Tramo ya recorrido.
  final Color rutaRecorrida;

  final Color destino;
  final Color usuario;

  /// Tintas de los íconos (fondo del distintivo = superficie).
  final Color tintaOficina;
  final Color tintaServicios; // baños, bebederos
  final Color tintaVertical; // escaleras, ascensor
  final Color tintaAcceso; // entradas y salidas
  final Color tintaComida;
  final Color superficieIcono;

  const MapaPaleta({
    required this.fondo,
    required this.reticula,
    required this.sombra,
    required this.circulacion,
    required this.muros,
    required this.salon,
    required this.oficina,
    required this.bano,
    required this.vertical,
    required this.servicio,
    required this.balcon,
    required this.texto,
    required this.textoSuave,
    required this.halo,
    required this.resaltado,
    required this.sobreResaltado,
    required this.ruta,
    required this.rutaBorde,
    required this.rutaRecorrida,
    required this.destino,
    required this.usuario,
    required this.tintaOficina,
    required this.tintaServicios,
    required this.tintaVertical,
    required this.tintaAcceso,
    required this.tintaComida,
    required this.superficieIcono,
  });

  static const claro = MapaPaleta(
    fondo: Color(0xFFECEFF5),
    reticula: Color(0xFFD5DBE6),
    sombra: Color(0x260E1530),
    circulacion: Color(0xFFFFFFFF),
    muros: Color(0xFF5A6378),
    salon: Color(0xFFE6EDFA),
    oficina: Color(0xFFEEEAF7),
    bano: Color(0xFFE2F1F0),
    vertical: Color(0xFFF4EEE3),
    servicio: Color(0xFFE7EAF0),
    balcon: Color(0xFFE5F1E9),
    texto: Color(0xFF1A2240),
    textoSuave: Color(0xFF5A6378),
    halo: Color(0xE6FFFFFF),
    resaltado: Color(0xFF003087),
    sobreResaltado: Color(0xFFFFFFFF),
    ruta: Color(0xFF1F4FD1),
    rutaBorde: Color(0xFFFFFFFF),
    rutaRecorrida: Color(0xFFA9B6D3),
    destino: Color(0xFFE52713),
    usuario: Color(0xFF1F4FD1),
    tintaOficina: Color(0xFF6A4FC2),
    tintaServicios: Color(0xFF0E7C76),
    tintaVertical: Color(0xFF9A5B00),
    tintaAcceso: Color(0xFF1B7F4D),
    tintaComida: Color(0xFFC2410C),
    superficieIcono: Color(0xFFFFFFFF),
  );

  static const oscuro = MapaPaleta(
    fondo: Color(0xFF0B0F1C),
    reticula: Color(0xFF1E2538),
    sombra: Color(0x8C000000),
    circulacion: Color(0xFF212840),
    muros: Color(0xFF8A93AD),
    salon: Color(0xFF243052),
    oficina: Color(0xFF2B2A4A),
    bano: Color(0xFF1F3538),
    vertical: Color(0xFF332D24),
    servicio: Color(0xFF20263A),
    balcon: Color(0xFF1F3428),
    texto: Color(0xFFEDF0F7),
    textoSuave: Color(0xFFA3ACC4),
    halo: Color(0xD90B0F1C),
    resaltado: Color(0xFF9DB8FF),
    sobreResaltado: Color(0xFF0B0F1C),
    ruta: Color(0xFF8FB1FF),
    rutaBorde: Color(0xFF0B0F1C),
    rutaRecorrida: Color(0xFF4A5677),
    destino: Color(0xFFFF6B57),
    usuario: Color(0xFF8FB1FF),
    tintaOficina: Color(0xFFB7A3FF),
    tintaServicios: Color(0xFF5CC9C0),
    tintaVertical: Color(0xFFE9B25A),
    tintaAcceso: Color(0xFF4CCB86),
    tintaComida: Color(0xFFFF9A5C),
    superficieIcono: Color(0xFF262D44),
  );

  static MapaPaleta of(BuildContext context) => context.isDark ? oscuro : claro;

  Color rellenoDe(TipoRecinto t) => switch (t) {
    TipoRecinto.salon => salon,
    TipoRecinto.oficina => oficina,
    TipoRecinto.bano => bano,
    TipoRecinto.escalera || TipoRecinto.ascensor => vertical,
    TipoRecinto.servicio => servicio,
    TipoRecinto.balcon => balcon,
  };

  /// Color de acento de un tipo de nodo (íconos, leyenda, fichas).
  Color tintaDe(TipoNodo t) => switch (t) {
    TipoNodo.salon => ruta,
    TipoNodo.oficina => tintaOficina,
    TipoNodo.bano || TipoNodo.bebedero => tintaServicios,
    TipoNodo.escalera || TipoNodo.ascensor => tintaVertical,
    TipoNodo.entrada => tintaAcceso,
    TipoNodo.comedor => tintaComida,
    TipoNodo.interseccion || TipoNodo.marcadorAr => textoSuave,
  };

  /// Ícono de un tipo de nodo, el mismo en el mapa, la leyenda y las fichas.
  static IconData iconoDe(TipoNodo t) => switch (t) {
    TipoNodo.salon => Icons.school_rounded,
    TipoNodo.oficina => Icons.work_outline_rounded,
    TipoNodo.bano => Icons.wc_rounded,
    TipoNodo.escalera => Icons.stairs_rounded,
    TipoNodo.ascensor => Icons.elevator_rounded,
    TipoNodo.bebedero => Icons.water_drop_rounded,
    TipoNodo.comedor => Icons.restaurant_rounded,
    TipoNodo.entrada => Icons.door_front_door_rounded,
    TipoNodo.interseccion || TipoNodo.marcadorAr => Icons.place_rounded,
  };

  @override
  bool operator ==(Object other) =>
      other is MapaPaleta && other.fondo == fondo && other.ruta == ruta;

  @override
  int get hashCode => Object.hash(fondo, ruta);
}
