import 'dart:collection';
import 'dart:math';
import '../../models/beacon_config.dart';
import '../../models/beacon_reading.dart';
import '../../models/position.dart';

/// Posición conocida de una baliza, para los algoritmos del modo
/// investigador (cargada de `beacon_config.json`).
class BeaconPos {
  final double x;
  final double y;
  final double? txPowerDbm;
  const BeaconPos(this.x, this.y, [this.txPowerDbm]);
}

/// Estimador de posición que procesa lecturas BLE una a una y mantiene
/// estado interno.
///
/// La clave del EXP2 (Q2): varios algoritmos corren en **paralelo sobre
/// las mismas lecturas**, así la comparación es justa (mismas condiciones
/// físicas exactas). Los dos filtran el **RSSI en dBm** y comparten todo lo
/// demás (path-loss, expiración y centroide): la diferencia que se mide es
/// solo la del filtro. Esta capa es independiente del `PositioningService`
/// de producción — no se toca el posicionamiento del modo usuario.
///
/// El reloj es el timestamp de las lecturas, no la hora del teléfono: la
/// misma secuencia da siempre el mismo resultado.
abstract class PositioningAlgorithm {
  /// Nombre estable para CSV/columnas (ej. `centroide_movil`).
  String get nombre;

  /// Etiqueta legible para la UI.
  String get etiqueta;

  /// Procesa una lectura y devuelve la posición estimada actual, o null
  /// si aún no hay balizas suficientes.
  Position? procesar(BeaconReading lectura);

  void reset();

  /// Parámetros propios del filtro, para guardarlos con la sesión.
  Map<String, num> get parametros;
}

/// Versión de los algoritmos del EXP2, guardada con cada sesión para no
/// mezclar datos que no son comparables:
///
/// - **1** (JIC 2026): la media móvil promediaba distancias y el ruido de
///   proceso de Kalman se sumaba una vez por lectura.
/// - **2** (2026-12-19): ambos filtran RSSI en dBm, Kalman usa el tiempo
///   entre lecturas y una baliza que expira empieza de cero al volver.
const int versionAlgoritmosExp2 = 2;

/// Filtro de Kalman 1D para suavizar una señal escalar (RSSI).
///
/// El ruido de proceso crece con el tiempo (`q · Δt`): el suavizado no
/// depende de si el teléfono entrega 1 lectura por segundo (iPhone) o 10
/// (Android).
class Kalman1D {
  double _x;
  double _p;
  final double q; // ruido de proceso, en dB² por segundo
  final double r; // ruido de medición, en dB²

  /// Arranca en la primera medición, cuya incertidumbre es la de cualquier
  /// medición: [r].
  Kalman1D(this._x, {required this.q, required this.r}) : _p = r;

  double update(double z, double dtSegundos) {
    _p += q * max(0.0, dtSegundos);
    final k = _p / (_p + r);
    _x += k * (z - _x);
    _p *= (1 - k);
    return _x;
  }
}

/// Estado por baliza: distancia filtrada vigente + último timestamp.
class _EstadoBaliza {
  double distancia;
  DateTime ultimo;
  _EstadoBaliza(this.distancia, this.ultimo);
}

/// Base con la trilateración por **centroide ponderado** (w = 1/d²) +
/// expiración de balizas. Las subclases solo definen cómo se filtra el RSSI
/// (media móvil vs Kalman) — todo lo demás es idéntico, para que la
/// comparación aísle el efecto del filtro.
abstract class _CentroideBase implements PositioningAlgorithm {
  final Map<int, BeaconPos> balizas;
  final CalibracionPositioning cal;
  final int piso;
  final Map<int, _EstadoBaliza> _estados = {};

  _CentroideBase(this.balizas, this.cal, this.piso);

  /// Modelo de path-loss: RSSI → distancia (metros). Misma fórmula que el
  /// Modo Usuario ([CalibracionPositioning.distanciaDesdeRssi]).
  double distanciaDe(double rssi, int minor) =>
      CalibracionPositioning.distanciaDesdeRssi(
        rssi: rssi,
        txPower: cal.txPowerEfectivo(minor, balizas[minor]?.txPowerDbm),
        n: cal.nExponentePerdida,
      );

  /// RSSI filtrado (dBm) de la baliza tras la nueva lectura, que llega
  /// [dt] segundos después de la anterior (0 en la primera).
  double filtrar(int minor, double rssi, double dt);

  /// Olvida el estado del filtro de una baliza.
  void olvidar(int minor);

  @override
  Position? procesar(BeaconReading r) {
    if (!balizas.containsKey(r.minor)) return null;
    _expirar(r.timestamp);
    final previo = _estados[r.minor];
    final dt = previo == null
        ? 0.0
        : r.timestamp.difference(previo.ultimo).inMicroseconds / 1e6;
    final distancia = distanciaDe(filtrar(r.minor, r.rssi, dt), r.minor);
    _estados[r.minor] = _EstadoBaliza(distancia, r.timestamp);
    return _centroide(r.timestamp);
  }

  /// Igual que en el Modo Usuario, una baliza que dejó de oírse sale del
  /// cálculo y pierde su historial: si vuelve, no arrastra lecturas viejas.
  void _expirar(DateTime ahora) {
    final umbral = Duration(seconds: cal.expiracionLecturaSegundos);
    _estados.removeWhere((minor, e) {
      final vencida = ahora.difference(e.ultimo) > umbral;
      if (vencida) olvidar(minor);
      return vencida;
    });
  }

  Position? _centroide(DateTime ahora) {
    double sx = 0, sy = 0, sw = 0;
    _estados.forEach((minor, e) {
      final b = balizas[minor]!;
      final w = 1.0 / max(e.distancia * e.distancia, 0.01);
      sx += b.x * w;
      sy += b.y * w;
      sw += w;
    });
    if (sw == 0) return null;
    return Position(x: sx / sw, y: sy / sw, piso: piso, timestamp: ahora);
  }

  @override
  void reset() => _estados.clear();
}

/// **Centroide + media móvil** — el filtro de la app: promedia los últimos
/// N RSSI por baliza (en dBm) antes de convertir a distancia y trilaterar.
/// No incluye lo que la app agrega después (snap y suavizado del punto).
class CentroideMovil extends _CentroideBase {
  final Map<int, Queue<double>> _ventanas = {};

  CentroideMovil(super.balizas, super.cal, super.piso);

  @override
  String get nombre => 'centroide_movil';
  @override
  String get etiqueta => 'Media móvil';
  @override
  Map<String, num> get parametros => {'ventana_lecturas': cal.ventanaMediaMovil};

  @override
  double filtrar(int minor, double rssi, double dt) {
    final q = _ventanas.putIfAbsent(minor, () => Queue<double>());
    q.add(rssi);
    while (q.length > cal.ventanaMediaMovil) {
      q.removeFirst();
    }
    return q.reduce((a, b) => a + b) / q.length;
  }

  @override
  void olvidar(int minor) => _ventanas.remove(minor);

  @override
  void reset() {
    super.reset();
    _ventanas.clear();
  }
}

/// **Centroide + Kalman** — suaviza el RSSI de cada baliza con un filtro
/// de Kalman 1D antes de convertir a distancia y trilaterar. Aísla el
/// efecto del filtro frente a la media móvil (Q2).
class CentroideKalman extends _CentroideBase {
  final double q;
  final double r;
  final Map<int, Kalman1D> _filtros = {};

  CentroideKalman(super.balizas, super.cal, super.piso,
      {this.q = 0.01, this.r = 4.0});

  @override
  String get nombre => 'centroide_kalman';
  @override
  String get etiqueta => 'Kalman';
  @override
  Map<String, num> get parametros => {'kalman_q': q, 'kalman_r': r};

  @override
  double filtrar(int minor, double rssi, double dt) {
    final f = _filtros[minor];
    if (f != null) return f.update(rssi, dt);
    _filtros[minor] = Kalman1D(rssi, q: q, r: r);
    return rssi;
  }

  @override
  void olvidar(int minor) => _filtros.remove(minor);

  @override
  void reset() {
    super.reset();
    _filtros.clear();
  }
}
