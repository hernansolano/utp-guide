import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/repositories/grafo_repository.dart';
import '../../data/repositories/recinto_repository.dart';
import '../../models/recinto.dart';
import '../../models/tipo_nodo.dart';
import '../theme/app_theme.dart';
import '../widgets/bottom_nav.dart';
import '../widgets/map_view.dart';
import '../widgets/quick_tile.dart';

/// Pantalla de inicio. Lee metadata del grafo (edificio, piso, SVG)
/// para que el subtítulo del greeting y el preview del mapa reflejen
/// la planta modelada, sin valores hardcoded en código.
class HomeScreen extends StatefulWidget {
  final GrafoRepository grafoRepository;
  final RecintoRepository recintoRepository;

  const HomeScreen({
    super.key,
    required this.grafoRepository,
    required this.recintoRepository,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String? _edificio;
  int? _piso;
  String? _svgPath;
  Size? _mapaSize;
  PlanoRecintos _plano = PlanoRecintos.vacio;

  // Easter egg: 7 taps sobre el logo abren el Modo Investigador (JIC).
  // Patrón conocido en Android: no se descubre por accidente, trivial
  // para el equipo. La ventana de 2 s entre taps evita falsos positivos.
  int _logoTaps = 0;
  DateTime _ultimoTapLogo = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _cargarMetadataGrafo();
  }

  Future<void> _cargarMetadataGrafo() async {
    try {
      final edificio = await widget.grafoRepository.obtenerEdificio();
      final piso = await widget.grafoRepository.obtenerPiso();
      final svg = await widget.grafoRepository.obtenerMapaSvgPath();
      final dims = await widget.grafoRepository.obtenerDimensionesMapa();
      final plano = await widget.recintoRepository.obtenerPlano();
      if (mounted) {
        setState(() {
          _edificio = edificio;
          _piso = piso;
          _svgPath = svg;
          _mapaSize = Size(dims.anchoMetros, dims.altoMetros);
          _plano = plano;
        });
      }
    } catch (e) {
      debugPrint('[HomeScreen] no se pudo cargar el grafo: $e');
      // Si falla la carga del grafo, el header sigue mostrando placeholders
      // — no es bloqueante para que el usuario pueda al menos llegar a
      // SearchScreen y ver el error real ahí.
    }
  }

  void _onLogoTap() {
    final ahora = DateTime.now();
    if (ahora.difference(_ultimoTapLogo).inSeconds > 2) _logoTaps = 0;
    _ultimoTapLogo = ahora;
    _logoTaps++;
    if (_logoTaps >= 7) {
      _logoTaps = 0;
      context.push('/research');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.bg,
      body: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: _buildHeader(context, colors)),
                SliverToBoxAdapter(child: _buildGreeting(context, colors)),
                SliverToBoxAdapter(child: _buildSearchBar(context, colors)),
                SliverToBoxAdapter(child: _buildMapPreview(context, colors)),
                SliverToBoxAdapter(child: _buildQuickTiles(context, colors)),
                const SliverToBoxAdapter(child: SizedBox(height: 8)),
              ],
            ),
          ),
          BottomNavWidget(activeTab: 'home', onTabChanged: _onTabChanged),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, AppColors colors) {
    final overlineEdificio = _edificio != null
        ? '$_edificio · UTP'
        : 'FISC · UTP';
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        MediaQuery.of(context).padding.top + 16,
        20,
        12,
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: _onLogoTap,
            child: Container(
              width: 44,
              height: 44,
              // El logo oficial tiene texto negro: va siempre sobre blanco,
              // también en modo oscuro (si no, desaparece).
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.line),
              ),
              padding: const EdgeInsets.all(6),
              child: Image.asset(
                'assets/images/logo-utp-color.png',
                fit: BoxFit.contain,
                errorBuilder: (ctx, e, s) =>
                    Icon(Icons.school_rounded, color: colors.brand, size: 24),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  overlineEdificio,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.08 * 11,
                    color: colors.fgSoft,
                  ),
                ),
                Text(
                  'UTP-Guide',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.01 * 18,
                    color: colors.fg,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => context.push('/settings'),
            icon: Icon(Icons.settings_outlined, color: colors.fgSoft),
            style: IconButton.styleFrom(
              backgroundColor: colors.bgSoft,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGreeting(BuildContext context, AppColors colors) {
    final ubicacion = _ubicacionTexto();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '¿A dónde\nquieres ir hoy?',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.01 * 26,
              color: colors.fg,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              text: 'Estás en ',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: colors.fgMuted,
              ),
              children: [
                TextSpan(
                  text: ubicacion,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    color: colors.fg,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Formato del subtítulo: "Edificio X · Piso N". Mientras el grafo
  /// no termine de cargar, muestra un placeholder neutral.
  String _ubicacionTexto() {
    if (_edificio == null || _piso == null) return 'Cargando ubicación…';
    return 'Edificio $_edificio · Piso $_piso';
  }

  Widget _buildSearchBar(BuildContext context, AppColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: GestureDetector(
        onTap: () => context.push('/search'),
        child: Container(
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, color: colors.fgSoft, size: 20),
              const SizedBox(width: 12),
              Text(
                '¿A dónde quieres ir?',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: colors.fgSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMapPreview(BuildContext context, AppColors colors) {
    final floorBadge = _edificio != null && _piso != null
        ? '$_edificio · Piso $_piso'
        : 'FISC · PILOTO';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: GestureDetector(
        onTap: () => context.push('/explorar'),
        child: Container(
          height: 180,
          decoration: BoxDecoration(
            color: colors.bgMuted,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colors.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Vista previa con el mismo render del mapa (recintos, muros y
              // paleta del tema), sin gestos ni animaciones.
              if (_mapaSize != null)
                IgnorePointer(
                  child: MapView(
                    mapaSize: _mapaSize!,
                    svgAsset: _svgPath,
                    plano: _plano,
                    estatico: true,
                    cubrirAlInicio: true,
                  ),
                )
              else
                const Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              // Floor label pill
              Positioned(
                left: 12,
                top: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceElevated.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    floorBadge,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.06 * 11,
                      color: colors.brand,
                    ),
                  ),
                ),
              ),
              // Open map button
              Positioned(
                right: 12,
                bottom: 12,
                child: GestureDetector(
                  onTap: () => context.push('/explorar'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: colors.line),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.1),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.map_outlined, color: colors.brand, size: 16),
                        const SizedBox(width: 6),
                        Text(
                          'Abrir mapa',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.brand,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Navega a /search con un filtro de tipo pre-aplicado.
  void _abrirBusquedaConFiltro(TipoNodo? tipo) {
    context.push('/search', extra: {'tipoFiltro': tipo});
  }

  Widget _buildQuickTiles(BuildContext context, AppColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      // Alto fijo según el contenido (y el tamaño de texto), no proporción:
      // con `childAspectRatio` las tarjetas quedaban con media altura vacía.
      child: GridView(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: 90 + MediaQuery.textScalerOf(context).scale(38),
        ),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          QuickTile(
            icon: Icons.school_outlined,
            label: 'Salones',
            sub: 'Aulas y laboratorios',
            onTap: () => _abrirBusquedaConFiltro(TipoNodo.salon),
          ),
          QuickTile(
            icon: Icons.business_outlined,
            label: 'Oficinas',
            sub: 'Decanato, admisión',
            onTap: () => _abrirBusquedaConFiltro(TipoNodo.oficina),
          ),
          QuickTile(
            icon: Icons.wc_outlined,
            label: 'Servicios',
            sub: 'Cada piso',
            onTap: () => _abrirBusquedaConFiltro(TipoNodo.bano),
          ),
          QuickTile(
            icon: Icons.door_front_door_outlined,
            label: 'Salidas',
            sub: 'Entradas y emergencia',
            tone: TileTone.danger,
            onTap: () => _abrirBusquedaConFiltro(TipoNodo.entrada),
          ),
        ],
      ),
    );
  }

  void _onTabChanged(String tab) {
    // El tab 'map' va a la pantalla de exploración libre — el usuario
    // puede ver el piso y tocar un POI para elegir destino sin pasar
    // por la lista de búsqueda.
    switch (tab) {
      case 'map':
        context.push('/explorar');
      case 'search':
        context.push('/search');
      case 'settings':
        context.push('/settings');
    }
  }
}
