import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/models/nodo.dart';
import 'package:utp_guide/models/tipo_nodo.dart';
import 'package:utp_guide/services/seguimiento_ruta.dart';

SeguimientoRuta ruta(List<(double, double)> puntos) => SeguimientoRuta([
      for (final (i, (x, y)) in puntos.indexed)
        Nodo(
          id: 'n$i',
          nombre: 'n$i',
          tipo: TipoNodo.interseccion,
          x: x,
          y: y,
          piso: 4,
          accesible: true,
        ),
    ]);

void main() {
  // 20 m al este, 10 m al sur, 10 m al este.
  SeguimientoRuta enL() =>
      ruta([(0, 0), (10, 0), (20, 0), (20, 10), (30, 10)]);

  int paso(SeguimientoRuta s, double x, double y) {
    s.actualizar(x, y);
    return s.pasoActual;
  }

  test('el paso cambia 2 m antes de cada esquina', () {
    final s = enL();
    expect(paso(s, 17.9, 0), 0);
    expect(paso(s, 18.1, 0), 1);
    expect(paso(s, 20, 7.9), 1);
    expect(paso(s, 20, 8.1), 2);
    expect(paso(s, 29.5, 10), s.pasos.length - 1);
  });

  test('el ruido en la esquina no repite el paso; retroceder de verdad sí', () {
    final s = enL();
    expect(paso(s, 18.5, 0), 1);
    expect(paso(s, 16, 0), 1);
    expect(paso(s, 18.5, 1), 1);
    expect(paso(s, 14, 0), 0);
  });

  test('un tramo de 1,5 m entre dos giros no se salta', () {
    final s = ruta([(0, 0), (10, 0), (10, 1.5), (20, 1.5)]);
    expect(paso(s, 9, 0), 1);
    expect(paso(s, 10, 0.5), 1);
    expect(paso(s, 10, 1.2), 2);
  });

  test('un giro corto final a la puerta se anuncia como llegada', () {
    final s = ruta([(0, 0), (10, 0), (10, 2)]);
    expect(s.pasos, hasLength(2));
    expect(paso(s, 7, 0), 0);
    expect(paso(s, 8.5, 0), 1);
  });

  test('restante y distancia a la ruta', () {
    final s = enL();
    expect(s.restante, 40);
    s.actualizar(5, 3);
    expect(s.restante, closeTo(35, 1e-9));
    expect(s.distanciaARuta, closeTo(3, 1e-9));
  });

  test('entre dos pasillos paralelos de la ruta no salta de uno a otro', () {
    // Ida por y = 0 y vuelta por y = 4.
    final s = ruta([(0, 0), (30, 0), (30, 4), (0, 4)]);
    s.actualizar(10, 0);
    s.actualizar(11, 2.4); // ruido: algo más cerca de la vuelta
    expect(s.restante, closeTo(64 - 11, 1e-9));
  });

  test('un punto lejos de la ruta no mueve el paso ni lo que falta', () {
    final s = enL()..actualizar(5, 0);
    expect(paso(s, 26, 16), 0);
    expect(s.desviado, isTrue);
    expect(s.restante, 35);
    expect(paso(s, 6, 0), 0);
    expect(s.desviado, isFalse);
  });

  test('rutas de cero y un nodo', () {
    final vacia = ruta([])..actualizar(1, 1);
    expect(vacia.pasos, isEmpty);
    final unica = ruta([(0, 0)])..actualizar(3, 4);
    expect(unica.pasoActual, 0);
    expect(unica.distanciaARuta, 5);
  });
}
