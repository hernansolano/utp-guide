import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../models/recinto.dart';
import '../theme/mapa_paleta.dart';

/// Capa BASE del plano, estática: sombra del edificio, pasillos y recintos
/// rellenos por tipo (el fondo con retícula lo pinta MapView fuera de la
/// cámara, para que cubra toda la pantalla). Va debajo del SVG (que solo trae
/// muros) y dentro de un `RepaintBoundary`: solo se repinta si cambia el
/// tema o el plano, nunca por una lectura BLE ni por una animación.
class PlanoBasePainter extends CustomPainter {
  final PlanoRecintos plano;
  final Size mapaSize;
  final MapaPaleta paleta;

  PlanoBasePainter({
    required this.plano,
    required this.mapaSize,
    required this.paleta,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / mapaSize.width, size.height / mapaSize.height);

    if (plano.estaVacio) {
      canvas.restore();
      return;
    }

    // Huella del edificio: pasillos + recintos. Su sombra difusa separa la
    // losa del fondo (clave en modo oscuro).
    final huella = Path();
    for (final poli in plano.circulacion) {
      huella.addPolygon(poli, true);
    }
    for (final r in plano.recintos) {
      if (r.tienePoligono) huella.addPolygon(r.poligono, true);
    }
    canvas.drawPath(
      huella.shift(const Offset(0, 0.35)),
      Paint()
        ..color = paleta.sombra
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.9),
    );

    final relleno = Paint()..style = PaintingStyle.fill;
    relleno.color = paleta.circulacion;
    for (final poli in plano.circulacion) {
      canvas.drawPath(Path()..addPolygon(poli, true), relleno);
    }
    for (final r in plano.recintos) {
      if (!r.tienePoligono) continue;
      relleno.color = paleta.rellenoDe(r.tipo);
      canvas.drawPath(Path()..addPolygon(r.poligono, true), relleno);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(PlanoBasePainter old) =>
      old.plano != plano || old.mapaSize != mapaSize || old.paleta != paleta;
}

/// Resaltado del recinto seleccionado o del destino. Aparece con un fundido
/// ([aparicion] de 0 a 1) y un anillo que se asienta sobre el contorno. El
/// grosor del contorno es constante en pantalla (se divide por el zoom).
class RecintoResaltadoPainter extends CustomPainter {
  final Recinto? recinto;
  final Size mapaSize;
  final MapaPaleta paleta;
  final Animation<double> aparicion;
  final ValueListenable<double> zoom;

  RecintoResaltadoPainter({
    required this.recinto,
    required this.mapaSize,
    required this.paleta,
    required this.aparicion,
    required this.zoom,
  }) : super(repaint: Listenable.merge([aparicion, zoom]));

  @override
  void paint(Canvas canvas, Size size) {
    final r = recinto;
    final t = aparicion.value;
    if (r == null || !r.tienePoligono || t <= 0) return;
    final z = zoom.value;
    final sx = size.width / mapaSize.width;
    final sy = size.height / mapaSize.height;
    final path = Path()
      ..addPolygon([
        for (final p in r.poligono) Offset(p.dx * sx, p.dy * sy),
      ], true);

    canvas.drawPath(
      path,
      Paint()..color = paleta.resaltado.withValues(alpha: 0.16 * t),
    );
    // Anillo exterior que se cierra hacia el contorno al aparecer.
    final asentado = Curves.easeOutCubic.transform(t);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = (2 + 10 * (1 - asentado)) / z
        ..color = paleta.resaltado.withValues(alpha: 0.22 * t),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2.2 / z
        ..color = paleta.resaltado.withValues(alpha: t),
    );
  }

  @override
  bool shouldRepaint(RecintoResaltadoPainter old) =>
      old.recinto != recinto ||
      old.mapaSize != mapaSize ||
      old.paleta != paleta ||
      old.aparicion != aparicion ||
      old.zoom != zoom;
}

/// Capa de ETIQUETAS y SÍMBOLOS, encima del SVG.
///
/// Las etiquetas tienen **tamaño constante en pantalla** (se contra-escalan
/// con el zoom de la cámara) y solo se dibujan si caben dentro de su
/// recinto: al alejarse quedan solo las de los salones grandes; al acercarse
/// aparecen todas y, con espacio, el nombre completo debajo del código.
/// Baños, escaleras y ascensores llevan un distintivo con ícono (se
/// reconocen antes que una palabra). Escucha [zoom] directamente para
/// repintarse durante el pinch sin reconstruir el árbol de widgets.
class RecintosEtiquetasPainter extends CustomPainter {
  final PlanoRecintos plano;
  final Size mapaSize;
  final MapaPaleta paleta;
  final String? resaltadoId;
  final ValueListenable<double> zoom;
  final EtiquetasRecintosCache cache;

  RecintosEtiquetasPainter({
    required this.plano,
    required this.mapaSize,
    required this.paleta,
    required this.zoom,
    required this.cache,
    this.resaltadoId,
  }) : super(repaint: zoom);

  /// Zoom de pantalla (px por metro) a partir del cual se muestran las
  /// etiquetas de texto de los símbolos (escaleras, ascensor, baños).
  static const double _pxPorMetroTextoSimbolo = 14;

  /// Por debajo de este zoom los símbolos se dibujan más chicos…
  static const double _pxPorMetroSimboloCompleto = 7;

  /// …y por debajo de este no se dibujan (vista del piso completo o la
  /// vista previa del Home): ahí solo estorban.
  static const double _pxPorMetroSimboloMinimo = 4.5;

  @override
  void paint(Canvas canvas, Size size) {
    if (plano.estaVacio) return;
    final z = zoom.value;
    final pxPorM = size.width / mapaSize.width;
    final pxPorMPantalla = pxPorM * z;
    Offset aBox(Offset m) =>
        Offset(m.dx * pxPorM, m.dy * size.height / mapaSize.height);

    for (final r in plano.recintos) {
      final destacado = r.id == resaltadoId;
      final centro = aBox(r.etiqueta);

      if (_esSimbolo(r.tipo)) {
        if (pxPorMPantalla < _pxPorMetroSimboloMinimo && !destacado) continue;
        _pintarSimbolo(canvas, r, centro, z, pxPorMPantalla, destacado);
        continue;
      }

      final et = cache.de(r, paleta);
      if (et == null || !r.tienePoligono) continue;
      final anchoPantalla = r.limites.width * pxPorMPantalla * 0.9;
      final altoPantalla = r.limites.height * pxPorMPantalla * 0.8;
      final principal = destacado ? et.principalDestacada : et.principal;
      if (!destacado &&
          (principal.width > anchoPantalla ||
              principal.height > altoPantalla)) {
        continue;
      }
      final secundaria = et.secundaria;
      final conNombre =
          secundaria != null &&
          secundaria.width <= anchoPantalla &&
          principal.height + secundaria.height + 2 <= altoPantalla;

      final alto = principal.height + (conNombre ? secundaria.height + 2 : 0);
      canvas.save();
      canvas.translate(centro.dx, centro.dy);
      canvas.scale(1 / z);
      principal.paint(canvas, Offset(-principal.width / 2, -alto / 2));
      if (conNombre) {
        secundaria.paint(
          canvas,
          Offset(-secundaria.width / 2, -alto / 2 + principal.height + 2),
        );
      }
      canvas.restore();
    }
  }

  static bool _esSimbolo(TipoRecinto t) =>
      t == TipoRecinto.bano ||
      t == TipoRecinto.escalera ||
      t == TipoRecinto.ascensor;

  void _pintarSimbolo(
    Canvas canvas,
    Recinto r,
    Offset centro,
    double z,
    double pxPorMPantalla,
    bool destacado,
  ) {
    final tipoNodo = r.tipo.tipoNodo;
    if (tipoNodo == null) return;
    final completo = pxPorMPantalla >= _pxPorMetroSimboloCompleto;
    final radio = destacado ? 14.0 : (completo ? 11.0 : 8.0);
    final tinta = destacado ? paleta.resaltado : paleta.tintaDe(tipoNodo);

    canvas.save();
    canvas.translate(centro.dx, centro.dy);
    canvas.scale(1 / z);
    pintarDistintivo(
      canvas,
      Offset.zero,
      radio: radio,
      icono: MapaPaleta.iconoDe(tipoNodo),
      tinta: tinta,
      superficie: paleta.superficieIcono,
      sombra: paleta.sombra,
      cache: cache,
    );
    if (pxPorMPantalla >= _pxPorMetroTextoSimbolo || destacado) {
      final et = cache.de(r, paleta);
      final texto = et?.principal;
      if (texto != null) {
        cache.pintarConHalo(
          canvas,
          r,
          paleta,
          Offset(-texto.width / 2, radio + 3),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(RecintosEtiquetasPainter old) =>
      old.plano != plano ||
      old.mapaSize != mapaSize ||
      old.paleta != paleta ||
      old.resaltadoId != resaltadoId ||
      old.zoom != zoom;
}

/// Distintivo circular con ícono (baños, escaleras, entradas…), en
/// coordenadas de pantalla: el llamador ya contra-escaló el canvas.
void pintarDistintivo(
  Canvas canvas,
  Offset centro, {
  required double radio,
  required IconData icono,
  required Color tinta,
  required Color superficie,
  required Color sombra,
  required EtiquetasRecintosCache cache,
}) {
  canvas.drawCircle(
    centro.translate(0, 1),
    radio + 1,
    Paint()
      ..color = sombra
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
  );
  canvas.drawCircle(centro, radio, Paint()..color = superficie);
  canvas.drawCircle(
    centro,
    radio - 0.75,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = tinta,
  );
  final glifo = cache.icono(icono, tinta, radio * 1.15);
  glifo.paint(canvas, centro - Offset(glifo.width / 2, glifo.height / 2));
}

/// Textos e íconos ya maquetados. Maquetar ~70 textos en cada frame del
/// pinch (o en cada lectura BLE, que reconstruye el mapa) es caro; el
/// [MapView] guarda una instancia y solo la invalida al cambiar el tema.
class EtiquetasRecintosCache {
  final Map<Recinto, EtiquetaRecinto?> _porRecinto = {};
  final Map<Recinto, TextPainter> _halos = {};
  final Map<(IconData, Color, double), TextPainter> _iconos = {};
  MapaPaleta? _paleta;

  void _validar(MapaPaleta paleta) {
    if (_paleta != paleta) {
      _porRecinto.clear();
      _halos.clear();
      _iconos.clear();
      _paleta = paleta;
    }
  }

  EtiquetaRecinto? de(Recinto r, MapaPaleta paleta) {
    _validar(paleta);
    return _porRecinto.putIfAbsent(r, () => _maquetar(r, paleta));
  }

  TextPainter icono(IconData icono, Color color, double tam) {
    return _iconos.putIfAbsent(
      (icono, color, tam),
      () => TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icono.codePoint),
          style: TextStyle(
            fontFamily: icono.fontFamily,
            package: icono.fontPackage,
            fontSize: tam,
            color: color,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
  }

  /// Pinta la etiqueta principal de [r] con un halo del color del fondo,
  /// para que se lea aunque caiga sobre un muro o sobre la ruta.
  void pintarConHalo(Canvas canvas, Recinto r, MapaPaleta paleta, Offset o) {
    final et = de(r, paleta);
    if (et == null) return;
    final halo = _halos.putIfAbsent(
      r,
      () => TextPainter(
        text: TextSpan(
          text: r.etiquetaCorta,
          style: _estilo(10.5, FontWeight.w700, null).copyWith(
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3
              ..strokeJoin = StrokeJoin.round
              ..color = paleta.halo,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
    halo.paint(canvas, o);
    et.simbolo.paint(canvas, o);
  }

  /// Libera los textos (p. ej. al desmontar el mapa).
  void limpiar() {
    _porRecinto.clear();
    _halos.clear();
    _iconos.clear();
  }

  static TextStyle _estilo(double tam, FontWeight peso, Color? color) =>
      GoogleFonts.plusJakartaSans(
        fontSize: tam,
        fontWeight: peso,
        color: color,
        height: 1.1,
        letterSpacing: tam >= 11 ? -0.1 : 0,
      );

  static EtiquetaRecinto? _maquetar(Recinto r, MapaPaleta p) {
    final texto = r.etiquetaCorta;
    if (texto == null) return null;
    TextPainter tp(
      String s,
      double tam,
      FontWeight peso,
      Color color, {
      double? ancho,
      int lineas = 1,
    }) => TextPainter(
      text: TextSpan(text: s, style: _estilo(tam, peso, color)),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: lineas,
      ellipsis: '…',
    )..layout(maxWidth: ancho ?? double.infinity);

    // El nombre completo solo suma si dice algo que el código no dice
    // ("Aula 1-129" debajo de "1-129" es ruido).
    final nombreAporta =
        r.tipo != TipoRecinto.bano &&
        r.nombre != texto &&
        !r.nombre.contains(texto) &&
        !(r.codigo != null && r.nombre.contains(r.codigo!));
    return EtiquetaRecinto(
      principal: tp(texto, 11, FontWeight.w700, p.texto),
      principalDestacada: tp(texto, 13, FontWeight.w800, p.resaltado),
      simbolo: tp(texto, 10.5, FontWeight.w700, p.textoSuave),
      secundaria: nombreAporta
          ? tp(
              r.nombre,
              9.5,
              FontWeight.w500,
              p.textoSuave,
              ancho: 120,
              lineas: 2,
            )
          : null,
    );
  }
}

/// Textos maquetados de un recinto: la etiqueta corta (normal, resaltada y
/// bajo un símbolo) y el nombre completo, que solo se muestra si cabe.
class EtiquetaRecinto {
  final TextPainter principal;
  final TextPainter principalDestacada;
  final TextPainter simbolo;
  final TextPainter? secundaria;
  const EtiquetaRecinto({
    required this.principal,
    required this.principalDestacada,
    required this.simbolo,
    this.secundaria,
  });
}

/// Recinto con ese id, o null.
Recinto? recintoPorId(PlanoRecintos plano, String? id) {
  if (id == null) return null;
  for (final r in plano.recintos) {
    if (r.id == id) return r;
  }
  return null;
}
