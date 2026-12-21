# ADR-0013 — Plano vectorial + recintos interactivos

- **Estado:** aceptado
- **Fecha:** 2026-10-27
- **Autor:** equipo UTP-Guide
- **Complementa:** [ADR-0006](0006-formato-mapa-svg-metrico.md), [ADR-0010](0010-map-view-widget.md), [ADR-0012](0012-pipeline-importacion-mapas.md)

## Contexto

El mapa era una imagen estática: no se podía tocar un salón, no se adaptaba al modo oscuro y los nombres se dejaban de leer al alejar.

## Decisión

1. **El SVG solo trae trazos**: fondo transparente y color `currentColor`. `MapView` lo tiñe con `SvgTheme`, según el tema.
2. **Los rellenos y las etiquetas los dibuja la app** desde `assets/data/recintos/<piso>.json`, que el grafo referencia con el campo opcional `recintos_json`. Las capas, de abajo hacia arriba: `RecintosFondoPainter` (pasillos y recintos por tipo), el SVG (muros), `RecintosEtiquetasPainter` (etiquetas y contorno del resaltado) y `MapaPainter` (ruta y punto azul).
3. **Las etiquetas tienen tamaño constante en pantalla** (se contra-escalan con el zoom) y solo se dibujan si caben en su recinto. Los textos se maquetan una sola vez (`EtiquetasRecintosCache`).
4. **Tocar el mapa** primero busca un POI cercano y, si no hay, el recinto que contiene el punto (`PlanoRecintos.recintoEn`, ray casting). "Ir aquí" solo aparece si el recinto tiene `nodo_id`, es decir, si el grafo lo enlaza.
5. El zoom máximo de `MapView` sube solo para planos grandes, hasta garantizar al menos 30 px por metro.
6. **El piso que trae este repositorio es ficticio.** Lo genera `tools/piso_demo.py` (SVG, recintos, grafo y balizas de ejemplo). Los planos del edificio del piloto no se publican.

## Verificación

`test/models/recinto_test.dart` cubre el punto en polígono y la sanidad del JSON: ids únicos, todo dentro del mapa, cada etiqueta dentro de su recinto y sin superposiciones.

## Consecuencias

- **Positivas:** el mapa se lee en claro y oscuro, y los salones se pueden tocar.
- **Negativas:** cada piso necesita, además del SVG, un JSON con los polígonos de sus recintos.
