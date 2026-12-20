import 'dart:async';
import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import '../models/advertisement_crudo.dart';
import '../models/beacon_reading.dart';
import 'ble_source.dart';
import 'escaner_ble.dart';

/// Estado del servicio de escaneo BLE.
///
/// La UI se suscribe a [BleService.estadoStream] para mostrar el mensaje
/// apropiado al usuario en cada caso. Ver
/// `docs/adr/0004-permisos-runtime.md` para el contexto completo.
enum BleEstado {
  /// El servicio no está activo (estado inicial, tras `detenerEscaneo` o
  /// con la app en segundo plano).
  inactivo,

  /// Se están solicitando permisos al usuario.
  solicitandoPermisos,

  /// El usuario denegó algún permiso requerido. La UI debe mostrar
  /// instrucciones para activar los permisos manualmente.
  permisosNegados,

  /// El adaptador Bluetooth del dispositivo está apagado. La UI debe
  /// pedir al usuario que lo encienda.
  bluetoothApagado,

  /// La ubicación del sistema está apagada: Android no entrega balizas
  /// aunque los permisos estén concedidos.
  ubicacionApagada,

  /// El escaneo está activo y se están recibiendo (o no) anuncios.
  escaneando,

  /// El servicio está emitiendo lecturas sintéticas desde una posición
  /// virtual (modo simulación). No hay hardware real involucrado.
  simulando,

  /// Error inesperado. La UI puede mostrar un mensaje genérico.
  error,
}

/// Escaneo de iBeacons en Android: emite un [BeaconReading] por cada
/// anuncio recibido con el UUID del proyecto. (En iOS se usa
/// `IbeaconCoreLocationService`.)
///
/// [iniciarEscaneo] solicita los permisos y, con el Bluetooth y la ubicación
/// encendidos, deja un **escaneo continuo**. Mientras nadie llame a
/// [detenerEscaneo], el servicio se recupera solo:
///
/// - **Bluetooth o ubicación apagados:** avisa por [estadoStream] y vuelve
///   a escanear cuando se encienden.
/// - **App en segundo plano:** apaga la radio y la reanuda al volver. Al
///   volver también revisa los permisos, por si se cambiaron en Ajustes.
/// - **Fallo del escaneo:** reintenta cada [_esperaReintento].
///
/// Android silencia sin avisar a las apps que inician más de 5 escaneos en
/// 30 s, y degrada los que duran demasiado. Por eso todos los inicios pasan
/// por [_escanear], que respeta un cupo y renueva el escaneo cada
/// [_duracionEscaneo].
///
/// **Diagnóstico:** mientras alguien escucha [advertisementsCrudosStream]
/// (la pantalla de calibración) se escanea sin filtro, para mostrar también
/// los anuncios descartados. El resto del tiempo filtra el sistema por UUID.
class BleService implements BleSource {
  /// UUID por defecto si nadie llama [configurarUuidObjetivo]. Coincide
  /// con el valor histórico del beacon_config.json del proyecto.
  static const _uuidDefault = '12345678-1234-1234-1234-123456789abc';

  /// Inicios de escaneo permitidos por ventana: uno menos que el límite
  /// de Android.
  static const int _maxIniciosPorVentana = 4;
  static const Duration _ventanaInicios = Duration(seconds: 30);

  /// Cada cuánto se renueva el escaneo. Android pasa a modo oportunista
  /// (casi sin resultados) los que duran más de 30 min, o 10 min en las
  /// versiones recientes.
  static const Duration _duracionEscaneo = Duration(minutes: 8);

  static const Duration _esperaReintento = Duration(seconds: 10);

  /// Android no avisa cuando se enciende la ubicación: hay que consultar.
  static const Duration _esperaUbicacion = Duration(seconds: 3);

  /// Ni tocando la antena un RSSI real supera los -30 dBm. Android usa 127
  /// cuando no pudo medirlo, y con ese valor la distancia daría casi cero.
  static const double _rssiMaxPlausible = -20;

  final EscanerBle _escaner;
  final DateTime Function() _reloj;

  /// UUID del proyecto (lowercase). Mutable para permitir cargar desde
  /// JSON después de construir el servicio.
  String _uuidObjetivo;

  final _beaconController = StreamController<BeaconReading>.broadcast();
  final _estadoController = StreamController<BleEstado>.broadcast();
  late final _crudoController = StreamController<AdvertisementCrudo>.broadcast(
    onListen: _alPedirDiagnostico,
  );

  StreamSubscription<AnuncioBle>? _anunciosSub;
  StreamSubscription<bool>? _adaptadorSub;
  AppLifecycleListener? _cicloDeVida;

  /// Próxima llamada pendiente a [_escanear]: renovación, reintento o
  /// espera de cupo. Solo hay una a la vez.
  Timer? _proximoEscaneo;

  BleEstado _estadoActual = BleEstado.inactivo;

  /// Alguien llamó a [iniciarEscaneo] y todavía no a [detenerEscaneo].
  bool _deseado = false;
  bool _enSegundoPlano = false;
  bool _adaptadorEncendido = false;

  /// Se le pidió a la radio escanear y todavía no que pare.
  bool _radioActiva = false;

  /// El escaneo en curso descarta en el sistema los anuncios ajenos.
  bool _conFiltro = false;

  /// Cambia con cada arranque, pausa o detención. Un arranque que al volver
  /// de un `await` encuentra otro valor quedó obsoleto y no sigue.
  int _turno = 0;

  final List<DateTime> _inicios = [];

  BleService({
    String? uuidObjetivo,
    EscanerBle? escaner,
    @visibleForTesting DateTime Function()? reloj,
  })  : _uuidObjetivo = (uuidObjetivo ?? _uuidDefault).toLowerCase(),
        _escaner = escaner ?? EscanerFlutterBluePlus(),
        _reloj = reloj ?? DateTime.now;

  /// Cambia el UUID que se acepta como válido. Útil para cargar el
  /// valor real desde `beacon_config.json` después de construir el
  /// servicio (el constructor corre antes que async I/O en main).
  @override
  void configurarUuidObjetivo(String uuid) {
    final nuevo = uuid.toLowerCase();
    if (nuevo == _uuidObjetivo) return;
    _uuidObjetivo = nuevo;
    if (_radioActiva && _conFiltro) _escanear();
  }

  /// UUID activo (lowercase, formato canónico 8-4-4-4-12).
  String get uuidObjetivo => _uuidObjetivo;

  /// Stream de lecturas de balizas que coinciden con el UUID del proyecto.
  @override
  Stream<BeaconReading> get beaconStream => _beaconController.stream;

  /// Stream del estado del servicio. Útil para UI que necesita mostrar
  /// diálogos o mensajes de error específicos al usuario.
  @override
  Stream<BleEstado> get estadoStream => _estadoController.stream;

  /// Stream de los advertisements BLE recibidos, sin filtrar.
  /// Ver [BleSource.advertisementsCrudosStream].
  @override
  Stream<AdvertisementCrudo> get advertisementsCrudosStream =>
      _crudoController.stream;

  /// Último estado emitido. Útil para inicializar UI sin esperar el
  /// primer evento del stream.
  @override
  BleEstado get estadoActual => _estadoActual;

  // ─── Arranque y detención ─────────────────────────────────────────────────

  @override
  Future<void> iniciarEscaneo() async {
    if (_deseado) return;
    _deseado = true;
    _log('iniciarEscaneo() — uuid=$_uuidObjetivo');
    _cicloDeVida = AppLifecycleListener(onHide: _pausar, onShow: _reanudar);
    await _arrancar(pedirPermisos: true);
  }

  @override
  Future<void> detenerEscaneo() async {
    _deseado = false;
    _enSegundoPlano = false;
    _cicloDeVida?.dispose();
    _cicloDeVida = null;
    _adaptadorSub?.cancel();
    _adaptadorSub = null;
    _adaptadorEncendido = false;
    _emitir(BleEstado.inactivo);
    await _apagarRadio();
  }

  /// Vuelve a pedir los permisos. Útil cuando la primera solicitud falló y
  /// el usuario toca "Reintentar".
  @override
  Future<bool> reintentarPermisos() async {
    final ok = await _escaner.solicitarPermisos();
    if (ok && _deseado && _estadoActual == BleEstado.permisosNegados) {
      await _arrancar(pedirPermisos: false);
    }
    return ok;
  }

  void _pausar() {
    _enSegundoPlano = true;
    _emitir(BleEstado.inactivo);
    _apagarRadio();
  }

  void _reanudar() {
    _enSegundoPlano = false;
    _arrancar(pedirPermisos: false);
  }

  /// Revisa los permisos y deja el escaneo en manos del estado del
  /// adaptador.
  Future<void> _arrancar({required bool pedirPermisos}) async {
    final turno = ++_turno;
    if (pedirPermisos) _emitir(BleEstado.solicitandoPermisos);
    final ok = pedirPermisos
        ? await _escaner.solicitarPermisos()
        : await _escaner.tienePermisos();
    if (turno != _turno) return;
    if (!ok) {
      _emitir(BleEstado.permisosNegados);
      return;
    }
    if (_adaptadorSub == null) {
      // Emite el estado actual al suscribirse, y eso dispara el escaneo.
      _adaptadorSub = _escaner.adaptadorEncendido.listen(
        _alCambiarAdaptador,
        onError: (Object e) => _alFallar(e),
      );
    } else {
      _alCambiarAdaptador(_adaptadorEncendido);
    }
  }

  void _alCambiarAdaptador(bool encendido) {
    _log('Bluetooth encendido: $encendido');
    _adaptadorEncendido = encendido;
    if (_enSegundoPlano) return; // se revisa al volver
    if (encendido) {
      _escanear();
    } else {
      _emitir(BleEstado.bluetoothApagado);
      _apagarRadio();
    }
  }

  // ─── Escaneo ──────────────────────────────────────────────────────────────

  /// Inicia el escaneo, o lo renueva si ya había uno. Es el único punto que
  /// enciende la radio.
  Future<void> _escanear() async {
    _proximoEscaneo?.cancel();
    if (!_deseado || _enSegundoPlano || !_adaptadorEncendido) return;
    final turno = ++_turno;

    final ubicacion = await _escaner.ubicacionEncendida();
    if (turno != _turno) return;
    if (!ubicacion) {
      if (_estadoActual != BleEstado.ubicacionApagada) {
        _emitir(BleEstado.ubicacionApagada);
      }
      _programarEscaneo(_esperaUbicacion);
      return;
    }

    final espera = _esperaPorCupo();
    if (espera > Duration.zero) {
      _log('cupo de escaneos agotado, se espera $espera');
      _programarEscaneo(espera);
      return;
    }

    _inicios.add(_reloj());
    _conFiltro = !_crudoController.hasListener;
    _radioActiva = true;
    _anunciosSub ??= _escaner.anuncios.listen(
      _procesarAnuncio,
      onError: (Object e) => _alFallar(e),
    );
    try {
      await _escaner.iniciar(uuid: _conFiltro ? _uuidObjetivo : null);
    } catch (e) {
      if (turno == _turno) _alFallar(e);
      return;
    }
    if (turno != _turno) return;
    _emitir(BleEstado.escaneando);
    _programarEscaneo(_duracionEscaneo);
  }

  /// Cuánto falta para poder iniciar otro escaneo sin que Android lo
  /// silencie.
  Duration _esperaPorCupo() {
    final ahora = _reloj();
    _inicios.removeWhere((t) => ahora.difference(t) >= _ventanaInicios);
    if (_inicios.length < _maxIniciosPorVentana) return Duration.zero;
    return _ventanaInicios - ahora.difference(_inicios.first);
  }

  void _programarEscaneo(Duration espera) {
    _proximoEscaneo?.cancel();
    _proximoEscaneo = Timer(espera, _escanear);
  }

  void _alFallar(Object error) {
    debugPrint('[BleService] falló el escaneo, se reintenta: $error');
    _turno++;
    _radioActiva = false;
    _emitir(BleEstado.error);
    _programarEscaneo(_esperaReintento);
  }

  Future<void> _apagarRadio() async {
    _turno++;
    _proximoEscaneo?.cancel();
    _anunciosSub?.cancel();
    _anunciosSub = null;
    if (!_radioActiva) return;
    _radioActiva = false;
    try {
      await _escaner.detener();
    } catch (e) {
      debugPrint('[BleService] no se pudo detener el escaneo: $e');
    }
  }

  /// Alguien abrió el diagnóstico: si el escaneo en curso está filtrado,
  /// se reinicia sin filtro.
  void _alPedirDiagnostico() {
    if (_radioActiva && _conFiltro) _escanear();
  }

  // ─── Procesamiento de anuncios ────────────────────────────────────────────

  /// Emite un [BeaconReading] si es un iBeacon del proyecto y, si alguien
  /// escucha el diagnóstico, lo reporta con el motivo del descarte.
  void _procesarAnuncio(AnuncioBle a) {
    final datos = a.datosApple;
    final esIBeacon = datos != null &&
        datos.length >= 23 &&
        datos[0] == 0x02 &&
        datos[1] == 0x15;
    if (!esIBeacon) {
      _emitirCrudo(
        a,
        formato: a.esEddystone
            ? FormatoBalizaBle.eddystoneUid
            : FormatoBalizaBle.desconocido,
        motivoDescarte: a.esEddystone
            ? 'Eddystone no soportado · use iBeacon en el simulador'
            : 'No es iBeacon ni Eddystone',
      );
      return;
    }

    final uuid = _parsearUuid(datos.sublist(2, 18));
    final major = (datos[18] << 8) | datos[19];
    final minor = (datos[20] << 8) | datos[21];
    final motivoDescarte = uuid != _uuidObjetivo
        ? 'UUID distinto al del proyecto'
        : a.rssi >= _rssiMaxPlausible
            ? 'RSSI inválido (${a.rssi.toStringAsFixed(0)})'
            : null;

    if (motivoDescarte == null && !_beaconController.isClosed) {
      _beaconController.add(BeaconReading(
        minor: minor,
        major: major,
        rssi: a.rssi,
        timestamp: a.timestamp,
      ));
    }
    _emitirCrudo(
      a,
      formato: FormatoBalizaBle.iBeacon,
      uuid: uuid,
      major: major,
      minor: minor,
      motivoDescarte: motivoDescarte,
    );
  }

  /// Convierte 16 bytes a formato UUID estándar.
  String _parsearUuid(List<int> bytes) {
    final hex =
        bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  void _emitirCrudo(
    AnuncioBle a, {
    required FormatoBalizaBle formato,
    String? uuid,
    int? major,
    int? minor,
    String? motivoDescarte,
  }) {
    if (!_crudoController.hasListener || _crudoController.isClosed) return;
    _crudoController.add(AdvertisementCrudo(
      deviceId: a.deviceId,
      rssi: a.rssi,
      formato: formato,
      uuid: uuid,
      major: major,
      minor: minor,
      aceptado: motivoDescarte == null,
      timestamp: a.timestamp,
      motivoDescarte: motivoDescarte ?? '',
    ));
  }

  void _emitir(BleEstado nuevo) {
    _estadoActual = nuevo;
    if (!_estadoController.isClosed) _estadoController.add(nuevo);
  }

  void _log(String mensaje) {
    if (kDebugMode) debugPrint('[BleService] $mensaje');
  }

  @override
  void dispose() {
    detenerEscaneo();
    _beaconController.close();
    _estadoController.close();
    _crudoController.close();
  }
}
