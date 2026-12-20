import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/models/advertisement_crudo.dart';
import 'package:utp_guide/models/beacon_reading.dart';
import 'package:utp_guide/services/ble_service.dart';
import 'package:utp_guide/services/escaner_ble.dart';

const _uuid = '12345678-1234-1234-1234-123456789abc';
const _otroUuid = '11111111-2222-3333-4444-555555555555';

/// Radio falsa: registra cada inicio y deja simular permisos, adaptador,
/// ubicación y fallos.
class _EscanerFalso implements EscanerBle {
  final _adaptador = StreamController<bool>.broadcast();
  final _anuncios = StreamController<AnuncioBle>.broadcast();

  bool permisos = true;
  bool ubicacion = true;
  bool encendido = true;
  bool escaneando = false;
  int solicitudes = 0;
  Object? errorAlIniciar;

  /// Si no es null, `solicitarPermisos` espera a que se complete.
  Completer<void>? dialogo;

  /// UUID de filtro de cada inicio (`null` = sin filtro).
  final inicios = <String?>[];

  void cambiarAdaptador(bool valor) {
    encendido = valor;
    _adaptador.add(valor);
  }

  void anunciar(AnuncioBle a) => _anuncios.add(a);
  void fallar(Object e) => _anuncios.addError(e);

  @override
  Stream<bool> get adaptadorEncendido async* {
    yield encendido;
    yield* _adaptador.stream;
  }

  @override
  Stream<AnuncioBle> get anuncios => _anuncios.stream;
  @override
  Future<bool> solicitarPermisos() async {
    solicitudes++;
    await dialogo?.future;
    return permisos;
  }

  @override
  Future<bool> tienePermisos() async => permisos;
  @override
  Future<bool> ubicacionEncendida() async => ubicacion;
  @override
  Future<void> iniciar({String? uuid}) async {
    inicios.add(uuid);
    if (errorAlIniciar case final e?) throw e;
    escaneando = true;
  }

  @override
  Future<void> detener() async => escaneando = false;
}

AnuncioBle _iBeacon({
  String uuid = _uuid,
  int major = 4,
  int minor = 1,
  double rssi = -70,
  DateTime? timestamp,
}) {
  final hex = uuid.replaceAll('-', '');
  return AnuncioBle(
    deviceId: 'AA:BB',
    rssi: rssi,
    timestamp: timestamp ?? DateTime(2026),
    datosApple: [
      0x02, 0x15, //
      for (var i = 0; i < 32; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
      major >> 8, major & 0xFF, minor >> 8, minor & 0xFF, 0xC5,
    ],
  );
}

void main() {
  late _EscanerFalso radio;
  late BleService ble;
  late List<BeaconReading> lecturas;

  /// Crea el servicio con el reloj falso de `testWidgets`, que avanza con
  /// `tester.pump(duración)`.
  void crear(WidgetTester tester) {
    radio = _EscanerFalso();
    ble = BleService(
      uuidObjetivo: _uuid,
      escaner: radio,
      reloj: () => tester.binding.clock.now(),
    );
    lecturas = [];
    ble.beaconStream.listen(lecturas.add);
  }

  Future<void> iniciar(WidgetTester tester) async {
    unawaited(ble.iniciarEscaneo());
    await tester.pump();
  }

  Future<void> cerrar(WidgetTester tester) async {
    ble.dispose();
    await tester.pump();
  }

  void cicloDeVida(WidgetTester tester, List<AppLifecycleState> estados) {
    estados.forEach(tester.binding.handleAppLifecycleStateChanged);
  }

  void ocultar(WidgetTester tester) => cicloDeVida(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]);

  void mostrar(WidgetTester tester) => cicloDeVida(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);

  group('lecturas', () {
    testWidgets('cada anuncio produce una sola lectura, con su hora',
        (tester) async {
      crear(tester);
      await iniciar(tester);
      final hora = DateTime(2026, 1, 1, 10);
      radio.anunciar(_iBeacon(minor: 1, rssi: -60, timestamp: hora));
      radio.anunciar(_iBeacon(minor: 2, rssi: -75));
      await tester.pump();

      expect(lecturas.map((l) => (l.major, l.minor, l.rssi)),
          [(4, 1, -60.0), (4, 2, -75.0)]);
      expect(lecturas.first.timestamp, hora);
      await cerrar(tester);
    });

    testWidgets('descarta otro UUID, RSSI imposible y lo que no es iBeacon',
        (tester) async {
      crear(tester);
      final crudos = <AdvertisementCrudo>[];
      ble.advertisementsCrudosStream.listen(crudos.add);
      await iniciar(tester);
      radio.anunciar(_iBeacon(uuid: _otroUuid));
      radio.anunciar(_iBeacon(rssi: 127));
      radio.anunciar(AnuncioBle(
          deviceId: 'CC', rssi: -50, timestamp: DateTime(2026)));
      await tester.pump();

      expect(lecturas, isEmpty);
      expect(crudos.map((c) => c.aceptado), [false, false, false]);
      await cerrar(tester);
    });
  });

  group('escaneo continuo', () {
    testWidgets('no se relanza cada pocos segundos; se renueva a los 8 min',
        (tester) async {
      crear(tester);
      await iniciar(tester);
      await tester.pump(const Duration(minutes: 7));
      expect(radio.inicios, [_uuid]);
      expect(ble.estadoActual, BleEstado.escaneando);

      await tester.pump(const Duration(minutes: 1));
      expect(radio.inicios, hasLength(2));
      await cerrar(tester);
    });

    testWidgets('nunca pasa de 4 inicios en 30 s', (tester) async {
      crear(tester);
      for (var i = 0; i < 6; i++) {
        await iniciar(tester);
        if (i < 5) await ble.detenerEscaneo();
        await tester.pump(const Duration(seconds: 1));
      }
      expect(radio.inicios, hasLength(4));

      await tester.pump(const Duration(seconds: 25));
      expect(radio.inicios, hasLength(5));
      expect(radio.escaneando, isTrue);
      await cerrar(tester);
    });

    testWidgets('abrir el diagnóstico quita el filtro por UUID',
        (tester) async {
      crear(tester);
      await iniciar(tester);
      final sub = ble.advertisementsCrudosStream.listen((_) {});
      await tester.pump();
      expect(radio.inicios, [_uuid, null]);
      unawaited(sub.cancel());
      await cerrar(tester);
    });
  });

  group('recuperación', () {
    testWidgets('Bluetooth: avisa al apagarse y reanuda al encenderse',
        (tester) async {
      crear(tester);
      radio.encendido = false;
      await iniciar(tester);
      expect(ble.estadoActual, BleEstado.bluetoothApagado);
      expect(radio.inicios, isEmpty);

      radio.cambiarAdaptador(true);
      await tester.pump();
      expect(ble.estadoActual, BleEstado.escaneando);

      radio.cambiarAdaptador(false);
      await tester.pump();
      expect(ble.estadoActual, BleEstado.bluetoothApagado);
      expect(radio.escaneando, isFalse);
      await cerrar(tester);
    });

    testWidgets('ubicación apagada: avisa y reanuda al encenderla',
        (tester) async {
      crear(tester);
      radio.ubicacion = false;
      await iniciar(tester);
      expect(ble.estadoActual, BleEstado.ubicacionApagada);
      expect(radio.inicios, isEmpty);

      radio.ubicacion = true;
      await tester.pump(const Duration(seconds: 3));
      expect(ble.estadoActual, BleEstado.escaneando);
      await cerrar(tester);
    });

    testWidgets('reintenta si el escaneo falla al iniciar o después',
        (tester) async {
      crear(tester);
      radio.errorAlIniciar = Exception('registro fallido');
      await iniciar(tester);
      expect(ble.estadoActual, BleEstado.error);

      radio.errorAlIniciar = null;
      await tester.pump(const Duration(seconds: 10));
      expect(ble.estadoActual, BleEstado.escaneando);

      radio.fallar(Exception('onScanFailed'));
      await tester.pump();
      expect(ble.estadoActual, BleEstado.error);
      await tester.pump(const Duration(seconds: 10));
      expect(ble.estadoActual, BleEstado.escaneando);
      await cerrar(tester);
    });
  });

  group('segundo plano', () {
    testWidgets('apaga la radio al ocultarse y la reanuda al volver',
        (tester) async {
      crear(tester);
      await iniciar(tester);
      ocultar(tester);
      await tester.pump(const Duration(minutes: 20));
      expect(radio.escaneando, isFalse);
      expect(radio.inicios, hasLength(1));

      mostrar(tester);
      await tester.pump();
      expect(radio.escaneando, isTrue);
      expect(radio.solicitudes, 1, reason: 'al volver no vuelve a preguntar');
      await cerrar(tester);
    });

    testWidgets('detecta al volver los permisos dados en Ajustes',
        (tester) async {
      crear(tester);
      radio.permisos = false;
      await iniciar(tester);
      expect(ble.estadoActual, BleEstado.permisosNegados);

      ocultar(tester);
      radio.permisos = true;
      mostrar(tester);
      await tester.pump();
      expect(ble.estadoActual, BleEstado.escaneando);
      await cerrar(tester);
    });
  });

  testWidgets('detener mientras se piden los permisos no deja escaneando',
      (tester) async {
    crear(tester);
    radio.dialogo = Completer<void>();
    await iniciar(tester);
    await ble.detenerEscaneo();
    radio.dialogo!.complete();
    await tester.pump(const Duration(minutes: 1));
    expect(radio.inicios, isEmpty);
    expect(ble.estadoActual, BleEstado.inactivo);
    await cerrar(tester);
  });

  testWidgets('salir y volver a entrar durante el permiso escanea una vez',
      (tester) async {
    crear(tester);
    radio.dialogo = Completer<void>();
    await iniciar(tester);
    await ble.detenerEscaneo();
    await iniciar(tester);
    radio.dialogo!.complete();
    await tester.pump();
    expect(radio.inicios, hasLength(1));
    expect(ble.estadoActual, BleEstado.escaneando);
    await cerrar(tester);
  });
}
