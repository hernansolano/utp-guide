import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

/// Un anuncio BLE recibido por la radio, ya sin tipos del plugin.
class AnuncioBle {
  final String deviceId;
  final double rssi;

  /// Momento en que llegó el anuncio (no en que se procesó).
  final DateTime timestamp;

  /// Datos de fabricante de Apple (`0x004C`), donde viajan los iBeacons.
  final List<int>? datosApple;

  final bool esEddystone;

  const AnuncioBle({
    required this.deviceId,
    required this.rssi,
    required this.timestamp,
    this.datosApple,
    this.esEddystone = false,
  });
}

/// Acceso a la radio BLE y a los permisos del sistema.
///
/// Separa a `BleService` del plugin para poder probar su lógica (límite de
/// escaneos, recuperación, segundo plano) sin Bluetooth.
abstract interface class EscanerBle {
  /// `true` si el adaptador está encendido. Emite el valor actual al
  /// suscribirse y después cada cambio.
  Stream<bool> get adaptadorEncendido;

  /// Un evento por cada anuncio recibido. Los fallos del escaneo llegan
  /// como errores del stream.
  Stream<AnuncioBle> get anuncios;

  /// Pide los permisos que falten. `true` si quedan todos concedidos.
  Future<bool> solicitarPermisos();

  /// Consulta los permisos sin mostrar ningún diálogo.
  Future<bool> tienePermisos();

  /// `true` si la ubicación del sistema está encendida. Android no entrega
  /// resultados de escaneo con la ubicación apagada.
  Future<bool> ubicacionEncendida();

  /// Arranca un escaneo continuo; si ya había uno, lo reemplaza. Con
  /// [uuid], solo llegan los iBeacons de ese UUID.
  Future<void> iniciar({String? uuid});

  Future<void> detener();
}

/// [EscanerBle] real, con `flutter_blue_plus` y `permission_handler`.
class EscanerFlutterBluePlus implements EscanerBle {
  static const int _idFabricanteApple = 0x004C;

  /// Los tres hacen falta para recibir iBeacons en Android 12+. En
  /// versiones anteriores los de Bluetooth cuentan como concedidos.
  static const _permisos = [
    Permission.bluetoothScan,
    Permission.bluetoothConnect,
    Permission.locationWhenInUse,
  ];

  @override
  Stream<bool> get adaptadorEncendido => FlutterBluePlus.adapterState
      .map((e) => e == BluetoothAdapterState.on)
      .distinct();

  @override
  Stream<AnuncioBle> get anuncios =>
      FlutterBluePlus.onScanResults.expand((r) => r).map(_convertir);

  @override
  Future<bool> solicitarPermisos() async {
    if (kIsWeb) return false;
    if (!Platform.isAndroid) return true;
    try {
      await _permisos.request();
    } catch (e) {
      debugPrint('[EscanerBle] no se pudieron pedir los permisos: $e');
    }
    // El resultado de `request()` da por buena la ubicación aproximada, que
    // no alcanza para recibir balizas. `status` exige la precisa.
    return tienePermisos();
  }

  @override
  Future<bool> tienePermisos() async {
    if (kIsWeb) return false;
    if (!Platform.isAndroid) return true;
    try {
      for (final p in _permisos) {
        if (!await p.status.isGranted) return false;
      }
      return true;
    } catch (e) {
      debugPrint('[EscanerBle] no se pudieron leer los permisos: $e');
      return false;
    }
  }

  @override
  Future<bool> ubicacionEncendida() async {
    try {
      return await Permission.locationWhenInUse.serviceStatus.isEnabled;
    } catch (e) {
      // Ante la duda se intenta escanear: si está apagada, fallará `iniciar`.
      debugPrint('[EscanerBle] no se pudo leer el estado de ubicación: $e');
      return true;
    }
  }

  @override
  Future<void> iniciar({String? uuid}) => FlutterBluePlus.startScan(
        // Sin `oneByOne` el plugin reemite la lista completa de dispositivos
        // con cada anuncio y las lecturas se duplican.
        oneByOne: true,
        continuousUpdates: true,
        androidUsesFineLocation: true,
        withMsd: [
          if (uuid != null)
            MsdFilter(
              _idFabricanteApple,
              data: [0x02, 0x15, ..._bytesDeUuid(uuid)],
            ),
        ],
      );

  @override
  Future<void> detener() => FlutterBluePlus.stopScan();

  AnuncioBle _convertir(ScanResult r) => AnuncioBle(
        deviceId: r.device.remoteId.str,
        rssi: r.rssi.toDouble(),
        timestamp: r.timeStamp,
        datosApple: r.advertisementData.manufacturerData[_idFabricanteApple],
        esEddystone: _pareceEddystone(r.advertisementData),
      );

  /// Busca el UUID de servicio 0xFEAA en cualquier formato (16 bits o
  /// 128 bits canónico).
  bool _pareceEddystone(AdvertisementData datos) =>
      [...datos.serviceData.keys, ...datos.serviceUuids].any((guid) {
        final s = guid.str.toLowerCase();
        return s.startsWith('feaa') || s.contains('0000feaa-');
      });

  List<int> _bytesDeUuid(String uuid) {
    final hex = uuid.replaceAll('-', '');
    return [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }
}
