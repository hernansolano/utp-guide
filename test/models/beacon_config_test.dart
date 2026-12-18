import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/models/beacon_config.dart';

void main() {
  group('CalibracionPositioning.fromJson', () {
    test('sin snap_por_defecto el snap arranca encendido (producción)', () {
      expect(CalibracionPositioning.fromJson({}).snapPorDefecto, isTrue);
    });

    test('lee snap_por_defecto: false de los entornos de prueba', () {
      final cal = CalibracionPositioning.fromJson({'snap_por_defecto': false});
      expect(cal.snapPorDefecto, isFalse);
    });

    test('acepta enteros escritos con decimales', () {
      final cal = CalibracionPositioning.fromJson({
        'ventana_media_movil': 8.0,
        'expiracion_lectura_segundos': 3.0,
      });
      expect(cal.ventanaMediaMovil, 8);
      expect(cal.expiracionLecturaSegundos, 3);
    });

    test('recorta valores que romperían el cálculo', () {
      final cal = CalibracionPositioning.fromJson({
        'n_exponente_perdida': 0,
        'ventana_media_movil': 0,
        'tolerancia_snap_metros': -2,
        'expiracion_lectura_segundos': 0,
      });
      expect(cal.nExponentePerdida, CalibracionPositioning.nMinimo);
      expect(cal.ventanaMediaMovil, 1);
      expect(cal.toleranciaSnapMetros, 0);
      expect(cal.expiracionLecturaSegundos, 1);
    });

    test('los campos ausentes toman los defaults', () {
      final cal = CalibracionPositioning.fromJson({'n_exponente_perdida': 1.6});
      expect(cal.nExponentePerdida, 1.6);
      expect(cal.txPowerDbmDefault,
          CalibracionPositioning.defaults.txPowerDbmDefault);
      expect(cal.txPowerPorBaliza, isEmpty);
    });
  });

  group('txPower y distancia', () {
    const cal = CalibracionPositioning(
      txPowerDbmDefault: -59,
      nExponentePerdida: 1.6,
      ventanaMediaMovil: 8,
      toleranciaSnapMetros: 3,
      expiracionLecturaSegundos: 3,
      txPowerPorBaliza: {2: -55},
    );

    test('prioridad: aplicado en vivo, luego archivo, luego default', () {
      expect(cal.txPowerEfectivo(2, -61), -55);
      expect(cal.txPowerEfectivo(1, -61), -61);
      expect(cal.txPowerEfectivo(1, null), -59);
    });

    test('a txPower dBm la distancia es 1 m', () {
      expect(
        CalibracionPositioning.distanciaDesdeRssi(
            rssi: -59, txPower: -59, n: 1.6),
        closeTo(1, 1e-12),
      );
    });

    test('10·n dB más débil es 10 veces más lejos', () {
      expect(
        CalibracionPositioning.distanciaDesdeRssi(
            rssi: -75, txPower: -59, n: 1.6),
        closeTo(10, 1e-9),
      );
    });

    test('copyWith conserva lo que no se cambia', () {
      final otra = cal.copyWith(nExponentePerdida: 2.0);
      expect(otra.nExponentePerdida, 2.0);
      expect(otra.txPowerPorBaliza, {2: -55});
      expect(otra.snapPorDefecto, isTrue);
    });
  });
}
