import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:utp_guide/data/repositories/grafo_repository.dart';
import 'package:utp_guide/data/repositories/recinto_repository.dart';
import 'package:utp_guide/models/perfil_movilidad.dart';
import 'package:utp_guide/models/position.dart';
import 'package:utp_guide/services/ble_service.dart';
import 'package:utp_guide/services/positioning_service.dart';
import 'package:utp_guide/services/routing_service.dart';
import 'package:utp_guide/services/traza_service.dart';
import 'package:utp_guide/services/tts_service.dart';
import 'package:utp_guide/ui/screens/mapa_screen.dart';
import 'package:utp_guide/ui/theme/app_theme.dart';

import '../helpers/bundle_fijo.dart';

/// Entrega las posiciones que el test le diga, sin balizas.
class _PosicionFalsa implements PositioningService {
  final _posiciones = StreamController<Position?>.broadcast(sync: true);

  void mover(Position p) => _posiciones.add(p);
  void perder() => _posiciones.add(null);

  @override
  Stream<Position?> get posicionStream => _posiciones.stream;
  @override
  Stream<BleEstado> get estadoBleStream => const Stream.empty();
  @override
  int get beaconsActivos => 3;
  @override
  Future<void> iniciar() async {}
  @override
  Future<void> detener() async {}

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  const canal = MethodChannel('prueba/tts');
  late _PosicionFalsa posicion;
  late List<String> dicho;
  var reloj = DateTime(2026, 12, 19, 10);

  Future<void> abrir(WidgetTester tester, {required String destino}) async {
    dicho = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canal,
        (c) async {
      if (c.method == 'hablar') {
        dicho.add((c.arguments as Map)['texto'] as String);
      }
      return switch (c.method) {
        'configurar' => 'es-US',
        'voces' => const <Object>[],
        'hablar' => true,
        _ => null,
      };
    });
    posicion = _PosicionFalsa();
    final grafo =
        GrafoRepository(bundle: BundleFijo.json(grafo: grafoDePrueba()));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: MediaQuery(
        data: const MediaQueryData(
            size: Size(800, 600), disableAnimations: true),
        child: MapaScreen(
          destinoId: destino,
          perfil: PerfilMovilidad.accesible,
          routingService: RoutingService(grafo),
          positioningService: posicion,
          grafoRepository: grafo,
          recintoRepository: RecintoRepository(grafo),
          ttsService: TtsService(canal: canal),
          trazaService: TrazaService(posicion, ValueNotifier(false)),
          modoSimulacionNotifier: ValueNotifier(false),
          posicionVirtualNotifier: ValueNotifier(null),
          vozHabilitadaNotifier: ValueNotifier(true),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  /// Una posición por segundo.
  Future<void> caminar(WidgetTester tester, List<(double, double)> puntos) async {
    for (final (x, y) in puntos) {
      reloj = reloj.add(const Duration(seconds: 1));
      posicion.mover(Position(x: x, y: y, piso: 4, timestamp: reloj));
      await tester.pump();
      await tester.pump();
    }
  }

  const giro = 'Gira a la derecha y camina unos 5 metros.';

  // Ruta accesible: entrada(0,0) → p1(10,0) → p2(20,0), giro a la derecha
  // → d(20,5).
  testWidgets('al caminar la ruta se anuncia el giro y la llegada',
      (tester) async {
    await abrir(tester, destino: 'd');
    await caminar(tester, [for (var x = 1.0; x <= 17; x++) (x, 0.0)]);
    expect(dicho, ['Camina unos 20 metros.']);
    expect(find.textContaining('Camina 20 m'), findsOneWidget);

    // A 2 m de la esquina: antes de girar, no después.
    await caminar(tester, [(18.0, 0.0)]);
    expect(dicho.last, giro);
    expect(find.textContaining('Gira a la derecha'), findsOneWidget);
    expect(find.textContaining('7 m'), findsWidgets); // lo que falta

    await caminar(tester, [
      (19.0, 0.0),
      for (var y = 0.0; y <= 5; y++) (20.0, y),
    ]);
    expect(dicho, ['Camina unos 20 metros.', giro, 'Llegaste a tu destino.']);
  });

  testWidgets('la primera posición arma la ruta desde el usuario',
      (tester) async {
    await abrir(tester, destino: 'd');
    await caminar(tester, [(9.0, 0.0)]); // junto a p1
    expect(dicho, ['Camina unos 10 metros.']);
  });

  testWidgets('un salto suelto de la señal no cambia la ruta; un desvío sí',
      (tester) async {
    await abrir(tester, destino: 'salon_a'); // entrada → p1 → salon_a
    await caminar(tester, [(1.0, 0.0), (5.0, 9.0), (3.0, 0.0)]);
    expect(dicho, hasLength(1));

    // Se pasa de p1 y sigue hasta p2: la ruta nueva sale de p2.
    await caminar(tester, [for (var x = 10.0; x <= 20; x++) (x, 0.0)]);
    expect(dicho.last, 'Camina unos 10 metros.');
  });

  testWidgets('sin señal conserva el paso en que iba', (tester) async {
    await abrir(tester, destino: 'd');
    await caminar(tester, [for (var x = 1.0; x <= 18; x++) (x, 0.0)]);
    posicion.perder();
    await tester.pump();
    expect(find.textContaining('Gira a la derecha'), findsOneWidget);
  });
}
