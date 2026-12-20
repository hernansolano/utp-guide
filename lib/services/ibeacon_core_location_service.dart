import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
// dchs_flutter_beacon es el fork mantenido de flutter_beacon (mismo API:
// expone el global `flutterBeacon`, Region, RangingResult, etc.). El
// original quedó abandonado en la API v1 de embedding y no compila en
// Android con Flutter 3.x. Auditoría del fork: ver comentario en pubspec.yaml.
import 'package:dchs_flutter_beacon/dchs_flutter_beacon.dart';
import '../models/advertisement_crudo.dart';
import '../models/beacon_reading.dart';
import 'ble_service.dart' show BleEstado;
import 'ble_source.dart';

/// Implementación de [BleSource] para iOS que detecta iBeacons vía
/// **Core Location** en lugar de Core Bluetooth.
///
/// **Por qué este servicio existe:** Apple bloquea los iBeacons (Company
/// ID Apple `0x004C`) en cualquier app que escanee via `CBCentralManager`.
/// Por eso `flutter_blue_plus` no los detecta en iPhone — los recibe el
/// SO y los filtra antes de pasárselos a la app. La única forma soportada
/// para apps de tercer party es `CLLocationManager` + ranging de regiones.
/// `flutter_beacon` envuelve esa API.
///
/// En Android, este servicio también funcionaría, pero seguimos usando
/// `BleService` (flutter_blue_plus) porque ahí sí tenemos el stream
/// crudo de TODOS los advertisements BLE — útil para el diagnóstico.
/// Core Location en iOS solo expone los iBeacons que matchean la región
/// monitoreada, no advertisements crudos.
///
/// **Cómo funciona:**
/// 1. `configurarUuidObjetivo(uuid)` o el default define la región a
///    monitorear (una sola región por iOS limit).
/// 2. `iniciarEscaneo()` pide la ubicación "mientras se usa la app" y, con
///    el permiso concedido, inicia el stream de `ranging`. Se queda atento a
///    los cambios de permiso, de ubicación y de Bluetooth: si el usuario los
///    activa desde Ajustes, el escaneo arranca solo.
/// 3. Cada `RangingResult` trae 0..N `Beacon`s detectados con su UUID,
///    major, minor, RSSI y distancia estimada por iOS. Los convertimos
///    a [BeaconReading] y los re-emitimos.
class IbeaconCoreLocationService implements BleSource {
  static const _uuidDefault = '12345678-1234-1234-1234-123456789abc';

  String _uuidObjetivo;

  final _beaconController = StreamController<BeaconReading>.broadcast();
  final _estadoController = StreamController<BleEstado>.broadcast();
  final _crudoController = StreamController<AdvertisementCrudo>.broadcast();

  StreamSubscription<RangingResult>? _rangingSub;
  StreamSubscription<BluetoothState>? _btSub;
  StreamSubscription<AuthorizationStatus>? _authSub;
  BleEstado _estadoActual = BleEstado.inactivo;

  /// True desde que alguien pide escanear hasta que lo detiene, aunque
  /// todavía falte el permiso.
  bool _activo = false;
  bool _btApagado = false;

  /// Cambia en cada inicio y parada. Un paso asíncrono que al volver
  /// encuentra otro turno quedó obsoleto y no sigue.
  int _turno = 0;

  IbeaconCoreLocationService({String? uuidObjetivo})
      : _uuidObjetivo = (uuidObjetivo ?? _uuidDefault).toLowerCase();

  // ─── BleSource interface ──────────────────────────────────────────────────

  @override
  Stream<BeaconReading> get beaconStream => _beaconController.stream;

  @override
  Stream<BleEstado> get estadoStream => _estadoController.stream;

  @override
  Stream<AdvertisementCrudo> get advertisementsCrudosStream =>
      _crudoController.stream;

  @override
  BleEstado get estadoActual => _estadoActual;

  @override
  void configurarUuidObjetivo(String uuid) {
    final nuevo = uuid.toLowerCase();
    if (nuevo == _uuidObjetivo) return;
    _uuidObjetivo = nuevo;
    if (_activo) {
      // Reiniciar el ranging con la nueva región para que iOS empiece
      // a buscar el UUID nuevo. detener()/iniciar() es idempotente.
      detenerEscaneo().then((_) => iniciarEscaneo());
    }
  }

  @override
  Future<void> iniciarEscaneo() async {
    if (_activo) return;
    _activo = true;
    _btApagado = false;
    final turno = ++_turno;
    _log('iniciarEscaneo() — uuid=$_uuidObjetivo');
    _emitir(BleEstado.solicitandoPermisos);

    try {
      // El plugin pide "Siempre" por defecto, y la app solo ubica con el
      // mapa abierto. Va antes de inicializar: al encender el Bluetooth, el
      // propio plugin pide el permiso con el tipo que tenga configurado.
      await flutterBeacon
          .setLocationAuthorizationTypeDefault(AuthorizationStatus.whenInUse);
      await flutterBeacon.initializeScanning;
    } catch (e) {
      debugPrint('[IbeaconCoreLocation] no se pudo inicializar: $e');
      if (turno == _turno) {
        _activo = false;
        _emitir(BleEstado.error);
      }
      return;
    }
    if (turno != _turno) return;

    _authSub = flutterBeacon.authorizationStatusChanged().listen(
          (_) => _revisarPermiso(turno),
          onError: (Object e) =>
              debugPrint('[IbeaconCoreLocation] cambio de permiso: $e'),
        );
    _btSub = flutterBeacon.bluetoothStateChanged().listen(
          _onBluetooth,
          onError: (Object e) =>
              debugPrint('[IbeaconCoreLocation] cambio de Bluetooth: $e'),
        );

    await _revisarPermiso(turno, pedir: true);
    if (turno != _turno) return;

    // El stream de Bluetooth solo avisa de cambios; el estado inicial hay que
    // preguntarlo (tarda hasta 2 s, por eso va al final).
    try {
      final bt = await flutterBeacon.bluetoothState;
      if (turno == _turno) _onBluetooth(bt);
    } catch (e) {
      debugPrint('[IbeaconCoreLocation] no se pudo leer el estado de BT: $e');
    }
  }

  /// Lee el permiso de ubicación y pone el escaneo en el estado que
  /// corresponde. Se llama al iniciar y en cada cambio de permiso.
  ///
  /// No espera el resultado de `requestAuthorization`: si el permiso ya
  /// estaba negado iOS no muestra el diálogo ni avisa, y esa llamada no
  /// termina nunca. La respuesta del usuario llega por el stream de cambios.
  Future<void> _revisarPermiso(int turno, {bool pedir = false}) async {
    final AuthorizationStatus permiso;
    final bool ubicacion;
    try {
      permiso = await flutterBeacon.authorizationStatus;
      ubicacion = await flutterBeacon.checkLocationServicesIfEnabled;
    } catch (e) {
      debugPrint('[IbeaconCoreLocation] no se pudo leer el permiso: $e');
      if (turno == _turno) _emitir(BleEstado.error);
      return;
    }
    if (turno != _turno) return;
    _log('permiso: $permiso, ubicación encendida: $ubicacion');

    // Con la ubicación del teléfono apagada iOS informa el permiso como
    // negado, así que esto se mira primero.
    if (!ubicacion) {
      _pararRanging();
      _emitir(BleEstado.ubicacionApagada);
    } else if (_concedido(permiso)) {
      _iniciarRanging();
      _emitir(_btApagado ? BleEstado.bluetoothApagado : BleEstado.escaneando);
    } else if (permiso == AuthorizationStatus.notDetermined) {
      _emitir(BleEstado.solicitandoPermisos);
      if (pedir) unawaited(_pedirPermiso());
    } else {
      _pararRanging();
      _emitir(BleEstado.permisosNegados);
    }
  }

  static bool _concedido(AuthorizationStatus s) =>
      s == AuthorizationStatus.allowed ||
      s == AuthorizationStatus.always ||
      s == AuthorizationStatus.whenInUse;

  Future<void> _pedirPermiso() async {
    try {
      await flutterBeacon.requestAuthorization;
    } catch (e) {
      // El plugin informa la negativa como excepción; el estado ya lo
      // actualiza `_revisarPermiso` con el aviso de cambio.
      _log('requestAuthorization: $e');
    }
  }

  void _iniciarRanging() {
    _rangingSub ??= flutterBeacon.ranging([
      Region(identifier: 'utp-guide', proximityUUID: _uuidObjetivo),
    ]).listen(
      _onRangingResult,
      onError: (Object e) {
        debugPrint('[IbeaconCoreLocation] ranging error: $e');
        _emitir(BleEstado.error);
      },
    );
  }

  void _pararRanging() {
    _rangingSub?.cancel();
    _rangingSub = null;
  }

  /// Con el Bluetooth apagado el ranging sigue pedido y vuelve a entregar
  /// balizas solo al encenderlo. Solo cuenta como apagado `stateOff`: si el
  /// usuario negó el permiso de Bluetooth a la app, Core Location detecta
  /// las balizas igual.
  void _onBluetooth(BluetoothState s) {
    _log('Bluetooth: $s');
    if (s != BluetoothState.stateOn && s != BluetoothState.stateOff) return;
    _btApagado = s == BluetoothState.stateOff;
    // Sin ranging manda el aviso de permiso o de ubicación.
    if (_rangingSub == null) return;
    _emitir(_btApagado ? BleEstado.bluetoothApagado : BleEstado.escaneando);
  }

  @override
  Future<void> detenerEscaneo() async {
    _activo = false;
    _turno++;
    final subs = [_rangingSub, _btSub, _authSub];
    _rangingSub = null;
    _btSub = null;
    _authSub = null;
    // Antes de esperar: si alguien reinicia mientras tanto, este estado no
    // debe pisar el nuevo.
    _emitir(BleEstado.inactivo);
    await Future.wait([for (final s in subs) ?s?.cancel()]);
  }

  @override
  Future<bool> reintentarPermisos() async {
    _log('reintentarPermisos()');
    if (!_activo) {
      await iniciarEscaneo();
    } else {
      await _revisarPermiso(_turno, pedir: true);
    }
    if (_estadoActual == BleEstado.solicitandoPermisos) {
      // El diálogo del sistema está abierto: esperar la respuesta.
      await estadoStream.firstWhere(
        (e) => e != BleEstado.solicitandoPermisos,
        orElse: () => BleEstado.inactivo,
      );
    } else if (_estadoActual == BleEstado.permisosNegados) {
      // iOS solo pregunta una vez; después hay que cambiarlo en Ajustes.
      try {
        await flutterBeacon.openApplicationSettings;
      } catch (e) {
        debugPrint('[IbeaconCoreLocation] no se pudo abrir Ajustes: $e');
      }
    }
    return _estadoActual == BleEstado.escaneando ||
        _estadoActual == BleEstado.bluetoothApagado;
  }

  void _log(String mensaje) {
    if (kDebugMode) debugPrint('[IbeaconCoreLocation] $mensaje');
  }

  // ─── Procesamiento de ranging ─────────────────────────────────────────────

  /// RSSI máximo físicamente plausible. CLBeacon reporta `rssi = 0`
  /// cuando la medición falló (frecuente en iOS 13+ — la "intermitencia"
  /// conocida), y el modelo Dart del plugin convierte null en -1. Si
  /// esos valores entraran al path-loss, la distancia daría ~1 cm y el
  /// peso 1/d² del centroide haría saltar la posición a esa baliza.
  /// Incluso tocando la antena, un RSSI real ronda -30 dBm; todo lo
  /// mayor a -20 es basura de medición y se descarta.
  static const double _rssiMaxPlausible = -20.0;

  /// Cada vez que iOS reporta una región rangeada, recibimos 0..N
  /// `Beacon`s con su distancia estimada. Los convertimos a
  /// [BeaconReading] y los emitimos por los streams. Las mediciones
  /// inválidas (rssi=0/-1) se filtran acá — son el síntoma de la
  /// intermitencia de ranging de iOS 13+, no lecturas reales.
  void _onRangingResult(RangingResult result) {
    for (final b in result.beacons) {
      if (b.rssi >= _rssiMaxPlausible) {
        // Medición inválida: reportar al diagnóstico (no al pipeline).
        if (kDebugMode && !_crudoController.isClosed) {
          _crudoController.add(AdvertisementCrudo(
            deviceId: 'ios:${b.major}.${b.minor}',
            rssi: b.rssi.toDouble(),
            formato: FormatoBalizaBle.iBeacon,
            uuid: b.proximityUUID.toLowerCase(),
            major: b.major,
            minor: b.minor,
            aceptado: false,
            timestamp: DateTime.now(),
            motivoDescarte:
                'RSSI inválido (${b.rssi}) · medición fallida de iOS',
          ));
        }
        continue;
      }

      final reading = BeaconReading(
        minor: b.minor,
        major: b.major,
        rssi: b.rssi.toDouble(),
        timestamp: DateTime.now(),
      );
      if (!_beaconController.isClosed) _beaconController.add(reading);

      // Espejo en el stream crudo para que la pantalla de diagnóstico
      // muestre actividad. Acá todo está "aceptado" porque iOS solo
      // entrega beacons que matchean la región (UUID objetivo).
      if (kDebugMode && !_crudoController.isClosed) {
        _crudoController.add(AdvertisementCrudo(
          deviceId: 'ios:${b.major}.${b.minor}',
          rssi: b.rssi.toDouble(),
          formato: FormatoBalizaBle.iBeacon,
          uuid: b.proximityUUID.toLowerCase(),
          major: b.major,
          minor: b.minor,
          aceptado: true,
          timestamp: DateTime.now(),
        ));
      }
    }
  }

  void _emitir(BleEstado nuevo) {
    _estadoActual = nuevo;
    if (!_estadoController.isClosed) _estadoController.add(nuevo);
  }

  @override
  void dispose() {
    detenerEscaneo();
    _beaconController.close();
    _estadoController.close();
    _crudoController.close();
  }
}
