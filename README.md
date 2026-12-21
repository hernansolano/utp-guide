# UTP-Guide

**Navegación interior inclusiva para la Facultad de Ingeniería de Sistemas Computacionales (FISC)
de la Universidad Tecnológica de Panamá.**

[![CI](https://github.com/hernansolano/utp-guide/actions/workflows/ci.yml/badge.svg)](https://github.com/hernansolano/utp-guide/actions/workflows/ci.yml)
![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter)
![Dart](https://img.shields.io/badge/Dart-3.14-0175C2?logo=dart)
![Plataformas](https://img.shields.io/badge/Plataformas-Android%20%7C%20iOS-lightgrey)
![Estado](https://img.shields.io/badge/Estado-Piloto-yellow)

UTP-Guide guía a una persona desde donde esté hasta un salón, baño, oficina o salida del edificio,
con un mapa del piso dibujado a escala real y rutas que pueden evitar escaleras. La posición del
usuario se estima con balizas Bluetooth (iBeacon) instaladas en el pasillo. El piloto es un
piso de la FISC.

> **El plano de este repositorio es ficticio.** El mapa, los salones y las balizas de `assets/` son un
> piso de demostración generado por código (`tools/piso_demo.py`). Los planos reales no se publican.

<p align="center">
  <img src="docs/img/inicio.png" width="230" alt="Pantalla de inicio">
  &nbsp;
  <img src="docs/img/buscar.png" width="230" alt="Búsqueda de salones, oficinas y servicios">
  &nbsp;
  <img src="docs/img/mapa-recinto.png" width="230" alt="Mapa del piso con un salón seleccionado">
  <br><br>
  <img src="docs/img/mapa-ruta.png" width="230" alt="Ruta hasta un salón">
  &nbsp;
  <img src="docs/img/pasos-ruta.png" width="230" alt="Indicaciones paso a paso de la ruta">
  &nbsp;
  <img src="docs/img/mapa-oscuro.png" width="230" alt="Navegación en modo oscuro">
</p>

---

## Qué hace

- **Mapa del piso a escala** (100 px = 1 m) en SVG. Cada recinto es un polígono: se puede tocar, se resalta y muestra su tipo y su área.
- **Rutas con A\*** sobre un grafo de pasillos, con **perfil accesible** que descarta las aristas
  con escaleras antes de buscar el camino.
- **Posicionamiento BLE en tiempo real:** el punto azul se mueve con las lecturas de las balizas.
  Android usa `flutter_blue_plus`; en iOS los iBeacons se leen con Core Location, porque Apple no
  los entrega por Core Bluetooth.
- **Calibración en campo:** sliders en vivo para el modelo de propagación, estadísticas por baliza
  y medición del error contra la posición real.
- **Indicaciones paso a paso**, en pantalla y por voz, que avisan cada giro antes de llegar.
- **Modo oscuro**, texto grande y selector de voz. Los ajustes se guardan en el teléfono.
- **Modo investigador** (oculto) para los experimentos de la Jornada de Iniciación Científica:
  caracterización del exponente de pérdida y comparación de filtros, con exportación a CSV.

## Cómo funciona el posicionamiento

```
RSSI de cada baliza ──► media móvil ──► distancia ──► centroide ponderado ──► snap al grafo ──► suavizado ──► punto azul
                        (8 lecturas,    d = 10^((Tx − RSSI) / 10n)   (w = 1/d²)   (pull parcial,   (por tiempo,
                         en dBm)                                                   opcional)        τ = 0,7 s)
```

- Se descartan las lecturas imposibles (RSSI ≥ −20 dBm, que iOS reporta cuando la medición falla),
  las balizas de otro piso (`major`) y las que no están registradas.
- En un pasillo del edificio se midió **n ≈ 1,6 y TxPower ≈ −59 dBm**: el pasillo se comporta como
  guía de onda, muy lejos del n = 3–4 típico de interiores con concreto. Ver
  [ADR-0002](docs/adr/0002-parametros-path-loss.md).
- Todos los parámetros viven en `assets/data/beacon_config.json` y se ajustan sin recompilar.

Detalle completo en [docs/positioning-ble.md](docs/positioning-ble.md).

## Decisiones de diseño

Las decisiones importantes están documentadas como ADRs en [`docs/adr/`](docs/adr/README.md). Algunas:

| ADR | Decisión |
|-----|----------|
| [0001](docs/adr/0001-centroide-ponderado.md) | Centroide ponderado en vez de trilateración por mínimos cuadrados |
| [0003](docs/adr/0003-snap-to-graph-aristas.md) | Snap-to-graph sobre aristas, no sobre nodos |
| [0006](docs/adr/0006-formato-mapa-svg-metrico.md) | Mapas SVG a escala fija 100 px = 1 m |
| [0009](docs/adr/0009-pinning-dependencias.md) | Pin exacto y auditoría de paquetes con código nativo |
| [0013](docs/adr/0013-recintos-interactivos.md) | Plano vectorial que sigue el tema + recintos interactivos |

## Ejecutar

```bash
git clone https://github.com/hernansolano/utp-guide.git
cd utp-guide
flutter pub get
flutter run            # en un teléfono Android o iPhone conectado
```

- El posicionamiento necesita un teléfono real y balizas configuradas según
  [docs/setup-beacons.md](docs/setup-beacons.md).
- `flutter run -d chrome` sirve para ver el mapa sin Bluetooth (las capturas de arriba salen de ahí).
- Para instalar en un iPhone sin Mac, ver [docs/instalar-en-iphone.md](docs/instalar-en-iphone.md).

### Tests

```bash
flutter analyze
flutter test
```

Hay tests del ruteo A\* (incluida la ruta accesible), de la validación del grafo, del
posicionamiento (filtros y centroide), del escaneo BLE en Android e iOS, del seguimiento de la
ruta, de la voz y del plano de recintos. El CI los corre en cada push
(`.github/workflows/ci.yml`).

## Estructura

```
lib/
├── data/repositories/   # Carga y validación del grafo, las balizas y los recintos
├── models/              # Nodo, Arista, Position, Recinto, BeaconReading…
├── services/            # A*, BLE (Android / iOS), posicionamiento, voz
├── research/            # Modo investigador (experimentos)
└── ui/                  # Pantallas, MapView con cámara, painters del mapa
assets/
├── data/                # Entorno activo + entornos/ (demo)
└── maps/                # Planos SVG (100 px = 1 m)
tools/                   # Editor de grafo (CLI), generador del piso demo, editor HTML
docs/                    # Arquitectura, ADRs, formato de mapas, guías
```

## Estado y próximos pasos

| Fase | Estado |
|------|--------|
| 1 · Mapa 2D, A\*, perfiles de movilidad | ✅ Completa |
| 2 · Posicionamiento BLE | ✅ Implementada y calibrada en un pasillo |
| Mapa con recintos interactivos | ✅ Implementado; falta instalar las balizas en el piso completo |
| Accesibilidad avanzada (háptico, más voz) | 🔜 Planificada |
| Guía en realidad aumentada | ⛔ Fuera de alcance por ahora: idea a futuro, no hay una implementación funcional |

Lo pendiente está en [docs/roadmap.md](docs/roadmap.md).

## Tecnologías

Flutter / Dart · `flutter_blue_plus` · `dchs_flutter_beacon` (Core Location) · `flutter_svg` ·
`go_router` · `permission_handler` · texto a voz nativo (Android/iOS) · Python (generador del piso demo)

## Equipo

Desarrollado por:

- **Hernán Solano**: desarrollador; arquitectura, posicionamiento BLE y experimentos.
- **Paola Ran**: desarrolladora; concepto, investigación y pruebas.
- **Tiphany Díaz**: desarrolladora; concepto, investigación y pruebas.

Estudiantes de la Facultad de Ingeniería de Sistemas Computacionales, Universidad Tecnológica de
Panamá, en el marco del programa **SUCCESS** financiado por **Erasmus+** de la Unión Europea.

## Licencia

© 2026 Hernán Solano, Paola Ran y Tiphany Díaz (equipo UTP-Guide). Todos los derechos
reservados: el código se publica solo para consulta.
Ver [LICENSE](LICENSE).
