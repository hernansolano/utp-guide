import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/repositories/grafo_repository.dart';
import '../../data/repositories/recinto_repository.dart';
import '../../models/nodo.dart';
import '../../models/perfil_movilidad.dart';
import '../../models/position.dart';
import '../../models/recinto.dart';
import '../../models/tipo_nodo.dart';
import '../../services/ble_service.dart' show BleEstado;
import '../../services/positioning_service.dart';
import '../../services/traza_service.dart';
import '../theme/app_theme.dart';
import '../widgets/bottom_nav.dart';
import '../widgets/map_view.dart';
import '../theme/mapa_paleta.dart';

/// Pantalla de exploración libre del mapa.
///
/// A diferencia de [MapaScreen] (que requiere un destino fijo y muestra
/// la ruta), esta pantalla permite al usuario:
/// - Ver el mapa del piso con pan/zoom libre.
/// - Ver los puntos de interés sin recinto propio (entradas, bebederos…)
///   como distintivos con ícono.
/// - Tocar un recinto (salón, oficina, baño…) o un punto de interés: la
///   cámara vuela hasta él, se resalta y aparece su ficha con "Ir aquí"
///   (si el grafo lo enlaza a un nodo), que navega a `/mapa`.
///
/// El BottomNav `Mapa` apunta a esta pantalla (antes apuntaba a
/// `/search`, lo cual no permitía exploración visual).
class ExplorarScreen extends StatefulWidget {
  final GrafoRepository grafoRepository;
  final RecintoRepository recintoRepository;
  final PositioningService positioningService;
  final TrazaService trazaService;
  final ValueNotifier<bool> accesibleSoloRutasNotifier;
  final ValueNotifier<bool> modoSimulacionNotifier;
  final ValueNotifier<Position?> posicionVirtualNotifier;

  const ExplorarScreen({
    super.key,
    required this.grafoRepository,
    required this.recintoRepository,
    required this.positioningService,
    required this.trazaService,
    required this.accesibleSoloRutasNotifier,
    required this.modoSimulacionNotifier,
    required this.posicionVirtualNotifier,
  });

  @override
  State<ExplorarScreen> createState() => _ExplorarScreenState();
}

class _ExplorarScreenState extends State<ExplorarScreen> {
  /// Distancia máxima (en metros del grafo) para considerar que un tap
  /// "cayó sobre" un POI. Vale ~1 m porque el usuario puede tocar al
  /// lado del dot y debería seleccionarse igual.
  static const _toleranciaTapMetros = 1.2;

  /// Tipos de nodo que NO mostramos como POI navegable. `interseccion`
  /// y `marcadorAr` son auxiliares del grafo, no destinos reales.
  static const _tiposOcultos = {TipoNodo.interseccion, TipoNodo.marcadorAr};

  Size? _mapaSize;
  String? _svgPath;

  /// Todos los nodos del grafo (para resolver el nodo de un recinto).
  List<Nodo> _nodos = const [];

  /// Nodos que se dibujan como punto de interés: los que no tienen un
  /// recinto propio en el plano (la puerta de un salón no se dibuja: se
  /// toca el salón).
  List<Nodo> _pois = const [];
  PlanoRecintos _plano = PlanoRecintos.vacio;
  String? _error;
  bool _cargando = true;

  Nodo? _poiSeleccionado;
  Recinto? _recintoSeleccionado;
  bool _leyendaVisible = false;
  BleEstado _bleEstado = BleEstado.inactivo;
  bool _avisoBlePendiente = false;

  // Notifiers para que el dot del usuario y el chip BLE rebuildeen
  // solos sin tocar el resto del Stack (mismo patrón que MapaScreen).
  final ValueNotifier<Position?> _posicionUsuarioNotifier =
      ValueNotifier<Position?>(null);
  final ValueNotifier<int> _beaconsActivosNotifier = ValueNotifier<int>(0);

  StreamSubscription<Position?>? _posSub;
  StreamSubscription<BleEstado>? _estadoSub;

  final _mapController = MapViewController();

  @override
  void initState() {
    super.initState();
    _mapController.addListener(_onControllerCambio);
    _cargar();
    _iniciarPosicionamiento();
  }

  void _onControllerCambio() {
    if (mounted) setState(() {});
  }

  Future<void> _cargar() async {
    try {
      final dims = await widget.grafoRepository.obtenerDimensionesMapa();
      final svg = await widget.grafoRepository.obtenerMapaSvgPath();
      final nodos = await widget.grafoRepository.obtenerNodos();
      final plano = await widget.recintoRepository.obtenerPlano();
      final pois = nodos
          .where(
            (n) =>
                !_tiposOcultos.contains(n.tipo) &&
                plano.recintoDeNodo(n.id) == null,
          )
          .toList();
      if (!mounted) return;
      setState(() {
        _mapaSize = Size(dims.anchoMetros, dims.altoMetros);
        _svgPath = svg;
        _nodos = nodos;
        _pois = pois;
        _plano = plano;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar el mapa.';
        _cargando = false;
      });
    }
  }

  void _iniciarPosicionamiento() {
    _estadoSub = widget.positioningService.estadoBleStream.listen((e) {
      if (!mounted) return;
      setState(() {
        _bleEstado = e;
        if (e == BleEstado.escaneando || e == BleEstado.simulando) {
          _avisoBlePendiente = false;
        }
      });
    });
    _posSub = widget.positioningService.posicionStream.listen((pos) {
      if (!mounted) return;
      _posicionUsuarioNotifier.value = pos;
      _beaconsActivosNotifier.value = widget.positioningService.beaconsActivos;
    });
    _bleEstado = widget.positioningService.estadoBleActual;
    widget.positioningService.iniciar();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _estadoSub?.cancel();
    _mapController.removeListener(_onControllerCambio);
    _mapController.dispose();
    _posicionUsuarioNotifier.dispose();
    _beaconsActivosNotifier.dispose();
    widget.positioningService.detener();
    super.dispose();
  }

  // ─── Gestos / lógica ──────────────────────────────────────────────────────

  /// El usuario tocó el mapa en estas coords (metros). Buscamos el POI
  /// más cercano dentro de la tolerancia; si hay match, lo seleccionamos
  /// y aparece el bottom sheet con su info. Si no hay POI cerca, probamos
  /// con el recinto que contiene el punto. Si nada, limpiamos selección.
  void _onTapMapa(Offset metros) {
    Nodo? mejor;
    double mejorDist = double.infinity;
    for (final poi in _pois) {
      final dx = poi.x - metros.dx;
      final dy = poi.y - metros.dy;
      final d = sqrt(dx * dx + dy * dy);
      if (d < mejorDist) {
        mejorDist = d;
        mejor = poi;
      }
    }
    final poi = (mejor != null && mejorDist <= _toleranciaTapMetros)
        ? mejor
        : null;
    final recinto = poi == null ? _plano.recintoEn(metros) : null;
    setState(() {
      _poiSeleccionado = poi;
      _recintoSeleccionado = recinto;
    });
    // La cámara vuela hasta lo tocado y lo deja sobre la ficha.
    final foco =
        recinto?.limites ??
        (poi != null
            ? Rect.fromCenter(center: Offset(poi.x, poi.y), width: 8, height: 8)
            : null);
    if (foco != null) {
      _mapController.enfocar(foco, margenInferior: _altoFicha);
    }
  }

  /// Alto aproximado que tapa la ficha inferior (para centrar lo enfocado
  /// en el área visible).
  static const double _altoFicha = 190;

  /// Nodo del grafo al que lleva el recinto, si el grafo lo enlaza.
  Nodo? _nodoDeRecinto(Recinto r) {
    final id = r.nodoId;
    if (id == null) return null;
    for (final n in _nodos) {
      if (n.id == id) return n;
    }
    return null;
  }

  void _irHaciaPoi(Nodo poi) {
    final perfil = widget.accesibleSoloRutasNotifier.value
        ? PerfilMovilidad.accesible
        : PerfilMovilidad.estandar;
    context.push('/mapa', extra: {'destinoId': poi.id, 'perfil': perfil.name});
  }

  /// Distancia euclidiana entre la posición BLE actual y el POI, en m.
  /// Null si no hay señal BLE.
  double? _distanciaDesdeUsuario(Nodo poi) {
    final pos = _posicionUsuarioNotifier.value;
    if (pos == null) return null;
    final dx = poi.x - pos.x;
    final dy = poi.y - pos.y;
    return sqrt(dx * dx + dy * dy);
  }

  Future<void> _mostrarDialogoBleSiAplica() async {
    if (_avisoBlePendiente) return;
    if (_bleEstado != BleEstado.permisosNegados &&
        _bleEstado != BleEstado.bluetoothApagado) {
      return;
    }
    _avisoBlePendiente = true;
    final colors = context.colors;
    final esPermisos = _bleEstado == BleEstado.permisosNegados;

    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: colors.surface,
        title: Text(
          esPermisos ? 'Activa los permisos' : 'Activa el Bluetooth',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: colors.fg,
          ),
        ),
        content: Text(
          esPermisos
              ? 'UTP-Guide necesita acceso a Bluetooth para calcular tu '
                    'posición dentro del edificio. Toca "Reintentar" o '
                    'actívalos en Ajustes del sistema.'
              : 'El Bluetooth está apagado. Actívalo desde el panel de '
                    'control rápido para ver tu posición en el mapa.',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 14,
            color: colors.fgMuted,
            height: 1.5,
          ),
        ),
        actions: [
          if (esPermisos)
            TextButton(
              onPressed: () async {
                Navigator.of(context).pop();
                final ok = await widget.positioningService
                    .reintentarPermisosBle();
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? 'Permisos OK · escaneando'
                          : 'Permisos siguen denegados',
                    ),
                    duration: const Duration(seconds: 3),
                  ),
                );
              },
              child: Text(
                'Reintentar',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w600,
                  color: colors.brand,
                ),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'Entendido',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w600,
                color: colors.fgMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onTapBotonUbicacion() {
    final tienePos = _posicionUsuarioNotifier.value != null;
    if (!tienePos) {
      _mapController.encuadrarTodo();
      return;
    }
    if (_mapController.siguiendoUsuario) {
      _mapController.recentrarEnUsuario(zoomDeseado: 3.5);
    } else {
      _mapController.activarSeguirUsuario(zoomDeseado: 2.2);
    }
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _mostrarDialogoBleSiAplica(),
    );

    if (_cargando) {
      return Scaffold(
        backgroundColor: colors.bg,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return Scaffold(
        backgroundColor: colors.bg,
        appBar: AppBar(leading: const BackButton()),
        body: Center(
          child: Text(
            _error!,
            style: GoogleFonts.plusJakartaSans(color: colors.fg),
          ),
        ),
      );
    }

    final mapaSize = _mapaSize!;
    final poiSel = _poiSeleccionado;
    final recintoSel = _recintoSeleccionado;
    final hayFicha = poiSel != null || recintoSel != null;
    // Recinto a resaltar: el tocado, o el que corresponde al POI tocado.
    final recintoResaltado =
        recintoSel ?? (poiSel != null ? _plano.recintoDeNodo(poiSel.id) : null);

    return Scaffold(
      backgroundColor: colors.bgMuted,
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                // Mapa libre con todos los POIs.
                Positioned.fill(
                  child: ValueListenableBuilder<Position?>(
                    valueListenable: _posicionUsuarioNotifier,
                    builder: (_, posUsuario, _) {
                      return ValueListenableBuilder<List<Position>>(
                        valueListenable: widget.trazaService.puntos,
                        builder: (_, traza, _) => MapView(
                          mapaSize: mapaSize,
                          svgAsset: _svgPath,
                          posicionUsuario: posUsuario,
                          pois: _pois,
                          poiResaltadoId: poiSel?.id,
                          traza: traza,
                          panZoomHabilitado: true,
                          onTapMundo: _onTapMapa,
                          controller: _mapController,
                          plano: _plano,
                          recintoResaltadoId: recintoResaltado?.id,
                          acercamientoInicial: 1.8,
                        ),
                      );
                    },
                  ),
                ),

                // Header con back + título.
                Positioned(
                  top: MediaQuery.of(context).padding.top + 12,
                  left: 20,
                  right: 20,
                  child: _buildHeaderPill(context, colors),
                ),

                // Controles laterales: ubicación, piso completo y leyenda.
                Positioned(
                  right: 20,
                  top: MediaQuery.of(context).padding.top + 80,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _sideButton(
                        context,
                        colors,
                        _mapController.siguiendoUsuario
                            ? Icons.gps_fixed_rounded
                            : Icons.gps_not_fixed_rounded,
                        _onTapBotonUbicacion,
                        activo: _mapController.siguiendoUsuario,
                        tooltip: 'Mi ubicación',
                      ),
                      const SizedBox(height: 10),
                      _sideButton(
                        context,
                        colors,
                        Icons.zoom_out_map_rounded,
                        () => _mapController.encuadrarTodo(),
                        tooltip: 'Ver el piso completo',
                      ),
                      const SizedBox(height: 10),
                      _sideButton(
                        context,
                        colors,
                        Icons.layers_outlined,
                        () =>
                            setState(() => _leyendaVisible = !_leyendaVisible),
                        activo: _leyendaVisible,
                        tooltip: 'Leyenda',
                      ),
                      const SizedBox(height: 10),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: ScaleTransition(
                            scale: Tween(begin: 0.96, end: 1.0).animate(anim),
                            alignment: Alignment.topRight,
                            child: child,
                          ),
                        ),
                        child: _leyendaVisible
                            ? _buildLeyenda(context, colors)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),

                // Chip BLE inferior-izquierda (se oculta bajo la ficha).
                Positioned(
                  left: 16,
                  bottom: 16,
                  child: AnimatedOpacity(
                    opacity: hayFicha ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        _posicionUsuarioNotifier,
                        _beaconsActivosNotifier,
                      ]),
                      builder: (_, _) => _buildBleChip(colors),
                    ),
                  ),
                ),

                // Ficha del punto o recinto tocado: entra deslizándose.
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    reverseDuration: const Duration(milliseconds: 160),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0, 0.12),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                    child: poiSel != null
                        ? KeyedSubtree(
                            key: ValueKey('poi-${poiSel.id}'),
                            child: _buildPoiCard(context, colors, poiSel),
                          )
                        : recintoSel != null
                        ? KeyedSubtree(
                            key: ValueKey('recinto-${recintoSel.id}'),
                            child: _buildRecintoCard(
                              context,
                              colors,
                              recintoSel,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
          BottomNavWidget(
            activeTab: 'map',
            onTabChanged: (tab) {
              if (tab == 'home') context.go('/');
              if (tab == 'search') context.push('/search');
              if (tab == 'settings') context.push('/settings');
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderPill(BuildContext context, AppColors colors) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.surfaceElevated.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 8),
        ],
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => context.canPop() ? context.pop() : context.go('/'),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.bgSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.arrow_back_rounded, color: colors.fg, size: 20),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Explorar mapa',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: colors.fg,
                  ),
                ),
                Text(
                  'Toca un lugar para verlo',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: colors.fgMuted,
                  ),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: () => context.push('/search'),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.bgSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.search_rounded, color: colors.fg, size: 20),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  /// Leyenda compacta: rellenos de los recintos y símbolos del mapa. Se
  /// abre desde el botón de capas para no tapar el plano.
  Widget _buildLeyenda(BuildContext context, AppColors colors) {
    final paleta = MapaPaleta.of(context);
    Widget fila(Widget muestra, String texto) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 18, height: 18, child: Center(child: muestra)),
          const SizedBox(width: 8),
          Text(
            texto,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: colors.fg,
            ),
          ),
        ],
      ),
    );
    Widget relleno(Color c) => Container(
      width: 16,
      height: 12,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: paleta.muros.withValues(alpha: 0.6)),
      ),
    );
    Widget simbolo(TipoNodo t) => Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: paleta.superficieIcono,
        shape: BoxShape.circle,
        border: Border.all(color: paleta.tintaDe(t), width: 1.3),
      ),
      child: Icon(MapaPaleta.iconoDe(t), size: 11, color: paleta.tintaDe(t)),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.line),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: context.isDark ? 0.3 : 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          fila(relleno(paleta.salon), 'Salón'),
          fila(relleno(paleta.oficina), 'Oficina'),
          fila(relleno(paleta.circulacion), 'Pasillo'),
          fila(simbolo(TipoNodo.bano), 'Baños'),
          fila(simbolo(TipoNodo.escalera), 'Escaleras'),
          fila(simbolo(TipoNodo.ascensor), 'Ascensor'),
          fila(simbolo(TipoNodo.entrada), 'Entrada'),
        ],
      ),
    );
  }

  Widget _sideButton(
    BuildContext context,
    AppColors colors,
    IconData icon,
    VoidCallback onTap, {
    bool activo = false,
    required String tooltip,
  }) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: activo ? colors.brand : colors.surfaceElevated,
              shape: BoxShape.circle,
              border: Border.all(
                color: activo ? colors.brand : colors.line,
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: context.isDark ? 0.3 : 0.08,
                  ),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Icon(
              icon,
              color: activo ? Colors.white : colors.fg,
              size: 20,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBleChip(AppColors colors) {
    final tienePos = _posicionUsuarioNotifier.value != null;
    final beacons = _beaconsActivosNotifier.value;
    final escaneando =
        _bleEstado == BleEstado.escaneando || _bleEstado == BleEstado.simulando;
    final bgColor = tienePos ? colors.accessible : colors.bgMuted;
    final fgColor = tienePos ? Colors.white : colors.fgSoft;
    final label = tienePos
        ? 'BLE · $beacons baliza${beacons != 1 ? 's' : ''}'
        : (escaneando ? 'Escaneando…' : 'Sin señal BLE');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 6),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: tienePos ? Colors.white : colors.fgSoft,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPoiCard(BuildContext context, AppColors colors, Nodo poi) {
    final dist = _distanciaDesdeUsuario(poi);
    return _buildFicha(
      colors,
      titulo: poi.nombre,
      subtitulo:
          _etiquetaTipo(poi.tipo) +
          (dist != null ? ' · ${dist.toStringAsFixed(1)} m de ti' : ''),
      color: MapaPaleta.of(context).tintaDe(poi.tipo),
      icono: MapaPaleta.iconoDe(poi.tipo),
      onCerrar: () => setState(() => _poiSeleccionado = null),
      onIr: () => _irHaciaPoi(poi),
    );
  }

  /// Ficha de un recinto del plano. "Ir aquí" solo aparece si el
  /// grafo enlaza el recinto a un nodo; si no, se explica por qué.
  Widget _buildRecintoCard(BuildContext context, AppColors colors, Recinto r) {
    final tipoNodo = r.tipo.tipoNodo;
    final nodo = _nodoDeRecinto(r);
    final partes = <String>[
      if (r.codigo != null && !r.nombre.contains(r.codigo!)) r.codigo!,
      _etiquetaTipoRecinto(r.tipo),
      if (r.areaM2 != null) '${r.areaM2!.toStringAsFixed(0)} m²',
    ];
    final String? aviso = !r.tipo.esPublico
        ? 'Área técnica, sin acceso al público'
        : nodo == null
        ? 'Todavía no hay ruta hasta aquí'
        : null;
    return _buildFicha(
      colors,
      titulo: r.nombre,
      subtitulo: partes.join(' · '),
      color: tipoNodo != null
          ? MapaPaleta.of(context).tintaDe(tipoNodo)
          : colors.fgSoft,
      icono: tipoNodo != null
          ? MapaPaleta.iconoDe(tipoNodo)
          : Icons.lock_outline_rounded,
      onCerrar: () => setState(() => _recintoSeleccionado = null),
      onIr: nodo != null ? () => _irHaciaPoi(nodo) : null,
      aviso: aviso,
    );
  }

  /// Tarjeta inferior común a POIs y recintos: ícono, título, subtítulo y
  /// botón "Ir aquí" (o un aviso cuando no se puede navegar).
  Widget _buildFicha(
    AppColors colors, {
    required String titulo,
    required String subtitulo,
    required Color color,
    required IconData icono,
    required VoidCallback onCerrar,
    VoidCallback? onIr,
    String? aviso,
  }) {
    final colorTipo = color;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.line),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colorTipo.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colorTipo, width: 1.2),
                ),
                alignment: Alignment.center,
                child: Icon(icono, color: colorTipo, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titulo,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: colors.fg,
                        height: 1.25,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitulo,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colors.fgMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onCerrar,
                icon: Icon(Icons.close_rounded, color: colors.fgSoft),
                tooltip: 'Cerrar',
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (aviso != null)
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: colors.fgSoft,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      aviso,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: colors.fgMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (onIr != null)
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: onIr,
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.brand,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.navigation_rounded, size: 18),
                label: Text(
                  'Ir aquí',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _etiquetaTipoRecinto(TipoRecinto tipo) {
    switch (tipo) {
      case TipoRecinto.salon:
        return 'Salón';
      case TipoRecinto.oficina:
        return 'Oficina';
      case TipoRecinto.bano:
        return 'Baño';
      case TipoRecinto.escalera:
        return 'Escalera';
      case TipoRecinto.ascensor:
        return 'Ascensor';
      case TipoRecinto.servicio:
        return 'Cuarto técnico';
      case TipoRecinto.balcon:
        return 'Balcón';
    }
  }

  static String _etiquetaTipo(TipoNodo tipo) {
    switch (tipo) {
      case TipoNodo.salon:
        return 'Salón';
      case TipoNodo.bano:
        return 'Baños';
      case TipoNodo.oficina:
        return 'Oficina';
      case TipoNodo.entrada:
        return 'Entrada / Salida';
      case TipoNodo.escalera:
        return 'Escalera';
      case TipoNodo.ascensor:
        return 'Ascensor';
      case TipoNodo.bebedero:
        return 'Bebedero';
      case TipoNodo.comedor:
        return 'Comedor';
      case TipoNodo.interseccion:
        return 'Punto de paso';
      case TipoNodo.marcadorAr:
        return 'Marcador AR';
    }
  }
}
