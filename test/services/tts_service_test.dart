import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utp_guide/models/voz_sistema.dart';
import 'package:utp_guide/services/tts_service.dart';

Map<String, Object?> _voz(
  String id,
  String idioma, {
  int calidad = 2,
  bool sinConexion = true,
  bool predeterminada = false,
}) =>
    {
      'id': id,
      'idioma': idioma,
      'calidad': calidad,
      'sinConexion': sinConexion,
      'predeterminada': predeterminada,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const canal = MethodChannel('prueba/tts');
  final mensajero =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> llamadas;
  late List<Map<String, Object?>> voces;
  String? idioma;

  setUp(() {
    llamadas = [];
    voces = [];
    idioma = 'es-US';
    mensajero.setMockMethodCallHandler(canal, (c) async {
      llamadas.add(c);
      return switch (c.method) {
        'configurar' => idioma,
        'voces' => voces,
        'hablar' => true,
        _ => null,
      };
    });
  });
  tearDown(() => mensajero.setMockMethodCallHandler(canal, null));

  Iterable<Object?> habladas() => llamadas
      .where((c) => c.method == 'hablar')
      .map((c) => (c.arguments as Map)['voz']);

  group('VozSistema.ordenar', () {
    List<String> orden(List<Map<String, Object?>> v) =>
        [for (final x in VozSistema.ordenar(v.map(VozSistema.fromMap))) x.id];

    test('descarta las que necesitan internet', () {
      expect(
        orden([
          _voz('red', 'es-US', calidad: 3, sinConexion: false),
          _voz('local', 'es-US', calidad: 1),
        ]),
        ['local'],
      );
    });

    test('primero la calidad, luego latinoamericana y la del sistema', () {
      expect(
        orden([
          _voz('espana', 'es-ES'),
          _voz('mx', 'es-MX'),
          _voz('us', 'es-US', predeterminada: true),
          _voz('espana-premium', 'es-ES', calidad: 3),
        ]),
        ['espana-premium', 'us', 'mx', 'espana'],
      );
    });
  });

  test('por defecto habla con la mejor voz sin conexión', () async {
    voces = [_voz('normal', 'es-MX', calidad: 1), _voz('buena', 'es-US')];
    final tts = TtsService(canal: canal);
    await tts.hablar('Camina');
    expect(habladas(), ['buena']);
  });

  test('la voz elegida se usa, y probar otra no cambia la elección', () async {
    voces = [_voz('a', 'es-US'), _voz('b', 'es-US')];
    final tts = TtsService(canal: canal);
    final lista = await tts.listarVoces();
    tts.elegirVoz('b');
    await tts.hablar('Camina');
    await tts.probarVoz(lista.first);
    await tts.hablar('Camina');
    expect(habladas(), ['b', 'a', 'b']);
  });

  test('si la voz elegida se desinstala, vuelve a la automática', () async {
    voces = [_voz('a', 'es-US'), _voz('b', 'es-US')];
    final tts = TtsService(canal: canal);
    await tts.listarVoces();
    tts.elegirVoz('b');
    voces = [_voz('a', 'es-US')];
    await tts.listarVoces();
    await tts.hablar('Camina');
    expect(habladas(), ['a']);
  });

  test('si el motor no informa voces, habla igual y decide él', () async {
    final tts = TtsService(canal: canal);
    await tts.hablar('Camina');
    expect(habladas(), [null]);
  });

  test('sin voz en español no intenta hablar', () async {
    idioma = null;
    final tts = TtsService(canal: canal);
    await tts.hablar('Camina');
    expect(habladas(), isEmpty);
    expect(tts.disponible, isFalse);
  });
}
