import 'dart:async';

import 'package:dchs_flutter_beacon/dchs_flutter_beacon.dart';
import 'package:dchs_flutter_beacon/dchs_flutter_beacon_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/services/ble_service.dart';
import 'package:utp_guide/services/ibeacon_core_location_service.dart';

/// Imita al plugin en iOS: con el permiso ya decidido, `requestAuthorization`
/// no responde nunca (Core Location no vuelve a llamar al delegado).
class _PluginFalso extends DchsFlutterBeaconPlatform {
  AuthorizationStatus permiso = AuthorizationStatus.notDetermined;
  bool ubicacion = true;
  BluetoothState bluetooth = BluetoothState.stateOn;
  AuthorizationStatus? tipoPedido;
  int solicitudes = 0;
  int ajustesAbiertos = 0;

  /// Cantidad de ranging activos.
  int ranging_ = 0;

  final _permisos = StreamController<AuthorizationStatus>.broadcast();
  final _bt = StreamController<BluetoothState>.broadcast();

  void cambiarPermiso(AuthorizationStatus s) {
    permiso = s;
    _permisos.add(s);
  }

  void cambiarBluetooth(BluetoothState s) {
    bluetooth = s;
    _bt.add(s);
  }

  @override
  Future<bool> setLocationAuthorizationTypeDefault(
      AuthorizationStatus s) async {
    tipoPedido = s;
    return true;
  }

  @override
  Future<bool> initializeScanning() async => true;
  @override
  Future<AuthorizationStatus> get authorizationStatus async => permiso;
  @override
  Future<bool> get checkLocationServicesIfEnabled async => ubicacion;
  @override
  Future<BluetoothState> get bluetoothState async => bluetooth;
  @override
  Future<bool> get requestAuthorization {
    solicitudes++;
    return Completer<bool>().future;
  }

  @override
  Future<bool> get openApplicationSettings async {
    ajustesAbiertos++;
    return true;
  }

  @override
  Stream<AuthorizationStatus> authorizationStatusChanged() => _permisos.stream;
  @override
  Stream<BluetoothState> bluetoothStateChanged() => _bt.stream;
  @override
  Stream<RangingResult> ranging(List<Region> regions) =>
      StreamController<RangingResult>.broadcast(
        onListen: () => ranging_++,
        onCancel: () => ranging_--,
      ).stream;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late _PluginFalso plugin;
  late IbeaconCoreLocationService servicio;

  setUp(() {
    DchsFlutterBeaconPlatform.instance = plugin = _PluginFalso();
    servicio = IbeaconCoreLocationService();
  });
  tearDown(() => servicio.dispose());

  test('con el permiso negado avisa y no se queda esperando', () async {
    plugin.permiso = AuthorizationStatus.denied;
    await servicio.iniciarEscaneo().timeout(const Duration(seconds: 2));
    expect(servicio.estadoActual, BleEstado.permisosNegados);
    expect(plugin.solicitudes, 0);
    expect(plugin.ranging_, 0);
  });

  test('pide el permiso "al usar la app" y escanea al concederlo', () async {
    await servicio.iniciarEscaneo();
    expect(servicio.estadoActual, BleEstado.solicitandoPermisos);
    expect(plugin.tipoPedido, AuthorizationStatus.whenInUse);
    expect(plugin.solicitudes, 1);

    plugin.cambiarPermiso(AuthorizationStatus.whenInUse);
    await pumpEventQueue();
    expect(servicio.estadoActual, BleEstado.escaneando);
    expect(plugin.ranging_, 1);
  });

  test('si se concede después en Ajustes, arranca solo', () async {
    plugin.permiso = AuthorizationStatus.denied;
    await servicio.iniciarEscaneo();
    plugin.cambiarPermiso(AuthorizationStatus.whenInUse);
    await pumpEventQueue();
    expect(servicio.estadoActual, BleEstado.escaneando);
    expect(plugin.ranging_, 1);
  });

  test('si se quita el permiso, deja de escanear y avisa', () async {
    plugin.permiso = AuthorizationStatus.whenInUse;
    await servicio.iniciarEscaneo();
    plugin.cambiarPermiso(AuthorizationStatus.denied);
    await pumpEventQueue();
    expect(servicio.estadoActual, BleEstado.permisosNegados);
    expect(plugin.ranging_, 0);
  });

  test('con la ubicación apagada lo distingue del permiso negado', () async {
    plugin
      ..permiso = AuthorizationStatus.denied
      ..ubicacion = false;
    await servicio.iniciarEscaneo();
    expect(servicio.estadoActual, BleEstado.ubicacionApagada);
  });

  test('Bluetooth apagado avisa y se recupera; sin permiso de BT escanea',
      () async {
    plugin
      ..permiso = AuthorizationStatus.whenInUse
      ..bluetooth = BluetoothState.stateOff;
    await servicio.iniciarEscaneo();
    expect(servicio.estadoActual, BleEstado.bluetoothApagado);
    plugin.cambiarBluetooth(BluetoothState.stateOn);
    await pumpEventQueue();
    expect(servicio.estadoActual, BleEstado.escaneando);
    plugin.cambiarBluetooth(BluetoothState.stateUnauthorized);
    await pumpEventQueue();
    expect(servicio.estadoActual, BleEstado.escaneando);
  });

  test('detener mientras arranca no deja el ranging encendido', () async {
    plugin.permiso = AuthorizationStatus.whenInUse;
    final inicio = servicio.iniciarEscaneo();
    await servicio.detenerEscaneo();
    await inicio;
    await pumpEventQueue();
    expect(servicio.estadoActual, BleEstado.inactivo);
    expect(plugin.ranging_, 0);
  });

  test('detener y reiniciar seguido deja un solo ranging', () async {
    plugin.permiso = AuthorizationStatus.whenInUse;
    await servicio.iniciarEscaneo();
    final parada = servicio.detenerEscaneo();
    await servicio.iniciarEscaneo();
    await parada;
    expect(servicio.estadoActual, BleEstado.escaneando);
    expect(plugin.ranging_, 1);
  });

  test('reintentar: espera la respuesta del diálogo; ya negado abre Ajustes',
      () async {
    final respuesta = servicio.reintentarPermisos();
    await pumpEventQueue();
    plugin.cambiarPermiso(AuthorizationStatus.denied);
    expect(await respuesta, isFalse);
    expect(plugin.ajustesAbiertos, 0);

    expect(await servicio.reintentarPermisos(), isFalse);
    expect(plugin.ajustesAbiertos, 1);
  });
}
