import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:utp_guide/services/tts_service.dart';
import 'package:utp_guide/ui/theme/app_theme.dart';
import 'package:utp_guide/ui/widgets/selector_voz.dart';

void main() {
  testWidgets('elige una voz, la prueba y vuelve a la automática',
      (tester) async {
    const canal = MethodChannel('prueba/tts');
    final habladas = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(canal,
        (c) async {
      if (c.method == 'hablar') habladas.add((c.arguments as Map)['voz']);
      return switch (c.method) {
        'configurar' => 'es-US',
        'voces' => [
            {'id': 'a', 'idioma': 'es-US', 'calidad': 2},
            {'id': 'b', 'idioma': 'es-MX', 'calidad': 1},
          ],
        'hablar' => true,
        _ => null,
      };
    });
    final tts = TtsService(canal: canal);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: SelectorVoz(tts: tts)),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Voz 1 · Estados Unidos'), findsOneWidget);
    await tester.tap(find.text('Voz 2 · México'));
    await tester.pump();
    expect(tts.vozElegida.value, 'b');

    await tester.tap(find.byTooltip('Escuchar Voz 1 · Estados Unidos'));
    await tester.pump();
    expect(habladas, ['a']);
    expect(tts.vozElegida.value, 'b');

    await tester.tap(find.text('Automática'));
    expect(tts.vozElegida.value, isNull);
  });
}
