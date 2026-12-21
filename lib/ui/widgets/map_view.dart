import 'dart:math';
import 'dart:ui' show PointMode;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../models/nodo.dart';
import '../../models/position.dart';
import '../../models/recinto.dart';
import '../theme/app_theme.dart';
import '../theme/mapa_paleta.dart';
import 'mapa_painter.dart';
import 'recintos_painter.dart';

/// Widget reutilizable de mapa con comportamiento estilo Google Maps:
/// pan, zoom, recentrar en el usuario, seguir al usuario, encuadrar
/// la ruta o un recinto. Mantiene coherencia perfecta entre el SVG de fondo
/// y lo dibujado encima usando un único rectángulo con [AspectRatio].
///
/// Capas, de abajo hacia arriba:
/// 1. Fondo con retícula (fuera de la cámara: cubre toda la pantalla).
/// 2. Base del plano: sombra del edificio, pasillos y recintos (estática).
/// 3. Muros (SVG, teñido con la paleta).
/// 4. Resaltado del recinto (aparece con fundido).
/// 5. Etiquetas y símbolos de recintos (tamaño constante en pantalla).
/// 6. Traza de calibración, puntos de interés, ruta y punto del usuario.
///
/// El widget es **stateless desde la perspectiva del consumidor**: toda
/// la información que necesita (mapa, ruta, posición del usuario) se
/// pasa por constructor y se reacciona vía `didUpdateWidget`. Para
/// disparar acciones imperativas (recentrar, encuadrar) se usa un
/// [MapViewController] opcional.
///
/// Todas las animaciones respetan `MediaQuery.disableAnimationsOf`.
///
/// Ver `docs/adr/0010-map-view-widget.md` para el razonamiento de
/// arquitectura.
class MapView extends StatefulWidget {
  /// Dimensiones del piso en metros (debe coincidir con `grafo.json`).
  final Size mapaSize;

  /// Ruta al SVG del piso. Si es null, solo se dibuja la ruta/dot sobre
  /// fondo neutral.
  final String? svgAsset;

  /// Nodos de la ruta a dibujar. Lista vacía = sin ruta.
  final List<Nodo> ruta;

  /// Posición actual del usuario en metros. Null = sin señal BLE.
  final Position? posicionUsuario;

  /// Posición del indicador objetivo (cruz roja). Se usa en modo
  /// simulación para mostrar dónde el usuario "soltó" el dedo. Null
  /// oculta el indicador.
  final Position? posicionTarget;

  /// Puntos de interés sin recinto propio (entradas, bebederos…), que se
  /// dibujan como distintivos con ícono.
  final List<Nodo> pois;

  /// ID del POI a destacar visualmente.
  final String? poiResaltadoId;

  /// Polilínea de posiciones capturadas por [TrazaService]. Si está
  /// vacía o tiene menos de 2 puntos, no se pinta nada.
  final List<Position> traza;

  /// Si true, se pueden hacer pan/zoom con gestos. En modo simulación
  /// se desactiva para que el gesto del dedo coloque la posición
  /// virtual en lugar de mover la cámara.
  final bool panZoomHabilitado;

  /// Nivel mínimo y máximo de zoom (multiplicador sobre el tamaño base).
  final double minZoom;
  final double maxZoom;

  /// Si se pasa, se notifica con las coordenadas en metros cuando el
  /// usuario toca el mapa. Con [panZoomHabilitado] = false (modo
  /// simulación) también se notifica al arrastrar.
  final ValueChanged<Offset>? onTapMundo;

  /// Controlador opcional para invocar operaciones de cámara
  /// imperativamente desde la pantalla padre.
  final MapViewController? controller;

  /// Recintos del piso (polígonos de salones, oficinas, baños y pasillos).
  /// Si el plano no está vacío, la app pinta los rellenos debajo del SVG y
  /// las etiquetas encima; el SVG solo aporta muros y detalle.
  final PlanoRecintos plano;

  /// Id del recinto a resaltar (seleccionado o destino de la ruta).
  final String? recintoResaltadoId;

  /// Cámara inicial: si true, encuadra la ruta; si no, el edificio
  /// completo acercado [acercamientoInicial] veces sobre su centro.
  final bool encuadrarRutaAlInicio;
  final double acercamientoInicial;

  /// Si true, el encuadre del edificio lo hace CUBRIR el área (recorta lo
  /// que sobre) en vez de caber entero: útil en tarjetas apaisadas como la
  /// vista previa del Home, donde "caber" deja franjas vacías.
  final bool cubrirAlInicio;

  /// Vista previa no interactiva (p. ej. la tarjeta del Home): sin gestos
  /// ni animaciones continuas.
  final bool estatico;

  const MapView({
    super.key,
    required this.mapaSize,
    this.svgAsset,
    this.ruta = const [],
    this.posicionUsuario,
    this.posicionTarget,
    this.panZoomHabilitado = true,
    this.minZoom = 0.8,
    this.maxZoom = 6.0,
    this.onTapMundo,
    this.controller,
    this.pois = const [],
    this.poiResaltadoId,
    this.traza = const [],
    this.plano = PlanoRecintos.vacio,
    this.recintoResaltadoId,
    this.encuadrarRutaAlInicio = false,
    this.acercamientoInicial = 1.0,
    this.cubrirAlInicio = false,
    this.estatico = false,
  });

  @override
  State<MapView> createState() => _MapViewState();
}

class _MapViewState extends State<MapView> with TickerProviderStateMixin {
  late final TransformationController _viewerController;

  /// Cámara: interpola entre dos matrices.
  late final AnimationController _camara;
  Animation<Matrix4>? _animacionMatrix;

  /// La ruta se dibuja desde el origen al aparecer (0→1).
  late final AnimationController _entradaRuta;

  /// Desplazamiento de las flechas de la ruta (bucle).
  late final AnimationController _flujoRuta;

  /// Pulso del punto del usuario (bucle).
  late final AnimationController _pulso;

  /// Fundido del recinto resaltado.
  late final AnimationController _resaltado;

  /// Deslizamiento del punto del usuario entre lecturas.
  late final AnimationController _movUsuario;
  Offset? _usuarioDesde;
  Offset? _usuarioHasta;
  final ValueNotifier<Offset?> _usuarioVisible = ValueNotifier<Offset?>(null);

  /// Recinto que se está mostrando resaltado. Se conserva mientras se
  /// desvanece, aunque el widget ya no tenga id.
  Recinto? _recintoVisible;

  /// Tamaño del rectángulo del AspectRatio (donde realmente se dibuja
  /// el mapa). Se setea cuando el LayoutBuilder mide el espacio.
  Size? _boxSize;

  /// Tamaño del viewport (área disponible para el mapa, antes de
  /// aplicar la transformación). Se setea desde el LayoutBuilder externo.
  Size? _viewportSize;

  /// El encuadre inicial se hace UNA sola vez, cuando el layout entrega por
  /// primera vez un tamaño válido (antes de eso la cámara no puede calcular
  /// nada y el encuadre se perdía).
  bool _encuadreInicialHecho = false;

  /// Zoom actual, publicado aparte para que las capas se repinten durante el
  /// pinch sin reconstruir el árbol.
  final ValueNotifier<double> _zoom = ValueNotifier<double>(1.0);

  /// Textos e íconos maquetados (ver [EtiquetasRecintosCache]); sobrevive a
  /// los rebuilds por cada lectura BLE.
  final EtiquetasRecintosCache _etiquetasCache = EtiquetasRecintosCache();

  /// Huella del edificio en metros (unión de recintos y pasillos), para
  /// encuadrar el edificio y no el lienzo completo.
  Rect? _huella;

  bool _sinAnimaciones = false;

  @override
  void initState() {
    super.initState();
    _viewerController = TransformationController()
      ..addListener(() => _zoom.value = _zoomActual);
    _camara = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    )..addListener(_aplicarAnimacionMatrix);
    _entradaRuta = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _flujoRuta = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _pulso = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _resaltado =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 260),
        )..addStatusListener((s) {
          if (s == AnimationStatus.dismissed && mounted) {
            setState(() => _recintoVisible = null);
          }
        });
    _movUsuario = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 550),
    )..addListener(_aplicarMovUsuario);

    final p = widget.posicionUsuario;
    _usuarioVisible.value = p == null ? null : Offset(p.x, p.y);
    _recintoVisible = recintoPorId(widget.plano, widget.recintoResaltadoId);
    _huella = _calcularHuella(widget.plano);
    widget.controller?._bind(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sinAnimaciones =
        widget.estatico || MediaQuery.disableAnimationsOf(context);
    if (_recintoVisible != null) _resaltado.value = 1;
    if (widget.ruta.isNotEmpty && _entradaRuta.value == 0) {
      _animarEntradaRuta();
    }
    _actualizarBucles();
  }

  @override
  void dispose() {
    widget.controller?._unbind(this);
    _viewerController.dispose();
    _camara.dispose();
    _entradaRuta.dispose();
    _flujoRuta.dispose();
    _pulso.dispose();
    _resaltado.dispose();
    _movUsuario.dispose();
    _usuarioVisible.dispose();
    _zoom.dispose();
    _etiquetasCache.limpiar();
    super.dispose();
  }

  @override
  void didUpdateWidget(MapView old) {
    super.didUpdateWidget(old);

    if (widget.controller != old.controller) {
      old.controller?._unbind(this);
      widget.controller?._bind(this);
    }
    if (widget.plano != old.plano) _huella = _calcularHuella(widget.plano);

    if (widget.posicionUsuario != old.posicionUsuario) {
      _moverPuntoUsuario(widget.posicionUsuario);
    }

    if (_rutaNueva(old.ruta, widget.ruta)) _animarEntradaRuta();

    if (widget.recintoResaltadoId != old.recintoResaltadoId ||
        widget.plano != old.plano) {
      final nuevo = recintoPorId(widget.plano, widget.recintoResaltadoId);
      if (nuevo != null) {
        _recintoVisible = nuevo;
        _sinAnimaciones ? _resaltado.value = 1 : _resaltado.forward(from: 0);
      } else if (_recintoVisible != null) {
        _sinAnimaciones ? _resaltado.value = 0 : _resaltado.reverse();
      }
    }

    _actualizarBucles();

    // Modo "seguir al usuario": cuando la posición cambia y el modo
    // está activo, animar la cámara hacia la nueva posición.
    if (widget.controller != null &&
        widget.controller!.siguiendoUsuario &&
        widget.posicionUsuario != null &&
        widget.posicionUsuario != old.posicionUsuario) {
      _recentrarEnUsuario(animado: true);
    }
  }

  // ─── Animaciones de contenido ─────────────────────────────────────────────

  /// Una ruta se "dibuja" de nuevo solo si es otra ruta: otro destino, o
  /// pasa por nodos que la anterior no tenía (p. ej. al cambiar a modo
  /// accesible). El re-enrutado al caminar recorta la misma ruta y no la
  /// vuelve a animar.
  static bool _rutaNueva(List<Nodo> antes, List<Nodo> ahora) {
    if (ahora.isEmpty) return false;
    if (antes.isEmpty || antes.last.id != ahora.last.id) return true;
    final ids = {for (final n in antes) n.id};
    return ahora.any((n) => !ids.contains(n.id));
  }

  void _animarEntradaRuta() {
    if (_sinAnimaciones) {
      _entradaRuta.value = 1;
    } else {
      _entradaRuta.forward(from: 0);
    }
  }

  /// Los bucles (flechas y pulso) solo corren si hay algo que animar.
  void _actualizarBucles() {
    void bucle(AnimationController c, bool activo) {
      if (activo && !_sinAnimaciones) {
        if (!c.isAnimating) c.repeat();
      } else if (c.isAnimating) {
        c.stop();
      }
    }

    bucle(_flujoRuta, widget.ruta.length > 1);
    bucle(_pulso, widget.posicionUsuario != null);
  }

  void _moverPuntoUsuario(Position? p) {
    if (p == null) {
      _movUsuario.stop();
      _usuarioVisible.value = null;
      return;
    }
    final destino = Offset(p.x, p.y);
    final actual = _usuarioVisible.value;
    if (actual == null || _sinAnimaciones) {
      _usuarioVisible.value = destino;
      return;
    }
    _usuarioDesde = actual;
    _usuarioHasta = destino;
    _movUsuario.forward(from: 0);
  }

  void _aplicarMovUsuario() {
    final desde = _usuarioDesde;
    final hasta = _usuarioHasta;
    if (desde == null || hasta == null) return;
    _usuarioVisible.value = Offset.lerp(
      desde,
      hasta,
      Curves.easeOutCubic.transform(_movUsuario.value),
    );
  }

  void _aplicarAnimacionMatrix() {
    if (_animacionMatrix != null) {
      _viewerController.value = _animacionMatrix!.value;
    }
  }

  static Rect? _calcularHuella(PlanoRecintos plano) {
    Rect? r;
    void sumar(Rect b) => r = r == null ? b : r!.expandToInclude(b);
    for (final rec in plano.recintos) {
      if (rec.tienePoligono) sumar(rec.limites);
    }
    for (final poli in plano.circulacion) {
      if (poli.isEmpty) continue;
      var b = Rect.fromPoints(poli.first, poli.first);
      for (final p in poli) {
        b = b.expandToInclude(Rect.fromPoints(p, p));
      }
      sumar(b);
    }
    return r;
  }

  // ─── Operaciones de cámara (llamadas desde MapViewController) ──────────────

  /// Centra la cámara en la posición del usuario.
  ///
  /// Si [zoomDeseado] se especifica, también ajusta el zoom. Si no, mantiene
  /// el zoom actual. Si no hay posición del usuario disponible, no hace nada.
  void _recentrarEnUsuario({double? zoomDeseado, bool animado = true}) {
    if (widget.posicionUsuario == null) return;
    _moverCamaraA(
      Offset(widget.posicionUsuario!.x, widget.posicionUsuario!.y),
      zoomDeseado: zoomDeseado,
      animado: animado,
    );
  }

  /// Encuadra la cámara para que toda la ruta sea visible, con un
  /// padding cómodo alrededor. Si la ruta está vacía, encuadra todo el mapa.
  void _encuadrarRuta({bool animado = true}) {
    if (widget.ruta.isEmpty) {
      _encuadrarTodo(animado: animado);
      return;
    }

    double minX = widget.ruta.first.x;
    double maxX = widget.ruta.first.x;
    double minY = widget.ruta.first.y;
    double maxY = widget.ruta.first.y;
    for (final n in widget.ruta) {
      minX = min(minX, n.x);
      maxX = max(maxX, n.x);
      minY = min(minY, n.y);
      maxY = max(maxY, n.y);
    }

    _encuadrarBoundingBox(
      minX - _paddingMetros,
      minY - _paddingMetros,
      maxX + _paddingMetros,
      maxY + _paddingMetros,
      animado: animado,
    );
  }

  /// Muestra el piso completo.
  void _encuadrarTodo({bool animado = true}) {
    _animarMatrix(Matrix4.identity(), animado: animado);
  }

  /// Encuadre inicial de exploración: el edificio, acercado
  /// [MapView.acercamientoInicial] veces sobre su centro.
  void _encuadrarEdificio({bool animado = true}) {
    final huella = _huella;
    final box = _boxSize;
    final vp = _viewportSize;
    if (huella == null || box == null || vp == null) {
      _encuadrarTodo(animado: animado);
      return;
    }
    final pxPorM = box.width / widget.mapaSize.width;
    final ajuste = (widget.cubrirAlInicio ? max<double> : min<double>)(
      vp.width / (huella.width * pxPorM),
      vp.height / (huella.height * pxPorM),
    );
    _moverCamaraA(
      huella.center,
      zoomDeseado: ajuste * widget.acercamientoInicial,
      animado: animado,
    );
  }

  /// Vuela hasta un rectángulo en metros (un recinto): lo deja centrado en
  /// el área visible que queda sobre [margenInferior] px (la ficha), a un
  /// zoom en que se lee con su contexto. No aleja si ya estaba más cerca,
  /// salvo que el recinto no quepa.
  void _enfocar(Rect metros, {double margenInferior = 0, bool animado = true}) {
    final box = _boxSize;
    final vp = _viewportSize;
    if (box == null || vp == null || box.width <= 0) return;
    final base = box.width / widget.mapaSize.width; // px/m con zoom 1
    final altoUtil = max(vp.height - margenInferior, vp.height * 0.4);

    final pxObjetivo = [
      0.42 * vp.width / max(metros.width, 1),
      0.42 * altoUtil / max(metros.height, 1),
      _pxPorMetroEnfoque,
    ].reduce(min);
    final pxCabe = min(
      0.9 * vp.width / max(metros.width, 1),
      0.9 * altoUtil / max(metros.height, 1),
    );
    final pxActual = base * _zoomActual;
    final px = min(max(pxObjetivo, pxActual), pxCabe);

    final zoom = (px / base).clamp(widget.minZoom, _maxZoomEfectivo);
    // Desplaza el centro hacia abajo en el mundo para que el recinto quede
    // en el centro del área libre, no detrás de la ficha.
    final desplazo = (vp.height - altoUtil) / 2 / (base * zoom);
    _moverCamaraA(
      metros.center.translate(0, desplazo),
      zoomDeseado: zoom,
      animado: animado,
    );
  }

  /// Encuadra una bounding box en coordenadas mundiales (metros).
  void _encuadrarBoundingBox(
    double minX,
    double minY,
    double maxX,
    double maxY, {
    bool animado = true,
  }) {
    final box = _boxSize;
    final viewport = _viewportSize;
    if (box == null || viewport == null) return;

    final bboxW = max(maxX - minX, 0.1);
    final bboxH = max(maxY - minY, 0.1);
    final centerWorld = Offset((minX + maxX) / 2, (minY + maxY) / 2);

    // Convertir tamaño bbox a píxeles del box.
    final bboxBoxW = bboxW * box.width / widget.mapaSize.width;
    final bboxBoxH = bboxH * box.height / widget.mapaSize.height;

    // Escala para que la bbox quepa en el viewport (la menor de las dos),
    // con tope: una ruta corta no debe abrir con un acercamiento extremo.
    final pxPorM = box.width / widget.mapaSize.width;
    final zoomMax = _pxPorMetroEnfoque / pxPorM;
    final escala =
        (min(viewport.width / bboxBoxW, viewport.height / bboxBoxH) * 0.85)
            .clamp(widget.minZoom, max(zoomMax, widget.minZoom))
            .toDouble();

    _moverCamaraA(centerWorld, zoomDeseado: escala, animado: animado);
  }

  /// Mueve la cámara para que el punto mundial dado quede centrado
  /// en el viewport, con el zoom solicitado.
  void _moverCamaraA(
    Offset puntoMundo, {
    double? zoomDeseado,
    bool animado = true,
  }) {
    final box = _boxSize;
    final viewport = _viewportSize;
    if (box == null || viewport == null) return;
    // Guard contra layouts degenerados (tamaño 0): sin esto el matrix
    // resultante mandaba el contenido fuera de pantalla.
    if (box.width <= 0 ||
        box.height <= 0 ||
        viewport.width <= 0 ||
        viewport.height <= 0) {
      return;
    }

    // Mundo (metros) → pixel dentro de la ESCENA del InteractiveViewer.
    // El rectángulo del mapa (AspectRatio) está CENTRADO dentro del viewport
    // (Center), así que su origen no coincide con el de la escena: hay que
    // sumar el offset de centrado `(viewport - box) / 2`.
    final offsetX = (viewport.width - box.width) / 2;
    final offsetY = (viewport.height - box.height) / 2;
    final puntoEscena = Offset(
      puntoMundo.dx * box.width / widget.mapaSize.width + offsetX,
      puntoMundo.dy * box.height / widget.mapaSize.height + offsetY,
    );

    final escala = (zoomDeseado ?? _zoomActual).clamp(
      widget.minZoom,
      _maxZoomEfectivo,
    );

    // Matrix = translate(viewportCenter) * scale * translate(-puntoEscena):
    // el punto de la escena queda exactamente en el centro del viewport.
    final matrix = Matrix4.identity()
      ..translateByDouble(viewport.width / 2, viewport.height / 2, 0, 1)
      ..scaleByDouble(escala, escala, escala, 1)
      ..translateByDouble(-puntoEscena.dx, -puntoEscena.dy, 0, 1);

    _animarMatrix(matrix, animado: animado);
  }

  /// Zoom máximo real: el de [MapView.maxZoom], o más si el plano es tan
  /// grande que con ese zoom un salón no se alcanza a leer (el piso completo
  /// mide ~127 m: a 6x quedaría en ~18 px por metro en un teléfono). Se
  /// garantizan al menos [_pxPorMetroMinimo] px por metro. Lo fija [build].
  double _maxZoomEfectivo = 6.0;

  static const double _pxPorMetroMinimo = 30;

  /// Acercamiento al que llegan los encuadres automáticos (ruta, recinto):
  /// ~33 m de ancho en un teléfono. El pinch manual llega más lejos.
  static const double _pxPorMetroEnfoque = 12;

  /// Zoom actual leído del Matrix4 del InteractiveViewer.
  ///
  /// Asume escala uniforme y sin rotación (valido en este widget porque
  /// no exponemos rotación en la API).
  double get _zoomActual => _viewerController.value.getMaxScaleOnAxis();

  void _animarMatrix(Matrix4 destino, {bool animado = true}) {
    if (!animado || _sinAnimaciones) {
      _camara.stop();
      _viewerController.value = destino;
      return;
    }
    _animacionMatrix = Matrix4Tween(
      begin: _viewerController.value,
      end: destino,
    ).animate(CurvedAnimation(parent: _camara, curve: Curves.easeInOutCubic));
    _camara.forward(from: 0);
  }

  // ─── Gestos ────────────────────────────────────────────────────────────────

  /// Cuando el usuario empieza un pan/zoom manualmente se cancela cualquier
  /// vuelo de cámara y, si estábamos siguiendo al usuario, se deja de
  /// seguir (UX estilo Google Maps).
  void _onInicioGestoUsuario() {
    _camara.stop();
    final c = widget.controller;
    if (c != null && c.siguiendoUsuario) {
      c._setSiguiendoUsuario(false);
    }
  }

  void _notificarToque(Offset local) {
    final pos = _screenToMundo(local);
    if (pos != null) widget.onTapMundo!(pos);
  }

  /// Convierte un punto en coordenadas del box (donde se dibuja el
  /// mapa, antes de la transformación del InteractiveViewer) a metros.
  /// El GestureDetector vive dentro del hijo del InteractiveViewer, así que
  /// `localPosition` ya viene en coordenadas del box sea cual sea el zoom.
  Offset? _screenToMundo(Offset screenPos) {
    final box = _boxSize;
    if (box == null) return null;
    final x = (screenPos.dx / box.width) * widget.mapaSize.width;
    final y = (screenPos.dy / box.height) * widget.mapaSize.height;
    return Offset(
      x.clamp(0.0, widget.mapaSize.width),
      y.clamp(0.0, widget.mapaSize.height),
    );
  }

  void _quizasEncuadreInicial() {
    if (_encuadreInicialHecho) return;
    final box = _boxSize;
    final vp = _viewportSize;
    if (box == null || vp == null) return;
    if (box.width <= 0 || box.height <= 0 || vp.width <= 0 || vp.height <= 0) {
      return;
    }
    _encuadreInicialHecho = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.encuadrarRutaAlInicio && widget.ruta.isNotEmpty) {
        _encuadrarRuta(animado: false);
      } else {
        _encuadrarEdificio(animado: false);
      }
    });
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final paleta = MapaPaleta.of(context);
    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        final nuevoViewport = Size(
          viewportConstraints.maxWidth,
          viewportConstraints.maxHeight,
        );
        // Si el viewport cambió de forma notable (rotación u otro resize),
        // reencuadrar tras el frame: si no, la cámara conservaba el
        // transform de la orientación anterior y el mapa quedaba descuadrado.
        final cambioViewport =
            _viewportSize != null &&
            _encuadreInicialHecho &&
            ((_viewportSize!.width - nuevoViewport.width).abs() > 1 ||
                (_viewportSize!.height - nuevoViewport.height).abs() > 1);
        _viewportSize = nuevoViewport;
        if (cambioViewport) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _encuadrarEdificio(animado: false);
          });
        }

        // El AspectRatio garantiza que SVG y CustomPaint compartan el
        // mismo rectángulo.
        final mapaAspect = widget.mapaSize.width / widget.mapaSize.height;
        final anchoBox = min(
          nuevoViewport.width,
          nuevoViewport.height * mapaAspect,
        );
        final maxScale = _maxZoomEfectivo = anchoBox > 0
            ? max(
                widget.maxZoom,
                _pxPorMetroMinimo / (anchoBox / widget.mapaSize.width),
              )
            : widget.maxZoom;
        final altoBox = anchoBox / mapaAspect;

        return ColoredBox(
          color: paleta.fondo,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _ReticulaPainter(
                  camara: _viewerController,
                  color: paleta.reticula,
                  // 2 m en píxeles de la escena, y origen del plano en ella.
                  pasoEscena: 2 * anchoBox / widget.mapaSize.width,
                  origenEscena: Offset(
                    (nuevoViewport.width - anchoBox) / 2,
                    (nuevoViewport.height - altoBox) / 2,
                  ),
                ),
              ),
              InteractiveViewer(
                transformationController: _viewerController,
                panEnabled: widget.panZoomHabilitado && !widget.estatico,
                scaleEnabled: widget.panZoomHabilitado && !widget.estatico,
                minScale: widget.minZoom,
                maxScale: maxScale,
                boundaryMargin: const EdgeInsets.all(120),
                onInteractionStart: (_) => _onInicioGestoUsuario(),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: mapaAspect,
                    child: LayoutBuilder(
                      builder: (context, boxConstraints) {
                        _boxSize = Size(
                          boxConstraints.maxWidth,
                          boxConstraints.maxHeight,
                        );
                        _quizasEncuadreInicial();
                        return _buildMapaInterno(_boxSize!, paleta);
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Construye el contenido del rectángulo del mapa. El [GestureDetector]
  /// vive dentro del AspectRatio, así que solo captura toques **dentro del
  /// plano** y `localPosition` ya viene en coordenadas del box.
  Widget _buildMapaInterno(Size box, MapaPaleta paleta) {
    final conRecintos = !widget.plano.estaVacio;
    Widget contenido = Stack(
      fit: StackFit.expand,
      children: [
        if (conRecintos)
          RepaintBoundary(
            child: CustomPaint(
              painter: PlanoBasePainter(
                plano: widget.plano,
                mapaSize: widget.mapaSize,
                paleta: paleta,
              ),
              size: box,
            ),
          ),
        if (widget.svgAsset != null)
          RepaintBoundary(
            child: SvgPicture.asset(
              widget.svgAsset!,
              fit: BoxFit.fill,
              // Los SVG con recintos dibujan en `currentColor` para
              // seguir el tema; los demás traen colores fijos y lo ignoran.
              theme: SvgTheme(currentColor: paleta.muros),
            ),
          ),
        if (conRecintos)
          CustomPaint(
            painter: RecintoResaltadoPainter(
              recinto: _recintoVisible,
              mapaSize: widget.mapaSize,
              paleta: paleta,
              aparicion: _resaltado,
              zoom: _zoom,
            ),
            size: box,
          ),
        if (conRecintos)
          CustomPaint(
            painter: RecintosEtiquetasPainter(
              plano: widget.plano,
              mapaSize: widget.mapaSize,
              paleta: paleta,
              zoom: _zoom,
              cache: _etiquetasCache,
              resaltadoId: widget.recintoResaltadoId,
            ),
            size: box,
          ),
        if (widget.traza.length > 1)
          CustomPaint(
            painter: TrazaPainter(
              traza: widget.traza,
              mapaSize: widget.mapaSize,
              zoom: _zoom,
            ),
            size: box,
          ),
        if (widget.pois.isNotEmpty)
          CustomPaint(
            painter: PoisPainter(
              pois: widget.pois,
              resaltadoId: widget.poiResaltadoId,
              mapaSize: widget.mapaSize,
              paleta: paleta,
              zoom: _zoom,
              cache: _etiquetasCache,
            ),
            size: box,
          ),
        if (widget.ruta.isNotEmpty)
          CustomPaint(
            painter: RutaPainter(
              ruta: widget.ruta,
              usuario: _usuarioVisible,
              mapaSize: widget.mapaSize,
              paleta: paleta,
              zoom: _zoom,
              entrada: _entradaRuta,
              flujo: _flujoRuta,
            ),
            size: box,
          ),
        CustomPaint(
          painter: UsuarioPainter(
            posicion: _usuarioVisible,
            mapaSize: widget.mapaSize,
            paleta: paleta,
            zoom: _zoom,
            pulso: _pulso,
          ),
          size: box,
        ),
        if (widget.posicionTarget != null)
          _buildTargetIndicator(box, widget.posicionTarget!),
      ],
    );

    if (widget.onTapMundo != null && !widget.estatico) {
      contenido = widget.panZoomHabilitado
          // Con pan/zoom, solo un toque limpio selecciona: el recognizer de
          // tap pierde contra el de escala en cuanto el dedo se arrastra.
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _notificarToque(d.localPosition),
              child: contenido,
            )
          // Modo simulación: tocar o arrastrar coloca la posición virtual.
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _notificarToque(d.localPosition),
              onPanUpdate: (d) => _notificarToque(d.localPosition),
              child: contenido,
            );
    }

    return contenido;
  }

  Widget _buildTargetIndicator(Size box, Position target) {
    final px = target.x * box.width / widget.mapaSize.width;
    final py = target.y * box.height / widget.mapaSize.height;
    final color = context.colors.danger;
    return Positioned(
      left: px - 12,
      top: py - 12,
      child: IgnorePointer(
        child: CustomPaint(
          size: const Size(24, 24),
          painter: _TargetCruzPainter(color: color),
        ),
      ),
    );
  }

  /// Padding alrededor de la ruta al encuadrarla, en metros.
  static const double _paddingMetros = 3;
}

/// Retícula de puntos del fondo, pintada en coordenadas de PANTALLA para
/// cubrir todo el viewport (también fuera del plano) y moverse con la
/// cámara. Si los puntos quedan muy juntos, se ralea al doble de paso.
class _ReticulaPainter extends CustomPainter {
  final TransformationController camara;
  final Color color;
  final double pasoEscena;
  final Offset origenEscena;

  _ReticulaPainter({
    required this.camara,
    required this.color,
    required this.pasoEscena,
    required this.origenEscena,
  }) : super(repaint: camara);

  static const double _pasoMinimoPx = 14;

  @override
  void paint(Canvas canvas, Size size) {
    if (pasoEscena <= 0) return;
    final m = camara.value;
    final escala = m.getMaxScaleOnAxis();
    final t = m.getTranslation();
    var paso = pasoEscena * escala;
    while (paso < _pasoMinimoPx) {
      paso *= 2;
    }
    final origen = Offset(
      origenEscena.dx * escala + t.x,
      origenEscena.dy * escala + t.y,
    );
    final x0 = origen.dx - (origen.dx / paso).floor() * paso;
    final y0 = origen.dy - (origen.dy / paso).floor() * paso;
    final puntos = <Offset>[
      for (double x = x0; x < size.width; x += paso)
        for (double y = y0; y < size.height; y += paso) Offset(x, y),
    ];
    canvas.drawPoints(
      PointMode.points,
      puntos,
      Paint()
        ..color = color
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ReticulaPainter old) =>
      old.camara != camara ||
      old.color != color ||
      old.pasoEscena != pasoEscena ||
      old.origenEscena != origenEscena;
}

/// Cruz roja para indicar la posición virtual en modo simulación.
class _TargetCruzPainter extends CustomPainter {
  final Color color;
  const _TargetCruzPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke;
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(c, 8, paint);
    canvas.drawLine(Offset(c.dx - 5, c.dy), Offset(c.dx + 5, c.dy), paint);
    canvas.drawLine(Offset(c.dx, c.dy - 5), Offset(c.dx, c.dy + 5), paint);
  }

  @override
  bool shouldRepaint(_TargetCruzPainter old) => old.color != color;
}

/// Controlador imperativo del [MapView].
///
/// Permite que la pantalla padre dispare acciones (recentrar, encuadrar,
/// enfocar un recinto, activar modo seguir) y observe estado (zoom actual,
/// si está siguiendo al usuario) sin acoplarse al estado interno del widget.
///
/// Uso:
/// ```dart
/// final _mapController = MapViewController();
///
/// MapView(controller: _mapController, ...);
///
/// // Más adelante:
/// _mapController.recentrarEnUsuario(zoomDeseado: 2.0);
/// _mapController.activarSeguirUsuario();
/// ```
class MapViewController extends ChangeNotifier {
  _MapViewState? _state;
  bool _siguiendoUsuario = false;

  /// Si true, la cámara se mueve automáticamente para seguir al
  /// usuario cuando su posición cambia. Se desactiva automáticamente
  /// cuando el usuario panea manualmente.
  bool get siguiendoUsuario => _siguiendoUsuario;

  /// Zoom actual de la cámara. Útil para mostrar un indicador o
  /// implementar zoom in/out a paso fijo.
  double get zoomActual => _state?._zoomActual ?? 1.0;

  /// Centra la cámara en la posición del usuario y opcionalmente
  /// cambia el zoom. Si no hay posición disponible, no hace nada.
  void recentrarEnUsuario({double? zoomDeseado, bool animado = true}) {
    _state?._recentrarEnUsuario(zoomDeseado: zoomDeseado, animado: animado);
  }

  /// Centra y encuadra la cámara para mostrar toda la ruta con padding.
  void encuadrarRuta({bool animado = true}) {
    _state?._encuadrarRuta(animado: animado);
  }

  /// Muestra el piso completo.
  void encuadrarTodo({bool animado = true}) {
    _state?._encuadrarTodo(animado: animado);
  }

  /// Vuelve a la vista inicial de exploración (el edificio acercado).
  void encuadrarEdificio({bool animado = true}) {
    _state?._encuadrarEdificio(animado: animado);
  }

  /// Vuela hasta un rectángulo en metros (p. ej. `recinto.limites`),
  /// dejándolo centrado sobre los [margenInferior] px que tapa una ficha.
  void enfocar(Rect metros, {double margenInferior = 0, bool animado = true}) {
    _state?._enfocar(metros, margenInferior: margenInferior, animado: animado);
  }

  /// Activa el modo seguir al usuario. La cámara se moverá
  /// automáticamente con cada cambio de posición.
  void activarSeguirUsuario({double? zoomDeseado}) {
    if (_state == null) return;
    _siguiendoUsuario = true;
    recentrarEnUsuario(zoomDeseado: zoomDeseado);
    notifyListeners();
  }

  /// Desactiva el modo seguir. La cámara se queda donde está.
  void desactivarSeguirUsuario() {
    if (!_siguiendoUsuario) return;
    _siguiendoUsuario = false;
    notifyListeners();
  }

  void _setSiguiendoUsuario(bool valor) {
    if (_siguiendoUsuario == valor) return;
    _siguiendoUsuario = valor;
    notifyListeners();
  }

  void _bind(_MapViewState state) {
    _state = state;
  }

  void _unbind(_MapViewState state) {
    // Solo limpiar si el state coincide (evitar carreras con hot reload o
    // cambio de widget).
    if (_state == state) _state = null;
  }
}
