import 'dart:math';
import 'dart:ui' show PathMetric;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../models/nodo.dart';
import '../../models/position.dart';
import '../theme/mapa_paleta.dart';
import 'recintos_painter.dart';

// Capas dinámicas del mapa. Todas dibujan en el rectángulo del mapa (el
// `AspectRatio` de MapView) y mantienen grosores y tamaños CONSTANTES EN
// PANTALLA dividiendo por el zoom de la cámara.

Offset _aBox(double x, double y, Size size, Size mapaSize) =>
    Offset(x * size.width / mapaSize.width, y * size.height / mapaSize.height);

/// Ruta de navegación: línea continua con borde, flechas que avanzan en el
/// sentido de la marcha y el pin del destino.
///
/// Con posición del usuario, la ruta arranca en su proyección sobre la
/// polilínea: lo que queda atrás se pinta apagado (progreso) y lo que falta,
/// con el color de la ruta. [entrada] (0→1) dibuja la ruta desde el origen
/// al aparecer y deja caer el pin al final; [flujo] (0→1 en bucle) desplaza
/// las flechas.
class RutaPainter extends CustomPainter {
  final List<Nodo> ruta;
  final ValueListenable<Offset?> usuario; // metros, ya interpolado
  final Size mapaSize;
  final MapaPaleta paleta;
  final ValueListenable<double> zoom;
  final Animation<double> entrada;
  final Animation<double> flujo;

  RutaPainter({
    required this.ruta,
    required this.usuario,
    required this.mapaSize,
    required this.paleta,
    required this.zoom,
    required this.entrada,
    required this.flujo,
  }) : super(repaint: Listenable.merge([usuario, zoom, entrada, flujo]));

  static const double _anchoLinea = 5;
  static const double _anchoBorde = 8.5;
  static const double _separacionFlechas = 34;

  /// Distancia (m) a partir de la cual el usuario se considera fuera de la
  /// ruta y se une a ella con un trazo punteado.
  static const double _desvioMetros = 1.0;

  Paint _trazo(double ancho, Color color) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = ancho
    ..color = color;

  @override
  void paint(Canvas canvas, Size size) {
    if (ruta.isEmpty) return;
    final z = zoom.value;
    final nodos = [for (final n in ruta) _aBox(n.x, n.y, size, mapaSize)];
    final destino = nodos.last;
    final t = entrada.value;

    // Corte de progreso: proyección del usuario sobre la ruta.
    var pendientes = nodos;
    Offset? usuarioBox;
    Offset? corte;
    final u = usuario.value;
    if (u != null && nodos.length >= 2) {
      usuarioBox = _aBox(u.dx, u.dy, size, mapaSize);
      final (indice, proyeccion) = _proyectar(usuarioBox, nodos);
      corte = proyeccion;
      pendientes = [proyeccion, ...nodos.sublist(indice + 1)];

      // Tramo recorrido, apagado y más fino.
      final recorrido = Path()
        ..addPolygon([...nodos.sublist(0, indice + 1), proyeccion], false);
      canvas.drawPath(recorrido, _trazo(3 / z, paleta.rutaRecorrida));
    }

    if (pendientes.length >= 2) {
      final metricas = (Path()..addPolygon(pendientes, false))
          .computeMetrics()
          .toList();
      if (metricas.isNotEmpty) {
        final metrica = metricas.first;
        final largo = metrica.length * Curves.easeInOutCubic.transform(t);
        final visible = metrica.extractPath(0, largo);
        canvas.drawPath(visible, _trazo(_anchoBorde / z, paleta.rutaBorde));
        canvas.drawPath(visible, _trazo(_anchoLinea / z, paleta.ruta));
        _pintarFlechas(canvas, metrica, largo, z);
      }
    }

    // Usuario lejos de la ruta: unirlo con un punteado discreto.
    if (usuarioBox != null && corte != null) {
      final pxPorM = size.width / mapaSize.width;
      if ((usuarioBox - corte).distance > _desvioMetros * pxPorM) {
        _pintarPunteado(canvas, usuarioBox, corte, z);
      }
    }

    // Origen (sin posición BLE, la ruta arranca en la entrada).
    if (u == null && nodos.length > 1) {
      final o = nodos.first;
      canvas.drawCircle(o, 6.5 / z, Paint()..color = paleta.rutaBorde);
      canvas.drawCircle(o, 4.5 / z, _trazo(2.5 / z, paleta.ruta));
    }

    // Pin del destino: cae con un leve rebote al terminar de dibujarse la ruta.
    final tPin = ((t - 0.72) / 0.28).clamp(0.0, 1.0);
    if (tPin > 0) _pintarPin(canvas, destino, z, tPin);
  }

  /// Segmento más cercano a [p] y la proyección de [p] sobre él.
  static (int, Offset) _proyectar(Offset p, List<Offset> pts) {
    var mejor = (0, pts.first);
    var mejorD = double.infinity;
    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final ab = pts[i + 1] - a;
      final l2 = ab.distanceSquared;
      final k = l2 == 0
          ? 0.0
          : (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / l2).clamp(0.0, 1.0);
      final q = a + ab * k;
      final d = (p - q).distanceSquared;
      if (d < mejorD) {
        mejorD = d;
        mejor = (i, q);
      }
    }
    return mejor;
  }

  void _pintarPunteado(Canvas canvas, Offset a, Offset b, double z) {
    final pincel = _trazo(2 / z, paleta.ruta.withValues(alpha: 0.7));
    final total = (b - a).distance;
    final dir = (b - a) / total;
    final guion = 4 / z;
    final hueco = 4 / z;
    for (double s = 0; s < total; s += guion + hueco) {
      canvas.drawLine(a + dir * s, a + dir * min(s + guion, total), pincel);
    }
  }

  void _pintarFlechas(Canvas canvas, PathMetric m, double largo, double z) {
    final paso = _separacionFlechas / z;
    final tam = 3.2 / z;
    final pincel = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 1.7 / z
      ..color = paleta.rutaBorde.withValues(alpha: 0.95);
    // Sin flechas en el último tramo: ahí manda el pin.
    final limite = largo - 18 / z;
    for (double s = paso * (0.5 + flujo.value); s < limite; s += paso) {
      final tg = m.getTangentForOffset(s);
      if (tg == null) continue;
      final d = tg.vector;
      final n = Offset(-d.dy, d.dx);
      final punta = tg.position + d * (tam * 0.6);
      canvas.drawPath(
        Path()
          ..moveTo(
            punta.dx - d.dx * tam + n.dx * tam,
            punta.dy - d.dy * tam + n.dy * tam,
          )
          ..lineTo(punta.dx, punta.dy)
          ..lineTo(
            punta.dx - d.dx * tam - n.dx * tam,
            punta.dy - d.dy * tam - n.dy * tam,
          ),
        pincel,
      );
    }
  }

  void _pintarPin(Canvas canvas, Offset punta, double z, double tPin) {
    final caida = Curves.easeOutBack.transform(tPin);
    canvas.save();
    canvas.translate(punta.dx, punta.dy);
    canvas.scale(1 / z);

    // Sombra en el piso: crece a medida que el pin "aterriza".
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 14 * tPin, height: 5 * tPin),
      Paint()
        ..color = paleta.sombra
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );

    canvas.translate(0, -(1 - caida) * 16);
    const r = 11.0;
    const alto = 30.0;
    final gota = Path()
      ..moveTo(0, 0)
      ..cubicTo(-4, -8, -r, -alto + r + 4, -r, -alto + r)
      ..arcToPoint(
        const Offset(r, -alto + r),
        radius: const Radius.circular(r),
        largeArc: true,
      )
      ..cubicTo(r, -alto + r + 4, 4, -8, 0, 0)
      ..close();
    canvas.drawPath(
      gota.shift(const Offset(0, 1.5)),
      Paint()
        ..color = paleta.sombra
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(gota, Paint()..color = paleta.destino);
    canvas.drawPath(
      gota,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = paleta.rutaBorde.withValues(alpha: 0.9),
    );
    canvas.drawCircle(
      const Offset(0, -alto + r),
      4.2,
      Paint()..color = Colors.white,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(RutaPainter old) =>
      old.ruta != ruta ||
      old.usuario != usuario ||
      old.mapaSize != mapaSize ||
      old.paleta != paleta ||
      old.zoom != zoom ||
      old.entrada != entrada ||
      old.flujo != flujo;
}

/// Punto del usuario: disco con borde blanco, halo de ~1,5 m (la
/// incertidumbre típica del posicionamiento) y un pulso que respira.
/// [posicion] ya viene interpolada por MapView (el punto se desliza entre
/// lecturas en vez de saltar).
class UsuarioPainter extends CustomPainter {
  final ValueListenable<Offset?> posicion; // metros
  final Size mapaSize;
  final MapaPaleta paleta;
  final ValueListenable<double> zoom;
  final Animation<double> pulso;

  UsuarioPainter({
    required this.posicion,
    required this.mapaSize,
    required this.paleta,
    required this.zoom,
    required this.pulso,
  }) : super(repaint: Listenable.merge([posicion, zoom, pulso]));

  static const double _haloMetros = 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final p = posicion.value;
    if (p == null) return;
    final z = zoom.value;
    final c = _aBox(p.dx, p.dy, size, mapaSize);
    final pxPorM = size.width / mapaSize.width;

    // Halo en metros (crece con el zoom), con un mínimo visible.
    final halo = max(_haloMetros * pxPorM, 16 / z);
    canvas.drawCircle(
      c,
      halo,
      Paint()..color = paleta.usuario.withValues(alpha: 0.12),
    );

    // Pulso: un anillo que se expande y se desvanece.
    final t = pulso.value;
    canvas.drawCircle(
      c,
      (9 + 20 * Curves.easeOutCubic.transform(t)) / z,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 / z
        ..color = paleta.usuario.withValues(alpha: 0.45 * (1 - t)),
    );

    canvas.drawCircle(
      c.translate(0, 1 / z),
      10 / z,
      Paint()
        ..color = paleta.sombra
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawCircle(c, 9 / z, Paint()..color = Colors.white);
    canvas.drawCircle(c, 6.5 / z, Paint()..color = paleta.usuario);
  }

  @override
  bool shouldRepaint(UsuarioPainter old) =>
      old.posicion != posicion ||
      old.mapaSize != mapaSize ||
      old.paleta != paleta ||
      old.zoom != zoom ||
      old.pulso != pulso;
}

/// Puntos de interés sin recinto propio (entradas, bebederos, comedores):
/// distintivos con ícono, de tamaño constante en pantalla.
class PoisPainter extends CustomPainter {
  final List<Nodo> pois;
  final String? resaltadoId;
  final Size mapaSize;
  final MapaPaleta paleta;
  final ValueListenable<double> zoom;
  final EtiquetasRecintosCache cache;

  PoisPainter({
    required this.pois,
    required this.resaltadoId,
    required this.mapaSize,
    required this.paleta,
    required this.zoom,
    required this.cache,
  }) : super(repaint: zoom);

  @override
  void paint(Canvas canvas, Size size) {
    if (pois.isEmpty) return;
    final z = zoom.value;
    // Vista muy lejana: los distintivos solo estorban.
    if (size.width / mapaSize.width * z < 4.5 && resaltadoId == null) return;
    for (final poi in pois) {
      final c = _aBox(poi.x, poi.y, size, mapaSize);
      final destacado = poi.id == resaltadoId;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.scale(1 / z);
      if (destacado) {
        canvas.drawCircle(
          Offset.zero,
          22,
          Paint()..color = paleta.resaltado.withValues(alpha: 0.16),
        );
      }
      pintarDistintivo(
        canvas,
        Offset.zero,
        radio: destacado ? 14 : 11,
        icono: MapaPaleta.iconoDe(poi.tipo),
        tinta: destacado ? paleta.resaltado : paleta.tintaDe(poi.tipo),
        superficie: paleta.superficieIcono,
        sombra: paleta.sombra,
        cache: cache,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(PoisPainter old) =>
      old.pois != pois ||
      old.resaltadoId != resaltadoId ||
      old.mapaSize != mapaSize ||
      old.paleta != paleta ||
      old.zoom != zoom;
}

/// Traza de calibración (Ajustes → Desarrollador): polilínea ámbar con la
/// opacidad creciendo hacia el punto más reciente.
class TrazaPainter extends CustomPainter {
  final List<Position> traza;
  final Size mapaSize;
  final ValueListenable<double> zoom;

  TrazaPainter({
    required this.traza,
    required this.mapaSize,
    required this.zoom,
  }) : super(repaint: zoom);

  static const _color = Color(0xFFF59E0B);

  @override
  void paint(Canvas canvas, Size size) {
    if (traza.length < 2) return;
    final z = zoom.value;
    final path = Path();
    final inicio = _aBox(traza.first.x, traza.first.y, size, mapaSize);
    path.moveTo(inicio.dx, inicio.dy);
    for (int i = 1; i < traza.length; i++) {
      final p = _aBox(traza[i].x, traza[i].y, size, mapaSize);
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = _color
        ..strokeWidth = 2.5 / z
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );
    final punto = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < traza.length; i++) {
      final p = _aBox(traza[i].x, traza[i].y, size, mapaSize);
      final alpha = 0.35 + 0.65 * (i / max(traza.length - 1, 1));
      canvas.drawCircle(
        p,
        2.5 / z,
        punto..color = _color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(TrazaPainter old) =>
      old.traza != traza || old.mapaSize != mapaSize || old.zoom != zoom;
}
