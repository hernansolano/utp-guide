import 'dart:math';

import '../models/nodo.dart';
import '../models/paso_navegacion.dart';

/// Avance del usuario sobre una ruta: en qué paso va y cuánto le falta.
///
/// La ruta queda fija mientras el usuario la sigue. Antes se recalculaba
/// desde el nodo más cercano a cada rato, y al llegar a una esquina la ruta
/// nueva empezaba justo ahí: el "Gira a la derecha" desaparecía de la
/// pantalla y de la voz. Ahora la pantalla solo pide otra ruta cuando el
/// usuario se desvía ([desviado]).
class SeguimientoRuta {
  SeguimientoRuta(this.ruta) : pasos = PasoNavegacion.generarDesdeRuta(ruta) {
    for (int i = 0; i < ruta.length - 1; i++) {
      _acumulado.add(
        _acumulado.last + _distancia(ruta[i + 1], ruta[i].x, ruta[i].y),
      );
    }
  }

  final List<Nodo> ruta;
  final List<PasoNavegacion> pasos;

  /// Metros desde el inicio de la ruta hasta cada nodo.
  final List<double> _acumulado = [0];

  /// Metros recorridos sobre la ruta; null hasta la primera posición.
  double? _avance;

  int _pasoActual = 0;
  int get pasoActual => _pasoActual;

  double get largo => _acumulado.last;

  /// Metros que faltan hasta el destino, siguiendo la ruta.
  double get restante => largo - (_avance ?? 0);

  double _distanciaARuta = 0;

  /// Metros entre la última posición y el punto más cercano de la ruta.
  double get distanciaARuta => _distanciaARuta;

  /// Más lejos que esto de la ruta, el usuario se desvió. Queda por encima
  /// del error de las balizas (2 a 3 m).
  static const double _desvioMetros = 4;

  bool get desviado => _distanciaARuta > _desvioMetros;

  /// Un giro se anuncia cuando faltan estos metros para la esquina, no
  /// después de pasarla. Es parecido al error de las balizas (2 a 3 m).
  static const double _anticipoGiroMetros = 2;

  /// Cuánto hay que retroceder para volver al paso anterior. Evita que el
  /// ruido de la señal repita el anuncio en cada esquina.
  static const double _retrocesoMetros = 3;

  /// Con una ruta sin giro final, se llega a esta distancia del destino.
  static const double _llegadaMetros = 1;

  /// Peso de alejarse del avance anterior al proyectar la posición. Donde la
  /// ruta pasa cerca de sí misma (dos pasillos paralelos) evita que el ruido
  /// salte al otro tramo.
  static const double _pesoContinuidad = 0.1;

  /// Registra una posición nueva, en metros. Lejos de la ruta no se avanza:
  /// un salto de la señal no debe anunciar un giro ni la llegada.
  void actualizar(double x, double y) {
    if (ruta.isEmpty) return;
    final avance = _proyectar(x, y);
    if (desviado) return;
    _avance = avance;

    final ultimo = pasos.length - 1;
    if (_distancia(ruta.last, x, y) < _llegadaMetros) {
      _pasoActual = ultimo;
      return;
    }
    var nuevo = 0;
    for (int k = 1; k <= ultimo; k++) {
      // La llegada sin giro empieza en el destino: ya se revisó arriba.
      if (pasos[k].inicio == ruta.length - 1) break;
      if (avance >= _inicioAnuncio(k)) nuevo = k;
    }
    if (nuevo < _pasoActual &&
        avance > _inicioAnuncio(_pasoActual) - _retrocesoMetros) {
      return;
    }
    _pasoActual = nuevo;
  }

  /// Avance a partir del cual se anuncia el paso [k]. En un tramo corto el
  /// anticipo se reduce a la mitad del tramo, para no saltarse su paso.
  double _inicioAnuncio(int k) {
    final esquina = _acumulado[pasos[k].inicio];
    final tramo = esquina - _acumulado[pasos[k - 1].inicio];
    return esquina - min(_anticipoGiroMetros, tramo / 2);
  }

  static double _distancia(Nodo n, double x, double y) =>
      sqrt(pow(n.x - x, 2) + pow(n.y - y, 2));

  /// Avance del punto de la ruta que le corresponde a (x, y). Actualiza
  /// [distanciaARuta].
  double _proyectar(double x, double y) {
    final previo = _avance;
    var resultado = 0.0;
    _distanciaARuta = _distancia(ruta.first, x, y);
    var mejorCosto = double.infinity;
    for (int i = 0; i < ruta.length - 1; i++) {
      final a = ruta[i];
      final b = ruta[i + 1];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final l2 = dx * dx + dy * dy;
      final t = l2 == 0
          ? 0.0
          : (((x - a.x) * dx + (y - a.y) * dy) / l2).clamp(0.0, 1.0);
      final d = sqrt(pow(x - a.x - t * dx, 2) + pow(y - a.y - t * dy, 2));
      final avance = _acumulado[i] + t * sqrt(l2);
      final costo =
          d + (previo == null ? 0 : _pesoContinuidad * (avance - previo).abs());
      if (costo < mejorCosto) {
        mejorCosto = costo;
        _distanciaARuta = d;
        resultado = avance;
      }
    }
    return resultado;
  }
}
