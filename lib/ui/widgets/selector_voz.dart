import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/voz_sistema.dart';
import '../../services/tts_service.dart';
import '../theme/app_theme.dart';

/// Nombre con el que se muestra la voz en la posición [indice] de la lista.
/// Android no da nombres propios, solo ids como `es-us-x-sfb-local`.
String nombreDeVoz(VozSistema voz, int indice) =>
    '${voz.nombre ?? 'Voz ${indice + 1}'} · ${voz.region}';

/// Hoja inferior para escuchar las voces instaladas y elegir una.
Future<void> mostrarSelectorVoz(BuildContext context, TtsService tts) =>
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SelectorVoz(tts: tts),
    ).whenComplete(tts.detener);

class SelectorVoz extends StatefulWidget {
  final TtsService tts;
  const SelectorVoz({super.key, required this.tts});

  @override
  State<SelectorVoz> createState() => _SelectorVozState();
}

class _SelectorVozState extends State<SelectorVoz> {
  late final Future<List<VozSistema>> _voces = widget.tts.listarVoces();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: FutureBuilder<List<VozSistema>>(
          future: _voces,
          builder: (context, snap) {
            if (!snap.hasData) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(
                  heightFactor: 1,
                  child: CircularProgressIndicator(),
                ),
              );
            }
            return ValueListenableBuilder<String?>(
              valueListenable: widget.tts.vozElegida,
              builder: (context, elegida, _) =>
                  _lista(colors, snap.data!, elegida),
            );
          },
        ),
      ),
    );
  }

  Widget _lista(AppColors colors, List<VozSistema> voces, String? elegida) {
    // Si la voz elegida se desinstaló, se está usando la automática.
    final vigente = voces.any((v) => v.id == elegida) ? elegida : null;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text(
            'Voz de las indicaciones',
            style: _estilo(18, FontWeight.w700, colors.fg),
          ),
        ),
        if (voces.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              'No hay voces en español instaladas en el teléfono. Instala una '
              'desde los ajustes del sistema, en la sección de texto a voz.',
              style: _estilo(14, FontWeight.w500, colors.fgMuted),
            ),
          )
        else ...[
          _fila(
            colors,
            titulo: 'Automática',
            sub: 'La mejor voz instalada: ${nombreDeVoz(voces.first, 0)}',
            marcada: vigente == null,
            voz: voces.first,
            alElegir: () => widget.tts.elegirVoz(null),
          ),
          for (final (i, v) in voces.indexed)
            _fila(
              colors,
              titulo: nombreDeVoz(v, i),
              sub: switch (v.calidad) {
                1 => 'Calidad normal',
                2 => 'Calidad alta',
                _ => 'Calidad muy alta',
              },
              marcada: v.id == vigente,
              voz: v,
              alElegir: () => widget.tts.elegirVoz(v.id),
            ),
        ],
      ],
    );
  }

  Widget _fila(
    AppColors colors, {
    required String titulo,
    required String sub,
    required bool marcada,
    required VozSistema voz,
    required VoidCallback alElegir,
  }) {
    return Semantics(
      selected: marcada,
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 20, right: 12),
        leading: Icon(
          marcada
              ? Icons.radio_button_checked_rounded
              : Icons.radio_button_unchecked_rounded,
          color: marcada ? colors.brand : colors.fgSoft,
        ),
        title: Text(titulo, style: _estilo(15, FontWeight.w600, colors.fg)),
        subtitle: Text(sub, style: _estilo(12, FontWeight.w500, colors.fgMuted)),
        trailing: IconButton(
          tooltip: 'Escuchar $titulo',
          icon: Icon(Icons.play_circle_outline_rounded, color: colors.brand),
          onPressed: () => widget.tts.probarVoz(voz),
        ),
        onTap: alElegir,
      ),
    );
  }

  TextStyle _estilo(double tam, FontWeight peso, Color color) =>
      GoogleFonts.plusJakartaSans(
        fontSize: tam,
        fontWeight: peso,
        color: color,
        height: 1.4,
      );
}
