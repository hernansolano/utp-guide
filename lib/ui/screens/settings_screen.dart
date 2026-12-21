import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../app_config.dart';
import '../../services/tts_service.dart';
import '../theme/app_theme.dart';
import '../widgets/bottom_nav.dart';
import '../widgets/selector_voz.dart';
import '../widgets/toques_ocultos.dart';

/// Pantalla de ajustes.
///
/// Recibe todos los `ValueNotifier<bool>` globales por constructor. Cada
/// toggle de la lista está atado a uno de estos notifiers, y el cambio
/// se propaga a toda la app vía rebuild reactivo. Para agregar un
/// setting nuevo: crear el notifier en `main.dart`, pasarlo aquí por
/// constructor, agregar un `_SettingsRow` con `value:` y `onToggle:`
/// apuntando al notifier y, si debe sobrevivir al cierre de la app,
/// registrarlo en `_preferencias`.
class SettingsScreen extends StatefulWidget {
  final ValueNotifier<bool> darkModeNotifier;
  final ValueNotifier<bool> accesibleSoloRutasNotifier;
  final ValueNotifier<bool> vozHabilitadaNotifier;
  final TtsService ttsService;
  final ValueNotifier<bool> textoGrandeNotifier;
  final ValueNotifier<bool> modoDesarrolladorNotifier;
  final ValueNotifier<bool> modoSimulacionNotifier;
  final ValueNotifier<bool> snapHabilitadoNotifier;
  final ValueNotifier<bool> suavizadoHabilitadoNotifier;
  final ValueNotifier<bool> trazaActivaNotifier;

  const SettingsScreen({
    super.key,
    required this.darkModeNotifier,
    required this.accesibleSoloRutasNotifier,
    required this.vozHabilitadaNotifier,
    required this.ttsService,
    required this.textoGrandeNotifier,
    required this.modoDesarrolladorNotifier,
    required this.modoSimulacionNotifier,
    required this.snapHabilitadoNotifier,
    required this.suavizadoHabilitadoNotifier,
    required this.trazaActivaNotifier,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _toquesVersion = ToquesOcultos();

  void _onVersionTap() {
    if (!_toquesVersion.registrar()) return;
    widget.modoDesarrolladorNotifier.value = true;
    _avisar('Opciones de desarrollador activadas.');
  }

  void _avisar(String mensaje) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(mensaje), duration: const Duration(seconds: 2)),
  );

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    // Listenable.merge nos permite reconstruir la lista entera cuando
    // cualquier notifier cambia, sin anidar ValueListenableBuilders.
    return Scaffold(
      backgroundColor: colors.bgSoft,
      body: Column(
        children: [
          _buildHeader(context, colors),
          Expanded(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                widget.darkModeNotifier,
                widget.accesibleSoloRutasNotifier,
                widget.vozHabilitadaNotifier,
                widget.ttsService.vozElegida,
                widget.textoGrandeNotifier,
                widget.modoDesarrolladorNotifier,
                widget.modoSimulacionNotifier,
                widget.snapHabilitadoNotifier,
                widget.suavizadoHabilitadoNotifier,
                widget.trazaActivaNotifier,
              ]),
              builder: (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                children: [
                  _SettingsGroup(
                    label: 'Apariencia',
                    children: [
                      _SettingsRow(
                        icon: widget.darkModeNotifier.value
                            ? Icons.dark_mode_rounded
                            : Icons.light_mode_rounded,
                        title: 'Modo oscuro',
                        sub:
                            'Mejor para usar de noche o en interiores con poca luz.',
                        toggle: true,
                        value: widget.darkModeNotifier.value,
                        onToggle: () =>
                            widget.darkModeNotifier.value = !widget.darkModeNotifier.value,
                        isLast: true,
                      ),
                      _SettingsRow(
                        icon: Icons.format_size_rounded,
                        title: 'Texto grande',
                        sub: 'Aumenta el tamaño en un 15 %.',
                        toggle: true,
                        value: widget.textoGrandeNotifier.value,
                        onToggle: () => widget.textoGrandeNotifier.value =
                            !widget.textoGrandeNotifier.value,
                      ),
                    ],
                  ),
                  _SettingsGroup(
                    label: 'Accesibilidad',
                    children: [
                      _SettingsRow(
                        icon: Icons.accessible_rounded,
                        title: 'Solo rutas accesibles',
                        sub: 'Sin escaleras, con rampas y ascensor.',
                        toggle: true,
                        value: widget.accesibleSoloRutasNotifier.value,
                        onToggle: () => widget.accesibleSoloRutasNotifier.value =
                            !widget.accesibleSoloRutasNotifier.value,
                      ),
                      _SettingsRow(
                        icon: Icons.volume_up_rounded,
                        title: 'Indicaciones por voz',
                        sub: 'Lee el siguiente paso en voz alta.',
                        toggle: true,
                        value: widget.vozHabilitadaNotifier.value,
                        onToggle: () => widget.vozHabilitadaNotifier.value =
                            !widget.vozHabilitadaNotifier.value,
                      ),
                      _SettingsRow(
                        icon: Icons.record_voice_over_rounded,
                        title: 'Voz de las indicaciones',
                        sub: widget.ttsService.vozElegida.value == null
                            ? 'Automática: la mejor voz instalada.'
                            : 'Elegida por ti. Toca para cambiarla.',
                        onTap: () => mostrarSelectorVoz(context, widget.ttsService),
                        isLast: true,
                      ),
                    ],
                  ),
                  // En release la sección está oculta hasta tocar 7 veces
                  // "Versión": los usuarios no la ven, y se puede calibrar
                  // con el .ipa, que es release (ADR-0011).
                  if (kDebugMode || widget.modoDesarrolladorNotifier.value)
                    _SettingsGroup(
                      label: 'Desarrollador',
                      children: [
                        // Simulador desactivado (ver app_config.dart). El toggle
                        // se oculta; el código se conserva para reactivarlo.
                        if (kSimuladorHabilitado)
                          _SettingsRow(
                            icon: Icons.science_outlined,
                            title: 'Modo simulación',
                            sub:
                                'Genera lecturas BLE sintéticas desde el dedo sobre el mapa, '
                                'sin necesidad de balizas reales.',
                            toggle: true,
                            value: widget.modoSimulacionNotifier.value,
                            onToggle: () => widget.modoSimulacionNotifier.value =
                                !widget.modoSimulacionNotifier.value,
                          ),
                        _SettingsRow(
                          icon: Icons.alt_route_rounded,
                          title: 'Snap-to-graph',
                          sub:
                              'Si está OFF, el punto azul no se acerca a '
                              'los pasillos del grafo. Su valor inicial lo '
                              'decide el entorno activo.',
                          toggle: true,
                          value: widget.snapHabilitadoNotifier.value,
                          onToggle: () => widget.snapHabilitadoNotifier.value =
                              !widget.snapHabilitadoNotifier.value,
                        ),
                        _SettingsRow(
                          icon: Icons.blur_on_rounded,
                          title: 'Suavizado del punto',
                          sub:
                              'Si está OFF, el punto azul salta tal cual lo '
                              'calcula el centroide, sin deslizarse.',
                          toggle: true,
                          value: widget.suavizadoHabilitadoNotifier.value,
                          onToggle: () => widget.suavizadoHabilitadoNotifier.value =
                              !widget.suavizadoHabilitadoNotifier.value,
                        ),
                        _SettingsRow(
                          icon: Icons.gesture_rounded,
                          title: 'Capturar traza',
                          sub:
                              'Dibuja una polilínea ámbar con todas las '
                              'posiciones que el sistema marca mientras '
                              'esté activo.',
                          toggle: true,
                          value: widget.trazaActivaNotifier.value,
                          onToggle: () => widget.trazaActivaNotifier.value =
                              !widget.trazaActivaNotifier.value,
                        ),
                        _SettingsRow(
                          icon: Icons.tune_rounded,
                          title: 'Calibración BLE (campo)',
                          sub:
                              'Ver lecturas en vivo, ajustar n y txPower, '
                              'exportar muestras como CSV.',
                          onTap: () => context.push('/calibracion'),
                        ),
                        _SettingsRow(
                          icon: Icons.biotech_outlined,
                          title: 'Modo Investigador',
                          sub:
                              'Experimentos EXP1 y EXP2, con exportación a '
                              'CSV.',
                          onTap: () => context.push('/research'),
                          isLast: kDebugMode,
                        ),
                        if (!kDebugMode)
                          _SettingsRow(
                            icon: Icons.visibility_off_outlined,
                            title: 'Ocultar estas opciones',
                            sub: 'Vuelven con 7 toques en «Versión».',
                            onTap: () => widget.modoDesarrolladorNotifier.value = false,
                            isLast: true,
                          ),
                      ],
                    ),
                  _SettingsGroup(
                    label: 'Acerca de',
                    children: [
                      _SettingsRow(
                        icon: Icons.info_outline_rounded,
                        title: 'Versión',
                        trailing: '1.1.0',
                        onTap: _onVersionTap,
                      ),
                      _SettingsRow(
                        icon: Icons.school_outlined,
                        title: 'Una iniciativa de FISC · UTP',
                        sub: 'Universidad Tecnológica de Panamá',
                        isLast: true,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          BottomNavWidget(
            activeTab: 'settings',
            onTabChanged: (tab) {
              if (tab == 'home') context.go('/');
              if (tab == 'map') context.push('/explorar');
              if (tab == 'search') context.push('/search');
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, AppColors colors) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        MediaQuery.of(context).padding.top + 14,
        20,
        14,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => context.canPop() ? context.pop() : context.go('/'),
            icon: Icon(Icons.arrow_back_rounded, color: colors.fg),
            style: IconButton.styleFrom(
              backgroundColor: colors.bgSoft,
              shape: const CircleBorder(),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            'Ajustes',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.01 * 22,
              color: colors.fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  final String label;
  final List<Widget> children;

  const _SettingsGroup({required this.label, required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 8),
            child: Text(
              label.toUpperCase(),
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.06 * 11,
                color: colors.fgSoft,
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(children: children),
          ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? sub;
  final String? trailing;
  final bool toggle;
  final bool value;
  final VoidCallback? onToggle;
  final VoidCallback? onTap;
  final bool isLast;

  const _SettingsRow({
    required this.icon,
    required this.title,
    this.sub,
    this.trailing,
    this.toggle = false,
    this.value = false,
    this.onToggle,
    this.onTap,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fila = Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colors.brandSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: colors.brand, size: 18),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.fg,
                      ),
                    ),
                    if (sub != null)
                      Text(
                        sub!,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: colors.fgMuted,
                          height: 1.4,
                        ),
                      ),
                  ],
                ),
              ),
              if (toggle)
                GestureDetector(
                  onTap: onToggle,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 46,
                    height: 28,
                    decoration: BoxDecoration(
                      color: value ? colors.brand : colors.lineStrong,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 200),
                      alignment: value
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.18),
                                blurRadius: 3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (!toggle && trailing != null)
                Text(
                  trailing!,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: colors.fgMuted,
                  ),
                ),
              if (!toggle && trailing == null && onTap != null)
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.fgSoft,
                  size: 20,
                ),
            ],
          ),
        ),
        if (!isLast) Divider(height: 1, color: colors.line),
      ],
    );

    // Si la fila es navegable (tiene onTap pero no es un toggle), la
    // envolvemos en InkWell para el feedback de tap.
    if (onTap != null && !toggle) {
      return InkWell(onTap: onTap, child: fila);
    }
    return fila;
  }
}
