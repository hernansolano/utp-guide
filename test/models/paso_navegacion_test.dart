import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/models/nodo.dart';
import 'package:utp_guide/models/paso_navegacion.dart';
import 'package:utp_guide/models/tipo_nodo.dart';

/// Coordenadas en metros, X → derecha, Y → abajo (como el plano).
Nodo n(
  String id,
  double x,
  double y, {
  TipoNodo tipo = TipoNodo.interseccion,
}) =>
    Nodo(id: id, nombre: id, tipo: tipo, x: x, y: y, piso: 4, accesible: true);

void main() {
  group('PasoNavegacion.generarDesdeRuta', () {
    test('ruta vacía no da pasos', () {
      expect(PasoNavegacion.generarDesdeRuta([]), isEmpty);
    });

    test('origen == destino da un solo paso de "ya estás"', () {
      final pasos = PasoNavegacion.generarDesdeRuta([n('A', 0, 0)]);
      expect(pasos, hasLength(1));
      expect(pasos.single.instruccion, 'Ya estás en A');
    });

    test('un pasillo recto con muchos nodos es UN solo paso', () {
      final ruta = [for (var i = 0; i <= 5; i++) n('p$i', i * 2.0, 0)];
      final pasos = PasoNavegacion.generarDesdeRuta(ruta);
      expect(pasos.map((p) => p.instruccion), ['Camina 10 m', 'Llegaste a p5']);
      expect(pasos.first.distanciaMetros, closeTo(10, 1e-9));
      expect(pasos.first.destino.id, 'p5');
    });

    test('un desvío leve (< 25°) no se anuncia', () {
      // 10 m al este y luego 10 m con ~11° hacia abajo.
      final pasos = PasoNavegacion.generarDesdeRuta([
        n('A', 0, 0),
        n('B', 10, 0),
        n('C', 20, 2),
      ]);
      expect(pasos, hasLength(2));
      expect(pasos.first.giro, isNull);
    });

    test('cada giro real abre un paso y se acumulan los metros del tramo', () {
      // Este 4 m (2 segmentos), gira a la derecha (hacia abajo en pantalla)
      // y sigue 6 m (2 segmentos).
      final ruta = [
        n('A', 0, 0),
        n('B', 2, 0),
        n('C', 4, 0),
        n('D', 4, 3),
        n('E', 4, 6),
      ];
      final pasos = PasoNavegacion.generarDesdeRuta(ruta);
      expect(pasos.map((p) => p.instruccion), [
        'Camina 4 m',
        'Gira a la derecha, camina 6 m',
        'Llegaste a E',
      ]);
      expect(pasos.map((p) => p.inicio), [0, 2, 4]);
      expect(pasos.map((p) => p.indice), [0, 1, 2]);
    });

    test('giro a la izquierda (hacia arriba en pantalla)', () {
      final pasos = PasoNavegacion.generarDesdeRuta([
        n('A', 0, 10),
        n('B', 8, 10),
        n('C', 8, 0),
      ]);
      expect(pasos[1].instruccion, 'Gira a la izquierda, camina 10 m');
    });

    test('un giro corto final hacia la puerta se funde con la llegada', () {
      // Pasillo de 12 m y, al final, 2 m a la izquierda hasta la puerta.
      final ruta = [
        n('A', 0, 10),
        n('B', 6, 10),
        n('C', 12, 10),
        n('S', 12, 8, tipo: TipoNodo.salon),
      ];
      final pasos = PasoNavegacion.generarDesdeRuta(ruta);
      expect(pasos.map((p) => p.instruccion), [
        'Camina 12 m',
        'Llegaste: S está a tu izquierda',
      ]);
      // La llegada empieza en el último segmento (C → S).
      expect(pasos.last.inicio, 2);
      expect(pasos.last.distanciaMetros, 0);
    });

    test('un giro final largo NO se funde: es un paso propio', () {
      final ruta = [
        n('A', 0, 10),
        n('B', 12, 10),
        n('S', 12, 2, tipo: TipoNodo.salon),
      ];
      final pasos = PasoNavegacion.generarDesdeRuta(ruta);
      expect(pasos.map((p) => p.instruccion), [
        'Camina 12 m',
        'Gira a la izquierda, camina 8 m',
        'Llegaste a S',
      ]);
    });

    test('si la ruta es solo un giro corto, no se funde (no hay tramo previo '
        'del que colgarlo)', () {
      final pasos = PasoNavegacion.generarDesdeRuta([
        n('A', 0, 0),
        n('S', 2, 0, tipo: TipoNodo.salon),
      ]);
      expect(pasos.map((p) => p.instruccion), ['Camina 2 m', 'Llegaste a S']);
    });
  });

  group('locución (texto para la voz)', () {
    List<String> voz(List<Nodo> ruta) =>
        [for (final p in PasoNavegacion.generarDesdeRuta(ruta)) p.locucion];

    test('frases completas, sin nombres del plano ni "m"', () {
      expect(
        voz([
          n('A', 0, 10),
          n('B', 14, 10),
          n('C', 14, 3),
          n('Lab. de Química (1-109)', 16, 3, tipo: TipoNodo.salon),
        ]),
        [
          'Camina unos 15 metros.',
          'Gira a la izquierda y camina unos 7 metros.',
          'Llegaste. Tu destino está a tu derecha.',
        ],
      );
    });

    test('un tramo de menos de 1,5 m son "unos pasos"', () {
      expect(voz([n('A', 0, 0), n('B', 0.8, 0)]),
          ['Camina unos pasos.', 'Llegaste a tu destino.']);
    });

    test('giros leves, cerrados y media vuelta', () {
      String giro(double x, double y) =>
          voz([n('A', 0, 0), n('B', 10, 0), n('C', 10 + x, y)])[1];
      expect(giro(5, 5), 'Gira un poco a la derecha y camina unos 7 metros.');
      expect(giro(-5, -5),
          'Haz un giro cerrado a la izquierda y camina unos 7 metros.');
      expect(giro(-5, 0), 'Da media vuelta y camina unos 5 metros.');
    });
  });
}
