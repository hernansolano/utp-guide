import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Offset;
import '../data/repositories/beacon_repository.dart';
import '../data/repositories/grafo_repository.dart';
import '../models/advertisement_crudo.dart';
import '../models/beacon_config.dart';
import '../models/beacon_reading.dart';
import '../models/position.dart';
import 'ble_service.dart' show BleEstado;
import 'ble_source.dart';

/// Convierte un stream de [BeaconReading] (lecturas crudas de BLE) en
/// un stream de [Position] (posición estimada del usuario en el plano).
///
/// El pipeline tiene 5 etapas, todas configurables vía
/// `beacon_config.json` sin recompilar:
///
/// 1. **Path-loss:** RSSI → distancia, usando el modelo
///    `d = 10^((txPower - RSSI) / (10·n))`. El `txPower` puede venir
///    por baliza individual o del default global. Ver
///    `docs/adr/0002-parametros-path-loss.md`.
///
/// 2. **Media móvil:** se mantiene una cola FIFO de los últimos N RSSI
///    por baliza (default N=8) y se promedian **en dBm**. Recién ese
///    promedio pasa por el path-loss. Promediar distancias estaba mal: la
///    fórmula es exponencial, así que un solo bajón de señal inflaba el
///    promedio varias veces (7 lecturas a 4,9 m y una a 178 m daban 26 m).
///
/// 3. **Limpieza de balizas obsoletas:** balizas no detectadas en los
///    últimos M segundos (default M=3) se eliminan del cálculo. Un timer
///    revisa cada segundo, así que si todas expiran se emite `null` aunque
///    no llegue ninguna lectura nueva.
///
/// 4. **Trilateración por centroide ponderado:** posición = promedio
///    ponderado de las posiciones de las balizas activas, con peso
///    `w_i = 1/d_i²`. Ver `docs/adr/0001-centroide-ponderado.md`.
///    Esta posición cruda se emite aparte en [posicionCrudaStream].
///
/// 5. **Snap-to-graph:** acerca la posición a la arista más cercana del
///    grafo, si está dentro de la tolerancia configurada. Ver
///    `docs/adr/0003-snap-to-graph-aristas.md`.
///
/// 6. **Suavizado:** filtro exponencial por tiempo (no por lectura) para
///    que el punto se deslice sin saltos. Se activa por separado del snap.
///
/// **Calibración en vivo (ADR-0011):** la calibración se recibe vía
/// `ValueListenable<CalibracionPositioning>`. Como la ventana guarda RSSI
/// y la distancia se calcula al trilaterar, un cambio de `n` o de txPower
/// se aplica de inmediato a la próxima posición.
///
/// **Ref counting (lifecycle):** [iniciar] y [detener] usan ref counting.
/// Múltiples consumidores (ej: MapaScreen y CalibracionScreen) pueden
/// llamar `iniciar()` y el servicio solo se levanta una vez. Solo cuando
/// el último consumidor llama `detener()`, el servicio se apaga de verdad.
class PositioningService {
  final BleSource _ble;
  final BeaconRepository _beaconRepo;
  final GrafoRepository _grafoRepo;
  final ValueListenable<CalibracionPositioning> _calibracionListenable;

  /// Listenable opcional para deshabilitar snap-to-graph en runtime.
  /// Si es null (default), el snap siempre se aplica.
  final ValueListenable<bool>? _snapHabilitadoListenable;

  /// Listenable opcional para deshabilitar el suavizado del punto. Si es
  /// null (default), siempre se suaviza. Es independiente del snap: se
  /// puede calibrar sin imán pero con el punto suavizado, como lo verá el
  /// usuario, o todo apagado para ver el centroide tal cual.
  final ValueListenable<bool>? _suavizadoHabilitadoListenable;

  /// Reloj inyectable (los tests lo controlan). Se usa para la
  /// expiración de lecturas y el suavizado por tiempo.
  final DateTime Function() _reloj;

  /// Cache local de la calibración. Se actualiza vía listener del
  /// [_calibracionListenable], permitiendo cambios en runtime sin
  /// reiniciar el servicio.
  CalibracionPositioning _calibracion;

  // Dimensiones del mapa cargadas del grafo (default = cuarto de prueba 5x5).
  DimensionesMapa _dimensiones = const DimensionesMapa(5.0, 5.0);

  /// Piso del grafo activo (campo `piso` de `grafo.json`). Se estampa en
  /// cada [Position] emitida.
  int _piso = 1;

  /// `major` del entorno activo (campo `major` de `beacon_config.json`).
  /// Las lecturas con otro `major` (otro piso, el aula de pruebas con
  /// major 99) se descartan: si no, una baliza ajena con el mismo `minor`
  /// sesgaría la posición. `null` = sin filtro (config sin `major`).
  int? _major;

  /// Configuración de las balizas cargada al iniciar.
  /// **Cache crítico para performance:** evita un await por cada lectura
  /// BLE. Las balizas no cambian durante runtime (la calibración sí, pero
  /// es otro path). Si el `beacon_config.json` se modificase en vivo —
  /// hoy no soportado — habría que invalidar este map.
  final Map<int, _ConfigBeaconCache> _configsBeacon = {};

  /// Snapshot inmutable de los nodos y aristas del grafo, cacheado al
  /// iniciar para que `_snapToGraph` no haga I/O por cada lectura.
  List<_AristaConNodos> _aristasCache = const [];

  /// Lecturas por baliza:
  ///   minor → (cola de RSSI FIFO, timestamp de última lectura)
  final _lecturas = <int, _BeaconState>{};

  /// Última posición del centroide, antes del snap y del suavizado.
  /// Se expone vía [debugPosicionCruda] para herramientas de debug.
  Position? _debugPosicionCruda;

  /// Última posición suavizada emitida (estado del filtro que hace que el
  /// punto se mueva fluido en vez de saltar). Se resetea al detener, al
  /// perder todas las balizas y al apagar el suavizado.
  Position? _posSuavizada;

  /// Constante de tiempo del suavizado, en segundos. En cada posición
  /// nueva el punto recorre `1 − e^(−Δt/τ)` del camino hacia ella: tras τ
  /// segundos llega al 63 %. Al ser por tiempo, el resultado no depende
  /// de cuántas balizas haya ni de que iOS entregue las lecturas en
  /// ráfagas de una vez por segundo. 0,7 s equivale al viejo factor fijo
  /// de 0,35 con ~3 lecturas por segundo.
  static const double _tauSuavizadoSegundos = 0.7;

  /// Fracción del "pull" del snap-to-graph (0 = sin pull, 1 = se pega del
  /// todo a la arista). Suave a propósito: encarrila/filtra sin imantar el
  /// dot al pasillo.
  static const double _factorSnap = 0.5;

  /// Cada cuánto se revisa la expiración de lecturas sin esperar a que
  /// llegue una nueva.
  static const Duration _intervaloExpiracion = Duration(seconds: 1);

  final _controller = StreamController<Position?>.broadcast();
  final _crudaController = StreamController<Position?>.broadcast();
  StreamSubscription<BeaconReading>? _bleSub;
  Timer? _timerExpiracion;

  /// Cantidad de consumidores que llamaron `iniciar()` sin un
  /// `detener()` correspondiente. El servicio se mantiene activo
  /// mientras este contador > 0.
  int _refCount = 0;

  /// Cambia con cada encendido y apagado real del servicio. La precarga
  /// que al terminar encuentra otro valor quedó obsoleta y no sigue.
  int _sesion = 0;

  /// Stream de posición estimada del usuario. Emite `null` cuando no
  /// hay balizas visibles o todas están expiradas.
  Stream<Position?> get posicionStream => _controller.stream;

  /// Posición del centroide ponderado **sin** snap ni suavizado, emitida
  /// junto con cada posición de [posicionStream] (y `null` cuando esta lo
  /// es). Es la que se usa para medir el error en la calibración: así el
  /// grafo y el filtro no maquillan el resultado.
  Stream<Position?> get posicionCrudaStream => _crudaController.stream;

  /// `major` del entorno activo, o `null` si el config no lo trae. Las
  /// herramientas de calibración lo usan para aplicar el mismo filtro que
  /// el servicio.
  int? get majorActivo => _major;

  /// Stream de lecturas crudas de BLE (mismas que recibe el servicio
  /// antes de aplicarles path-loss y media móvil).
  ///
  /// Útil para herramientas de calibración que necesitan los RSSI
  /// originales para calcular estadísticas propias. No procesado por
  /// el servicio — el consumidor recibe la misma data que llega del
  /// `BleSource`.
  Stream<BeaconReading> get beaconStreamRaw => _ble.beaconStream;

  /// Stream de advertisements BLE crudos, sin filtrar por UUID ni formato.
  /// Solo emite mientras alguien escucha. Útil para la pantalla de diagnóstico que
  /// muestra al dev qué emite el simulador o las balizas físicas, incluso
  /// si no son aceptadas por el pipeline.
  Stream<AdvertisementCrudo> get advertisementsCrudosStream =>
      _ble.advertisementsCrudosStream;

  /// Cantidad de balizas distintas con lecturas no expiradas.
  ///
  /// Útil para mostrar en la UI un indicador de "cobertura BLE actual".
  int get beaconsActivos {
    _limpiarObsoletos();
    return _lecturas.length;
  }

  /// Stream del estado del escaneo BLE subyacente.
  Stream<BleEstado> get estadoBleStream => _ble.estadoStream;

  /// Estado actual del escaneo BLE.
  BleEstado get estadoBleActual => _ble.estadoActual;

  /// Reintenta la solicitud de permisos del BleSource activo. Útil
  /// cuando la primera solicitud falló (estado `permisosNegados`) y la
  /// UI quiere ofrecer un botón de reintento.
  Future<bool> reintentarPermisosBle() => _ble.reintentarPermisos();

  // ─── API de debug ────────────────────────────────────────────────────────

  /// Última posición calculada antes del snap-to-graph.
  /// Útil para visualizar cuánto desplazó el snap a la posición reportada.
  Position? get debugPosicionCruda => _debugPosicionCruda;

  /// Información detallada de la última lectura de cada baliza activa.
  Map<int, BeaconDebugInfo> get debugLecturas {
    _limpiarObsoletos();
    return Map.unmodifiable({
      for (final e in _lecturas.entries)
        e.key: BeaconDebugInfo(
          minor: e.key,
          rssi: e.value.ultimaRssi ?? 0,
          distanciaEstimada: _distanciaPromedio(e.key, e.value),
          ultimaLectura: e.value.ultimoTimestamp,
        ),
    });
  }

  PositioningService(
    this._ble,
    this._beaconRepo,
    this._grafoRepo,
    this._calibracionListenable, {
    this._snapHabilitadoListenable,
    this._suavizadoHabilitadoListenable,
    @visibleForTesting DateTime Function()? reloj,
  })  : _reloj = reloj ?? DateTime.now,
        _calibracion = _calibracionListenable.value {
    _calibracionListenable.addListener(_onCalibracionCambio);
  }

  void _onCalibracionCambio() {
    _calibracion = _calibracionListenable.value;
  }

  /// Arranca el escaneo BLE y la subscripción a lecturas.
  ///
  /// Idempotente con ref counting: si ya hay otros consumidores activos,
  /// solo incrementa el contador. La inicialización real solo ocurre la
  /// primera vez.
  ///
  /// Pre-carga en memoria: dimensiones del mapa, configs de balizas,
  /// nodos y aristas del grafo. Eso elimina los `await` del hot path de
  /// lecturas BLE (antes había 1 await por txPower y N awaits por
  /// trilateración por baliza activa) — costo crítico en Android.
  Future<void> iniciar() async {
    _refCount++;
    if (_refCount > 1) return; // ya inicializado por otro consumidor
    final sesion = ++_sesion;

    _dimensiones = await _grafoRepo.obtenerDimensionesMapa();
    _piso = await _grafoRepo.obtenerPiso();
    await _precargarBeacons();
    await _precargarGrafo();
    // Si el último consumidor llamó `detener()` mientras se precargaba, no
    // hay que suscribirse ni escanear: quedaría un escaneo huérfano, o una
    // suscripción doble si otro consumidor ya volvió a iniciar.
    if (sesion != _sesion) return;
    _bleSub = _ble.beaconStream.listen(_procesarLectura);
    _timerExpiracion =
        Timer.periodic(_intervaloExpiracion, (_) => revisarExpiracion());
    await _ble.iniciarEscaneo();
  }

  /// Snapshot inmutable de las balizas + txPower efectivo (cae al global
  /// de la calibración si la baliza no tiene su propio override).
  Future<void> _precargarBeacons() async {
    _configsBeacon.clear();
    try {
      _major = await _beaconRepo.obtenerMajor();
    } catch (e) {
      debugPrint('[Positioning] beacon_config.json sin "major" válido, '
          'no se filtra por major: $e');
      _major = null;
    }
    final minors = await _beaconRepo.obtenerMinorsRegistrados();
    for (final m in minors) {
      try {
        final c = await _beaconRepo.obtenerConfigBeacon(m);
        _configsBeacon[m] = _ConfigBeaconCache(
          minor: c.minor,
          x: c.x,
          y: c.y,
          txPowerDbm: c.txPowerDbm,
        );
      } catch (e) {
        debugPrint('[Positioning] baliza minor=$m inválida, se omite: $e');
      }
    }
  }

  /// Snapshot inmutable de las aristas con coordenadas pre-resueltas de
  /// origen y destino (en vez de hacer lookup por id en cada snap).
  Future<void> _precargarGrafo() async {
    final nodos = await _grafoRepo.obtenerNodos();
    final aristas = await _grafoRepo.obtenerAristas();
    final byId = {for (final n in nodos) n.id: n};
    final lista = <_AristaConNodos>[];
    for (final a in aristas) {
      final origen = byId[a.origenId];
      final destino = byId[a.destinoId];
      if (origen != null && destino != null) {
        lista.add(_AristaConNodos(
          origenX: origen.x,
          origenY: origen.y,
          destinoX: destino.x,
          destinoY: destino.y,
        ));
      }
    }
    _aristasCache = lista;
  }

  /// Decrementa el ref count. Solo apaga el servicio cuando el contador
  /// llega a cero (último consumidor cerró).
  Future<void> detener() async {
    if (_refCount <= 0) return; // ya detenido
    _refCount--;
    if (_refCount > 0) return; // otros consumidores siguen usando

    // Todo el estado se limpia antes del primer `await`: si otra pantalla
    // inicia mientras tanto, no se borra lo que ella precargue.
    _sesion++;
    _timerExpiracion?.cancel();
    _timerExpiracion = null;
    _bleSub?.cancel();
    _bleSub = null;
    _lecturas.clear();
    _configsBeacon.clear();
    _aristasCache = const [];
    _posSuavizada = null;
    _instanteSuavizado = null;
    await _ble.detenerEscaneo();
  }

  /// Limpia las ventanas de media móvil y el estado del suavizado. Útil
  /// al cambiar de posición en la validación de la calibración, para que
  /// el error no arrastre lecturas del punto anterior.
  void resetearVentanas() {
    _lecturas.clear();
    _debugPosicionCruda = null;
    _posSuavizada = null;
    _instanteSuavizado = null;
  }

  /// Descarta las balizas expiradas y, si cambió el conjunto, vuelve a
  /// emitir: la posición recalculada, o `null` si ya no queda ninguna.
  /// La llama un timer cada segundo; antes la limpieza solo corría al
  /// llegar una lectura, así que al perder la señal el punto se quedaba
  /// congelado en la última posición.
  @visibleForTesting
  void revisarExpiracion() {
    final antes = _lecturas.length;
    _limpiarObsoletos();
    if (_lecturas.length == antes) return;
    if (_lecturas.isEmpty) {
      _posSuavizada = null;
      _instanteSuavizado = null;
    }
    _emitir(_trilaterarSync());
  }

  /// Hot path: se ejecuta hasta varias veces por segundo. **Cero awaits**
  /// — toda la información (txPower, posición de balizas, grafo) está en
  /// memoria gracias a [_precargarBeacons] y [_precargarGrafo].
  void _procesarLectura(BeaconReading lectura) {
    // Guard de sanidad: un RSSI >= -20 dBm no es físicamente plausible
    // (ni tocando la antena). iOS reporta rssi=0 cuando la medición
    // falla; si entrara al path-loss daría distancia ~1 cm y el peso
    // 1/d² del centroide dispararía la posición hacia esa baliza. La
    // fuente iOS ya filtra, esto cubre cualquier otra fuente futura.
    if (lectura.rssi >= -20.0) return;

    // Solo balizas del entorno activo: mismo major (piso) y minor
    // registrado. Una baliza desconocida no aporta a la trilateración y
    // solo inflaría el contador de balizas activas.
    if (_major != null && lectura.major != _major) return;
    if (!_configsBeacon.containsKey(lectura.minor)) return;

    // 1. Media móvil de esta baliza, en dBm. La distancia se calcula
    //    después, al trilaterar, con la calibración vigente.
    final state = _lecturas.putIfAbsent(
        lectura.minor, () => _BeaconState(ventanaMax: _calibracion.ventanaMediaMovil));
    // Ajustar la ventana si el setting cambió en vivo.
    state.ajustarVentanaMax(_calibracion.ventanaMediaMovil);
    state.agregar(lectura.rssi, lectura.timestamp);

    // 2. Limpiar balizas obsoletas
    _limpiarObsoletos();

    // 3-6. Path-loss, trilateración, snap y suavizado
    _emitir(_trilaterarSync());
  }

  /// Emite la posición procesada y la cruda que le corresponde.
  void _emitir(Position? pos) {
    if (!_controller.isClosed) _controller.add(pos);
    if (!_crudaController.isClosed) {
      _crudaController.add(pos == null ? null : _debugPosicionCruda);
    }
  }

  /// Distancia (m) que corresponde al RSSI promedio de una baliza.
  double _distanciaPromedio(int minor, _BeaconState state) =>
      CalibracionPositioning.distanciaDesdeRssi(
        rssi: state.rssiPromedio,
        txPower: _calibracion.txPowerEfectivo(
            minor, _configsBeacon[minor]?.txPowerDbm),
        n: _calibracion.nExponentePerdida,
      );

  void _limpiarObsoletos() {
    final ahora = _reloj();
    final umbral = Duration(seconds: _calibracion.expiracionLecturaSegundos);
    _lecturas.removeWhere((_, state) =>
        ahora.difference(state.ultimoTimestamp) > umbral);
  }

  Position? _trilaterarSync() {
    _debugPosicionCruda = null;
    if (_lecturas.isEmpty) return null;

    double sumX = 0, sumY = 0, sumW = 0;

    for (final entry in _lecturas.entries) {
      final config = _configsBeacon[entry.key];
      if (config == null) continue;
      final d = _distanciaPromedio(entry.key, entry.value);
      // Una calibración rota (p. ej. n inválido) daría NaN o infinito:
      // esa baliza no aporta, en vez de contaminar toda la posición.
      if (!d.isFinite) continue;
      final w = 1.0 / max(d * d, 0.01);
      sumX += config.x * w;
      sumY += config.y * w;
      sumW += w;
    }

    if (sumW == 0 || !sumW.isFinite) return null;

    final x = (sumX / sumW).clamp(0.0, _dimensiones.anchoMetros);
    final y = (sumY / sumW).clamp(0.0, _dimensiones.altoMetros);
    if (!x.isFinite || !y.isFinite) return null;

    final cruda = Position(x: x, y: y, piso: _piso, timestamp: _reloj());
    _debugPosicionCruda = cruda;

    final snapOn = _snapHabilitadoListenable?.value ?? true;
    final suavizadoOn = _suavizadoHabilitadoListenable?.value ?? true;
    final conSnap = snapOn ? _snapToGraphSync(x, y) : cruda;
    if (!suavizadoOn) {
      // Sin suavizado: el punto salta tal cual cae (con o sin snap).
      _posSuavizada = null;
      _instanteSuavizado = null;
      return conSnap;
    }
    return _suavizar(conSnap);
  }

  Position _snapToGraphSync(double x, double y) {
    double minDist = double.infinity;
    double snapX = x, snapY = y;

    for (final arista in _aristasCache) {
      final closest = _puntoEnSegmento(
          x, y, arista.origenX, arista.origenY, arista.destinoX, arista.destinoY);
      final dist =
          sqrt(pow(closest.dx - x, 2) + pow(closest.dy - y, 2));
      if (dist < minDist) {
        minDist = dist;
        snapX = closest.dx;
        snapY = closest.dy;
      }
    }

    // Pull SUAVE hacia la arista más cercana (a [_factorSnap] del camino),
    // no se pega del todo: encarrila el dot y filtra posiciones sin
    // sentido sin imantarlo rígidamente al pasillo. Fuera de la tolerancia
    // se deja la posición cruda.
    final dentro = minDist <= _calibracion.toleranciaSnapMetros;
    final finalX = dentro ? x + _factorSnap * (snapX - x) : x;
    final finalY = dentro ? y + _factorSnap * (snapY - y) : y;
    return Position(x: finalX, y: finalY, piso: _piso, timestamp: _reloj());
  }

  /// Instante de la última posición suavizada (para el Δt del filtro).
  DateTime? _instanteSuavizado;

  /// Suaviza el movimiento del punto con un filtro exponencial por
  /// tiempo: filtra saltos bruscos (una lectura mala ya no teletransporta
  /// el punto) y hace la "raya" fluida. Ver [_tauSuavizadoSegundos].
  Position _suavizar(Position nueva) {
    final prev = _posSuavizada;
    final ahora = _reloj();
    final antes = _instanteSuavizado;
    _instanteSuavizado = ahora;
    if (prev == null || antes == null) {
      _posSuavizada = nueva;
      return nueva;
    }
    final dt = ahora.difference(antes).inMicroseconds / 1e6;
    final alpha = dt <= 0 ? 0.0 : 1 - exp(-dt / _tauSuavizadoSegundos);
    final s = Position(
      x: prev.x + alpha * (nueva.x - prev.x),
      y: prev.y + alpha * (nueva.y - prev.y),
      piso: _piso,
      timestamp: ahora,
    );
    _posSuavizada = s;
    return s;
  }

  Offset _puntoEnSegmento(
      double px, double py, double ax, double ay, double bx, double by) {
    final dx = bx - ax;
    final dy = by - ay;
    final len2 = dx * dx + dy * dy;
    if (len2 == 0) return Offset(ax, ay);
    final t = ((px - ax) * dx + (py - ay) * dy) / len2;
    final tc = t.clamp(0.0, 1.0);
    return Offset(ax + tc * dx, ay + tc * dy);
  }

  void dispose() {
    _calibracionListenable.removeListener(_onCalibracionCambio);
    // Forzar shutdown sin importar el ref count.
    _refCount = 0;
    _timerExpiracion?.cancel();
    _timerExpiracion = null;
    _bleSub?.cancel();
    _bleSub = null;
    _lecturas.clear();
    _posSuavizada = null;
    _instanteSuavizado = null;
    _ble.detenerEscaneo();
    _controller.close();
    _crudaController.close();
  }
}

/// Estado interno por baliza: ventana FIFO de RSSI (dBm), último RSSI
/// crudo y timestamp de la última lectura.
class _BeaconState {
  final Queue<double> _ventana = Queue<double>();
  int ventanaMax;
  late DateTime ultimoTimestamp;
  double? ultimaRssi;

  _BeaconState({required this.ventanaMax});

  /// Ajusta la capacidad de la ventana en runtime. Si la nueva capacidad
  /// es menor, recorta las muestras más viejas. Permite cambiar la
  /// ventana de media móvil en vivo desde la calibración.
  void ajustarVentanaMax(int nuevoMax) {
    if (nuevoMax == ventanaMax) return;
    ventanaMax = nuevoMax;
    while (_ventana.length > ventanaMax) {
      _ventana.removeFirst();
    }
  }

  void agregar(double rssi, DateTime timestamp) {
    _ventana.add(rssi);
    if (_ventana.length > ventanaMax) _ventana.removeFirst();
    ultimaRssi = rssi;
    ultimoTimestamp = timestamp;
  }

  /// Promedio de los RSSI de la ventana, en dBm. Nunca se llama con la
  /// ventana vacía: el estado se crea junto con su primera lectura.
  double get rssiPromedio =>
      _ventana.reduce((a, b) => a + b) / _ventana.length;
}

/// Snapshot inmutable de la config de una baliza, cacheado para que el
/// hot path de `_procesarLectura` no haga lookups asincrónicos al repo.
class _ConfigBeaconCache {
  final int minor;
  final double x;
  final double y;
  final double? txPowerDbm;

  const _ConfigBeaconCache({
    required this.minor,
    required this.x,
    required this.y,
    required this.txPowerDbm,
  });
}

/// Snapshot inmutable de una arista con coordenadas pre-resueltas.
/// Evita los lookups `id → Nodo` que antes se hacían en cada snap.
class _AristaConNodos {
  final double origenX;
  final double origenY;
  final double destinoX;
  final double destinoY;

  const _AristaConNodos({
    required this.origenX,
    required this.origenY,
    required this.destinoX,
    required this.destinoY,
  });
}

/// Snapshot inmutable de la última lectura de una baliza.
class BeaconDebugInfo {
  final int minor;
  final double rssi;
  final double distanciaEstimada;
  final DateTime ultimaLectura;

  const BeaconDebugInfo({
    required this.minor,
    required this.rssi,
    required this.distanciaEstimada,
    required this.ultimaLectura,
  });

  int get edadMs => DateTime.now().difference(ultimaLectura).inMilliseconds;
}
