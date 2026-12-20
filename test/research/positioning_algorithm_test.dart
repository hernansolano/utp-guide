import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/models/beacon_config.dart';
import 'package:utp_guide/models/beacon_reading.dart';
import 'package:utp_guide/research/algorithms/positioning_algorithm.dart';
import 'package:utp_guide/research/models/measurement_session.dart';
import 'package:utp_guide/research/services/research_exporter.dart';

const _balizas = {1: BeaconPos(0, 0), 2: BeaconPos(10, 0)};
const _cal = CalibracionPositioning(
  txPowerDbmDefault: -59,
  nExponentePerdida: 2,
  ventanaMediaMovil: 4,
  toleranciaSnapMetros: 3,
  expiracionLecturaSegundos: 3,
);
final _t0 = DateTime(2026, 12, 19, 10);

BeaconReading _lectura(int minor, double rssi, double segundos) =>
    BeaconReading(
      minor: minor,
      major: 4,
      rssi: rssi,
      timestamp: _t0.add(Duration(milliseconds: (segundos * 1000).round())),
    );

void main() {
  test('con señal constante los dos algoritmos dan la misma posición', () {
    final algos = [
      CentroideMovil(_balizas, _cal, 4),
      CentroideKalman(_balizas, _cal, 4),
    ];
    final finales = [
      for (final a in algos)
        [
          for (var i = 0; i < 20; i++)
            a.procesar(_lectura(1 + i % 2, i.isEven ? -59 : -65, i * 0.5)),
        ].last!.x,
    ];
    expect(finales[0], closeTo(finales[1], 1e-9));
    expect(finales[0], lessThan(5)); // más cerca de la baliza fuerte
  });

  test('la media móvil promedia dBm: un bajón no dispara la distancia', () {
    final a = CentroideMovil(_balizas, _cal, 4);
    a.procesar(_lectura(2, -69, 0));
    for (final rssi in [-69.0, -69.0, -69.0]) {
      a.procesar(_lectura(1, rssi, 0.1));
    }
    final x = a.procesar(_lectura(1, -89, 0.2))!.x;
    // Promedio −74 dBm → 5,62 m contra 3,16 m: 10·(1/10)/(1/10 + 1/31,6).
    expect(x, closeTo(7.6, 0.01));
  });

  test('Kalman depende del tiempo, no de cuántas lecturas lleguen', () {
    // Sin mediciones de por medio la incertidumbre crece con el tiempo, así
    // que tras un hueco largo pesa más lo nuevo.
    final corto = Kalman1D(-60, q: 0.01, r: 4)..update(-60, 1);
    final largo = Kalman1D(-60, q: 0.01, r: 4)..update(-60, 1);
    expect(largo.update(-80, 100), lessThan(corto.update(-80, 0.1)));
  });

  test('Kalman: la segunda lectura pesa casi igual que la primera', () {
    expect(Kalman1D(-60, q: 0.01, r: 4).update(-70, 1), closeTo(-65, 0.1));
  });

  for (final (nombre, crear) in [
    ('media móvil', () => CentroideMovil(_balizas, _cal, 4)),
    ('Kalman', () => CentroideKalman(_balizas, _cal, 4)),
  ]) {
    test('$nombre: una baliza que expira sale y vuelve sin historial', () {
      final a = crear();
      for (var i = 0; i < 4; i++) {
        a.procesar(_lectura(1, -90, i * 0.5));
      }
      // 10 s después solo se oye la 2: la 1 ya no cuenta.
      expect(a.procesar(_lectura(2, -69, 11))!.x, 10);
      // La 1 vuelve con la misma señal que la 2: queda justo en el medio.
      expect(a.procesar(_lectura(1, -69, 11.5))!.x, closeTo(5, 1e-9));
    });
  }

  group('CSV de EXP2', () {
    MeasurementSession sesion(Map<String, dynamic> extra) =>
        MeasurementSession.nueva(
          tipo: ExperimentType.exp2Comparacion,
          tester: 'Ana',
          metadata: {'punto_id': 'P1', 'layout': 'lineal', ...extra},
        )..muestras.add(MeasurementSample(
            timestamp: _t0,
            valores: {
              'minor': 1,
              'rssi': -70.0,
              'estimaciones': {
                'centroide_movil': {'x': 1.0, 'y': 2.0, 'error': 0.5},
              },
            },
          ));

    Map<String, String> fila(MeasurementSession s) {
      final (csv, filas) = ResearchExporter().csvExp2([s]);
      expect(filas, 1);
      final l = csv.trim().split('\n').map((e) => e.split(',')).toList();
      expect(l[1], hasLength(l[0].length));
      return Map.fromIterables(l[0], l[1]);
    }

    test('lleva RSSI, calibración, plataforma y versión', () {
      final f = fila(sesion({
        'version_algoritmos': versionAlgoritmosExp2,
        'plataforma': 'iOS',
        'n': 1.6,
        'tx_power_dbm': {'1': -59.0},
        'kalman_q': 0.01,
      }));
      expect(f['error_m'], '0.5');
      expect(f['beacon_minor'], '1');
      expect(f['rssi_dbm'], '-70.0');
      expect(f['tx_power_dbm'], '-59.0');
      expect(f['n'], '1.6');
      expect(f['plataforma'], 'iOS');
      expect(f['version_algoritmos'], '2');
    });

    test('una sesión vieja sale como versión 1', () {
      final f = fila(sesion(const {}));
      expect(f['version_algoritmos'], '1');
      expect(f['n'], '');
    });
  });
}
