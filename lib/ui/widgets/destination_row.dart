import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../models/nodo.dart';
import '../../models/tipo_nodo.dart';
import '../theme/app_theme.dart';
import '../theme/mapa_paleta.dart';

/// Fila de un destino en el buscador: ícono del tipo (el mismo color e
/// ícono que en el mapa), nombre, tipo + referencia de ubicación, y una
/// marca solo cuando el destino NO es accesible (marcar todos los demás era
/// ruido).
class DestinationRow extends StatelessWidget {
  final Nodo nodo;
  final bool showDivider;
  final VoidCallback onTap;
  final IconData? overrideIcon;

  /// Referencia de ubicación ("cerca de 1-112"), para distinguir lugares
  /// con el mismo nombre.
  final String? detalle;

  const DestinationRow({
    super.key,
    required this.nodo,
    required this.onTap,
    this.showDivider = true,
    this.overrideIcon,
    this.detalle,
  });

  static final _codigoAlFinal = RegExp(r'\s*\((\d-\d{2,3})\)$');

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final paleta = MapaPaleta.of(context);
    final tinta = paleta.tintaDe(nodo.tipo);
    // "Lab. de Química (1-101)" → título "Lab. de Química", código abajo: al
    // final del nombre se cortaba con los nombres largos.
    final m = _codigoAlFinal.firstMatch(nodo.nombre);
    final titulo = m == null ? nodo.nombre : nodo.nombre.substring(0, m.start);
    final subtitulo = [
      _labelTipo(nodo.tipo),
      if (m != null) m.group(1)!,
      ?detalle,
    ].join(' · ');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: tinta.withValues(alpha: context.isDark ? 0.16 : 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    overrideIcon ?? MapaPaleta.iconoDe(nodo.tipo),
                    color: tinta,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titulo,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: colors.fg,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        subtitulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: colors.fgMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!nodo.accesible) ...[
                  Tooltip(
                    message: 'No accesible en silla de ruedas',
                    child: Icon(
                      Icons.not_accessible_rounded,
                      color: colors.fgSoft,
                      size: 18,
                      semanticLabel: 'No accesible en silla de ruedas',
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.fgSoft,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
        if (showDivider)
          Divider(height: 1, indent: 68, endIndent: 0, color: colors.line),
      ],
    );
  }

  String _labelTipo(TipoNodo tipo) {
    switch (tipo) {
      case TipoNodo.salon:
        return 'Salón';
      case TipoNodo.bano:
        return 'Baño';
      case TipoNodo.oficina:
        return 'Oficina';
      case TipoNodo.ascensor:
        return 'Ascensor';
      case TipoNodo.escalera:
        return 'Escalera';
      case TipoNodo.bebedero:
        return 'Bebedero';
      case TipoNodo.comedor:
        return 'Comedor';
      case TipoNodo.interseccion:
        return 'Intersección';
      case TipoNodo.entrada:
        return 'Entrada';
      case TipoNodo.marcadorAr:
        return 'Marcador AR';
    }
  }
}
