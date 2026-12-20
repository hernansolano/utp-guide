import 'dart:math';

import 'package:material_ui/material_ui.dart' show IconData, Icons;

import 'nodo.dart';

/// Un paso de navegación es una instrucción que el usuario debe seguir:
/// "camina N metros", "gira a la izquierda y camina N metros" o "llegaste".
///
/// Se construye a partir de la lista de nodos de la ruta (output de
/// [RoutingService.calcularRuta]) con [generarDesdeRuta]. Un paso cubre un
/// **tramo**: uno o varios segmentos seguidos sin giro entre ellos (el grafo
/// pone nodos de pasillo cada pocos metros; sin fusionar, un pasillo recto
/// salía como "sigue recto, camina 1 m" repetido).
///
/// Ejemplo: ruta `[A, B, C, D, E]` con giro solo en C produce 3 pasos:
///   - Paso 0: caminar de A a C (B está en línea recta)
///   - Paso 1: girar en C, caminar hasta E
///   - Paso 2: "Llegaste a [destino]"
/// Si el último tramo es un giro corto hasta la puerta, se funde con la
/// llegada: "Llegaste: [destino] está a tu derecha".
class PasoNavegacion {
  /// Texto humano de la instrucción.
  ///   "Camina 8 m"
  ///   "Gira a la izquierda, camina 5 m"
  ///   "Llegaste a Salón 101"
  final String instruccion;

  /// La misma instrucción, escrita para leerse en voz alta. No lleva
  /// abreviaturas, códigos ni nombres del plano ("Lab. … (1-109)" se lee
  /// mal), y la distancia va redondeada ([_metrosHablados]).
  ///   "Gira a la izquierda y camina unos 5 metros."
  ///   "Llegaste. Tu destino está a tu derecha."
  final String locucion;

  /// Texto corto del giro, sin la parte de distancia.
  ///   "Gira a la derecha", "Da media vuelta", null si es el paso inicial
  ///   (sin giro previo) o la llegada.
  final String? giro;

  /// Icono apropiado para mostrar en la UI (flecha de giro, recta, llegada).
  final IconData icono;

  /// Metros que el usuario debe caminar en este paso. 0 para la llegada.
  final double distanciaMetros;

  /// Nodo al que se llega tras completar este paso.
  final Nodo destino;

  /// Posición del paso dentro de la lista (0 = primero, last = llegada).
  final int indice;

  /// Índice en la ruta del nodo donde empieza el paso. Con él,
  /// `SeguimientoRuta` sabe en qué paso va el usuario.
  final int inicio;

  const PasoNavegacion({
    required this.instruccion,
    required this.locucion,
    required this.giro,
    required this.icono,
    required this.distanciaMetros,
    required this.destino,
    required this.indice,
    required this.inicio,
  });

  /// Por debajo de este ángulo (grados) un cambio de dirección no se
  /// anuncia: el tramo sigue.
  static const double _umbralRectoGrados = 25;

  /// Un último tramo más corto que esto, con giro, es "la puerta está a tu
  /// izquierda/derecha" y se anuncia junto con la llegada.
  static const double _tramoPuertaMetros = 3.5;

  /// Construye la lista completa de pasos de navegación a partir de una
  /// ruta (lista ordenada de nodos desde origen a destino).
  ///
  /// Si la ruta tiene menos de 2 nodos (caso degenerado: origen == destino),
  /// devuelve un solo paso de "Ya estás en el destino".
  static List<PasoNavegacion> generarDesdeRuta(List<Nodo> ruta) {
    if (ruta.isEmpty) return [];
    if (ruta.length == 1) {
      return [
        PasoNavegacion(
          instruccion: 'Ya estás en ${ruta.first.nombre}',
          locucion: 'Ya estás en tu destino.',
          giro: null,
          icono: Icons.flag_rounded,
          distanciaMetros: 0,
          destino: ruta.first,
          indice: 0,
          inicio: 0,
        ),
      ];
    }

    // 1. Tramos: segmentos seguidos sin giro entre ellos.
    final tramos = <_Tramo>[_Tramo(0, 1, null)];
    for (int i = 1; i < ruta.length - 1; i++) {
      final giro = _clasificarGiro(ruta[i - 1], ruta[i], ruta[i + 1]);
      if (giro.esRecto) {
        tramos.last.fin = i + 1;
      } else {
        tramos.add(_Tramo(i, i + 1, giro));
      }
    }

    // 2. Giro final corto hacia la puerta → se anuncia con la llegada.
    _ClasificacionGiro? ladoPuerta;
    var inicioLlegada = ruta.length - 1;
    final ultimo = tramos.last;
    if (tramos.length > 1 &&
        ultimo.giro != null &&
        _largo(ruta, ultimo) < _tramoPuertaMetros &&
        ultimo.giro!.lado != null) {
      ladoPuerta = ultimo.giro;
      inicioLlegada = ultimo.inicio;
      tramos.removeLast();
    }

    // 3. Un paso por tramo + la llegada.
    final pasos = <PasoNavegacion>[];
    for (final t in tramos) {
      final dist = _largo(ruta, t);
      final g = t.giro;
      pasos.add(
        PasoNavegacion(
          instruccion: g == null
              ? 'Camina ${_formatearMetros(dist)}'
              : '${g.texto}, camina ${_formatearMetros(dist)}',
          locucion: g == null
              ? 'Camina ${_metrosHablados(dist)}.'
              : '${g.hablado} y camina ${_metrosHablados(dist)}.',
          giro: g?.texto,
          icono: g?.icono ?? Icons.straight_rounded,
          distanciaMetros: dist,
          destino: ruta[t.fin],
          indice: pasos.length,
          inicio: t.inicio,
        ),
      );
    }
    final destino = ruta.last;
    pasos.add(
      PasoNavegacion(
        instruccion: ladoPuerta == null
            ? 'Llegaste a ${destino.nombre}'
            : 'Llegaste: ${destino.nombre} está a tu ${ladoPuerta.lado}',
        locucion: ladoPuerta == null
            ? 'Llegaste a tu destino.'
            : 'Llegaste. Tu destino está a tu ${ladoPuerta.lado}.',
        giro: null,
        icono: Icons.flag_rounded,
        distanciaMetros: 0,
        destino: destino,
        indice: pasos.length,
        inicio: inicioLlegada,
      ),
    );
    return pasos;
  }

  static double _largo(List<Nodo> ruta, _Tramo t) {
    var total = 0.0;
    for (int i = t.inicio; i < t.fin; i++) {
      total += _distancia(ruta[i], ruta[i + 1]);
    }
    return total;
  }

  static double _distancia(Nodo a, Nodo b) =>
      sqrt(pow(a.x - b.x, 2) + pow(a.y - b.y, 2));

  static String _formatearMetros(double m) {
    if (m < 1) return '< 1 m';
    return '${m.toStringAsFixed(0)} m';
  }

  /// Distancia para la voz: "unos pasos", "unos 7 metros", "unos 15 metros".
  /// Desde 10 m se redondea de 5 en 5: con balizas el error es de 2 a 3 m y
  /// decir "14 metros" promete una precisión que no hay.
  static String _metrosHablados(double m) {
    if (m < 1.5) return 'unos pasos';
    final metros = m < 9.5 ? m.round() : (m / 5).round() * 5;
    return 'unos $metros metros';
  }

  /// Calcula el giro en el nodo `b` cuando se llega desde `a` y se va a `c`.
  ///
  /// Sistema de coordenadas: X→derecha, Y→abajo (convención SVG/Flutter).
  /// El producto cruz `AB × BC` da el sentido del giro:
  ///   - cross > 0 → giro a la derecha (en pantalla, sentido horario)
  ///   - cross < 0 → giro a la izquierda (sentido antihorario)
  ///   - cross ≈ 0 → línea recta
  ///
  /// El ángulo absoluto (`atan2(cross, dot)`) determina la severidad:
  ///   < 25°    sigue recto (no se anuncia)
  ///   25-60°   ligeramente a la izq/der
  ///   60-120°  gira a la izq/der
  ///   120-160° giro pronunciado a la izq/der
  ///   > 160°   media vuelta
  static _ClasificacionGiro _clasificarGiro(Nodo a, Nodo b, Nodo c) {
    final abx = b.x - a.x, aby = b.y - a.y;
    final bcx = c.x - b.x, bcy = c.y - b.y;
    final dot = abx * bcx + aby * bcy;
    final cross = abx * bcy - aby * bcx;
    final anguloGrados = atan2(cross, dot) * 180 / pi;
    final abs = anguloGrados.abs();
    final esDerecha = anguloGrados > 0;

    if (abs < _umbralRectoGrados) {
      return const _ClasificacionGiro(
        texto: 'Sigue recto',
        icono: Icons.straight_rounded,
        esRecto: true,
      );
    }
    if (abs > 160) {
      return _ClasificacionGiro(
        texto: 'Da media vuelta',
        lado: null,
        icono: esDerecha
            ? Icons.u_turn_right_rounded
            : Icons.u_turn_left_rounded,
      );
    }
    if (abs > 120) {
      return _ClasificacionGiro(
        texto: esDerecha
            ? 'Giro pronunciado a la derecha'
            : 'Giro pronunciado a la izquierda',
        hablado: esDerecha
            ? 'Haz un giro cerrado a la derecha'
            : 'Haz un giro cerrado a la izquierda',
        lado: esDerecha ? 'derecha' : 'izquierda',
        icono: esDerecha
            ? Icons.turn_sharp_right_rounded
            : Icons.turn_sharp_left_rounded,
      );
    }
    if (abs > 60) {
      return _ClasificacionGiro(
        texto: esDerecha ? 'Gira a la derecha' : 'Gira a la izquierda',
        lado: esDerecha ? 'derecha' : 'izquierda',
        icono: esDerecha ? Icons.turn_right_rounded : Icons.turn_left_rounded,
      );
    }
    return _ClasificacionGiro(
      texto: esDerecha
          ? 'Ligeramente a la derecha'
          : 'Ligeramente a la izquierda',
      hablado: esDerecha
          ? 'Gira un poco a la derecha'
          : 'Gira un poco a la izquierda',
      lado: esDerecha ? 'derecha' : 'izquierda',
      icono: esDerecha
          ? Icons.subdirectory_arrow_right_rounded
          : Icons.subdirectory_arrow_left_rounded,
    );
  }
}

class _ClasificacionGiro {
  final String texto;

  /// Cómo se dice en voz alta, si el texto de pantalla no suena natural
  /// seguido de "y camina…".
  final String? _hablado;
  String get hablado => _hablado ?? texto;

  final IconData icono;
  final bool esRecto;

  /// "izquierda" / "derecha", o null (recto, media vuelta).
  final String? lado;
  const _ClasificacionGiro({
    required this.texto,
    required this.icono,
    this.esRecto = false,
    this.lado,
    this._hablado,
  });
}

/// Segmentos `ruta[inicio] → … → ruta[fin]` sin giro entre ellos; [giro] es
/// el que se hace en `ruta[inicio]` (null en el primer tramo).
class _Tramo {
  final int inicio;
  int fin;
  final _ClasificacionGiro? giro;
  _Tramo(this.inicio, this.fin, this.giro);
}
