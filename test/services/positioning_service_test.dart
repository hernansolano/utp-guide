import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/data/repositories/beacon_repository.dart';
import 'package:utp_guide/data/repositories/grafo_repository.dart';
import 'package:utp_guide/models/advertisement_crudo.dart';
import 'package:utp_guide/models/beacon_config.dart';
import 'package:utp_guide/models/beacon_reading.dart';
import 'package:utp_guide/models/position.dart';
import 'package:utp_guide/services/ble_service.dart' show BleEstado;
import 'package:utp_guide/services/ble_source.dart';
import 'package:utp_guide/services/positioning_service.dart';

import '../helpers/bundle_fijo.dart';

/// BleSource manual: el test empuja lecturas con [emitir], estampadas con
/// el mismo reloj falso que usa el servicio.
class _BleFalso implements BleSource {
  final DateTime Function() reloj;
  final _lecturas = StreamController<BeaconReading>.broadcast();
  int escaneosIniciados = 0;

  _BleFalso(this.reloj);

  void emitir(int major, int minor, double rssi) => _lecturas.add(
      BeaconReading(major: major, minor: minor, rssi: rssi, timestamp: reloj()));

  @override
  Stream<BeaconReading> get beaconStream => _lecturas.stream;
  @override
  Stream<BleEstado> get estadoStream => const Stream.empty();
  @override
  Stream<AdvertisementCrudo> get advertisementsCrudosStream =>
      const Stream.empty();
  @override
  BleEstado get estadoActual => BleEstado.escaneando;
  @override
  void configurarUuidObjetivo(String uuid) {}
  @override
  Future<void> iniciarEscaneo() async => escaneosIniciados++;
  @override
  Future<bool> reintentarPermisos() async => true;
  @override
  Future<void> detenerEscaneo() async {}
  @override
  void dispose() => _lecturas.close();
}

/// Calibración del pasillo (EXP1): txPower -59 dBm, n = 1,6.
final _calPasillo = CalibracionPositioning.defaults
    .copyWith(txPowerDbmDefault: -59, nExponentePerdida: 1.6);

double _distancia(double rssi, {double tx = -59, double n = 1.6}) =>
    pow(10.0, (tx - rssi) / (10 * n)).toDouble();

void main() {
  late DateTime ahora;
  late _BleFalso ble;
  late PositioningService servicio;
  late ValueNotifier<CalibracionPositioning> calibracion;
  late ValueNotifier<bool> snap;
  late ValueNotifier<bool> suavizado;
  late List<Position?> posiciones;
  late List<Position?> crudas;
  late List<StreamSubscription<Position?>> subs;

  // Balizas (grafo de prueba de bundle_fijo, aristas sobre y = 0):
  //  1 y 2 sobre el pasillo; 3 a 2 m del tramo p2–aislado; 4 lejos de todo.
  final bundle = BundleFijo.json(
    grafo: grafoDePrueba(),
    beaconConfig: {
      'uuid': '12345678-1234-1234-1234-123456789abc',
      'major': 4,
      'beacons': [
        {'minor': 1, 'x': 10.0, 'y': 0.0, 'descripcion': 'b1'},
        {'minor': 2, 'x': 20.0, 'y': 0.0, 'descripcion': 'b2'},
        {'minor': 3, 'x': 24.0, 'y': 2.0, 'descripcion': 'b3'},
        {'minor': 4, 'x': 40.0, 'y': 10.0, 'descripcion': 'b4'},
      ],
    },
  );

  PositioningService crearServicio() => PositioningService(
        ble,
        BeaconRepository(bundle: bundle),
        GrafoRepository(bundle: bundle),
        calibracion,
        snapHabilitadoListenable: snap,
        suavizadoHabilitadoListenable: suavizado,
        reloj: () => ahora,
      );

  setUp(() async {
    ahora = DateTime(2026, 12, 17, 10);
    ble = _BleFalso(() => ahora);
    calibracion = ValueNotifier(CalibracionPositioning.defaults);
    // Por defecto sin snap ni suavizado: la posición sale tal cual del
    // centroide. Cada test enciende lo que prueba.
    snap = ValueNotifier(false);
    suavizado = ValueNotifier(false);
    servicio = crearServicio();
    posiciones = [];
    crudas = [];
    subs = [
      servicio.posicionStream.listen(posiciones.add),
      servicio.posicionCrudaStream.listen(crudas.add),
    ];
    await servicio.iniciar();
  });

  tearDown(() async {
    for (final s in subs) {
      await s.cancel();
    }
    servicio.dispose();
    ble.dispose();
  });

  Future<void> vaciarCola() => Future<void>.delayed(Duration.zero);

  void avanzar(double segundos) =>
      ahora = ahora.add(Duration(microseconds: (segundos * 1e6).round()));

  group('filtros de entrada', () {
    test('una baliza del piso posiciona sobre ella, con el piso del grafo',
        () async {
      ble.emitir(4, 1, -70);
      await vaciarCola();
      expect(posiciones, hasLength(1));
      expect(posiciones.single!.x, closeTo(10, 1e-9));
      expect(posiciones.single!.y, closeTo(0, 1e-9));
      expect(posiciones.single!.piso, 4);
    });

    test('descarta lecturas de otro major aunque el minor coincida', () async {
      ble.emitir(99, 1, -60); // aula de pruebas
      ble.emitir(3, 2, -60); // otro piso
      await vaciarCola();
      expect(posiciones, isEmpty);
      expect(servicio.beaconsActivos, 0);
      expect(servicio.majorActivo, 4);
    });

    test('descarta minors que no están en beacon_config', () async {
      ble.emitir(4, 7, -60);
      await vaciarCola();
      expect(posiciones, isEmpty);
      expect(servicio.beaconsActivos, 0);
    });

    test('descarta RSSI imposibles (medición fallida de iOS)', () async {
      ble.emitir(4, 1, 0);
      await vaciarCola();
      expect(posiciones, isEmpty);
    });

    test('con dos balizas iguales el centroide cae al medio', () async {
      ble.emitir(4, 1, -70);
      ble.emitir(4, 2, -70);
      await vaciarCola();
      expect(servicio.beaconsActivos, 2);
      expect(posiciones.last!.x, closeTo(15, 1e-9));
    });
  });

  group('media móvil en dBm', () {
    test('promedia el RSSI, no las distancias', () async {
      calibracion.value = _calPasillo;
      for (var i = 0; i < 7; i++) {
        ble.emitir(4, 1, -70);
      }
      ble.emitir(4, 1, -95); // un bajón de señal
      await vaciarCola();
      final d = servicio.debugLecturas[1]!.distanciaEstimada;
      // Media de -70×7 y -95 = -73,125 dBm → 7,6 m. Promediando metros
      // (4,9 m ×7 y 178 m) habría dado 26,5 m.
      expect(d, closeTo(_distancia(-73.125), 1e-9));
      expect(d, closeTo(7.63, 0.01));
    });

    test('un cambio de n se aplica a la próxima posición sin esperar',
        () async {
      calibracion.value = _calPasillo;
      ble.emitir(4, 1, -75);
      await vaciarCola();
      expect(servicio.debugLecturas[1]!.distanciaEstimada,
          closeTo(_distancia(-75), 1e-9));
      calibracion.value = _calPasillo.copyWith(nExponentePerdida: 2.0);
      expect(servicio.debugLecturas[1]!.distanciaEstimada,
          closeTo(_distancia(-75, n: 2.0), 1e-9));
    });

    test('el txPower aplicado en vivo pesa más que el del archivo', () async {
      calibracion.value = _calPasillo;
      ble.emitir(4, 1, -70);
      await vaciarCola();
      calibracion.value =
          _calPasillo.copyWith(txPowerPorBaliza: {1: -55.0});
      expect(servicio.debugLecturas[1]!.distanciaEstimada,
          closeTo(_distancia(-70, tx: -55), 1e-9));
    });

    test('el txPower aplicado mueve el centroide hacia la baliza', () async {
      calibracion.value = _calPasillo;
      ble.emitir(4, 1, -70);
      ble.emitir(4, 2, -70);
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(15, 1e-9));
      // Más txPower = la baliza 1 parece más lejos → el punto se aleja.
      calibracion.value = _calPasillo.copyWith(txPowerPorBaliza: {1: -50.0});
      ble.emitir(4, 2, -70);
      await vaciarCola();
      expect(posiciones.last!.x, greaterThan(15));
    });
  });

  group('expiración', () {
    test('si todas las balizas expiran se emite null sin nuevas lecturas',
        () async {
      ble.emitir(4, 1, -70);
      await vaciarCola();
      expect(posiciones.last, isNotNull);

      avanzar(2); // dentro de los 3 s
      servicio.revisarExpiracion();
      await vaciarCola();
      expect(posiciones, hasLength(1));

      avanzar(2); // 4 s sin lecturas
      servicio.revisarExpiracion();
      await vaciarCola();
      expect(posiciones.last, isNull);
      expect(crudas.last, isNull);
      expect(servicio.beaconsActivos, 0);
    });

    test('si expira una de dos, re-emite con la que queda', () async {
      ble.emitir(4, 1, -70);
      await vaciarCola();
      avanzar(2);
      ble.emitir(4, 2, -70);
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(15, 1e-9));

      avanzar(2); // la 1 tiene 4 s; la 2, 2 s
      servicio.revisarExpiracion();
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(20, 1e-9));
    });
  });

  group('snap-to-graph', () {
    test('acerca a mitad de camino a la arista dentro de la tolerancia',
        () async {
      snap.value = true;
      ble.emitir(4, 3, -70); // (24, 2): a 2 m del tramo p2–aislado
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(24, 1e-9));
      expect(posiciones.last!.y, closeTo(1, 1e-9));
    });

    test('fuera de la tolerancia deja la posición cruda', () async {
      snap.value = true;
      ble.emitir(4, 4, -70); // (40, 10): a 15,6 m del grafo
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(40, 1e-9));
      expect(posiciones.last!.y, closeTo(10, 1e-9));
    });

    test('la posición cruda se emite sin snap aunque el snap esté activo',
        () async {
      snap.value = true;
      ble.emitir(4, 3, -70);
      await vaciarCola();
      expect(posiciones.last!.y, closeTo(1, 1e-9));
      expect(crudas.last!.y, closeTo(2, 1e-9));
      expect(servicio.debugPosicionCruda!.y, closeTo(2, 1e-9));
    });
  });

  group('suavizado por tiempo', () {
    test('avanza 1 − e^(−Δt/τ) del camino, independiente de las lecturas',
        () async {
      suavizado.value = true;
      ble.emitir(4, 1, -70);
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(10, 1e-9));

      // Llega la baliza 2 en el mismo instante: Δt = 0, el punto no se
      // mueve todavía (una ráfaga de iOS no lo empuja N veces).
      ble.emitir(4, 2, -70);
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(10, 1e-9));

      // τ = 0,7 s después, recorre 1 − e^(−1) ≈ 63 % del camino a 15.
      avanzar(0.7);
      ble.emitir(4, 2, -70);
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(10 + 5 * (1 - exp(-1)), 1e-9));
    });

    test('apagar el snap no apaga el suavizado', () async {
      suavizado.value = true;
      snap.value = false;
      ble.emitir(4, 1, -70);
      await vaciarCola();
      ble.emitir(4, 2, -70);
      await vaciarCola();
      // Si el suavizado estuviera apagado saltaría a 15 de inmediato.
      expect(posiciones.last!.x, closeTo(10, 1e-9));
    });

    test('al perder todas las balizas el suavizado empieza de cero',
        () async {
      suavizado.value = true;
      ble.emitir(4, 1, -70);
      await vaciarCola();
      avanzar(4);
      servicio.revisarExpiracion();
      await vaciarCola();
      expect(posiciones.last, isNull);

      // Vuelve la señal en otro lado: aparece ahí, no se desliza desde
      // la posición vieja.
      ble.emitir(4, 2, -70);
      await vaciarCola();
      expect(posiciones.last!.x, closeTo(20, 1e-9));
    });
  });

  test('detener() durante la precarga no deja un escaneo huérfano', () async {
    final otro = crearServicio();
    final recibidas = <Position?>[];
    final sub = otro.posicionStream.listen(recibidas.add);
    final escaneosAntes = ble.escaneosIniciados;
    final inicio = otro.iniciar();
    await otro.detener();
    await inicio;

    ble.emitir(4, 1, -70);
    await vaciarCola();
    expect(recibidas, isEmpty);
    expect(ble.escaneosIniciados, escaneosAntes);
    await sub.cancel();
    otro.dispose();
  });

  test('salir y volver a entrar durante la precarga se suscribe una vez',
      () async {
    final otro = crearServicio();
    final recibidas = <Position?>[];
    final sub = otro.posicionStream.listen(recibidas.add);
    final escaneosAntes = ble.escaneosIniciados;
    final primero = otro.iniciar();
    final detencion = otro.detener();
    final segundo = otro.iniciar();
    await Future.wait([primero, detencion, segundo]);

    ble.emitir(4, 1, -70);
    await vaciarCola();
    expect(recibidas, hasLength(1));
    expect(ble.escaneosIniciados, escaneosAntes + 1);
    await sub.cancel();
    otro.dispose();
  });
}
