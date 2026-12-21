# Roadmap

Trabajo pendiente, ordenado por prioridad.

## Mapa y balizas

- [ ] Instalar las balizas en el piso completo y registrar sus coordenadas medidas.
- [ ] Evitar que la etiqueta del recinto seleccionado se encime con las vecinas.

## Posicionamiento

- [ ] Calibrar el resto del piso: `n ≈ 1,6` se midió solo en un pasillo.
- [ ] Android: probar el escaneo continuo (2026-12-18) en un teléfono Android 12+ con balizas reales.
- [ ] Cambio automático de mapa según el `major` detectado.
- [ ] iPhone: la media móvil de 8 lecturas son unos 8 s y atrasa el punto (ver `docs/positioning-ble.md`).
- [ ] Leer la batería de las balizas (trama Info de Minew).

## Calidad

- [ ] Sacar la fórmula de path-loss a un modelo puro (hoy está repetida en tres lugares).
- [x] Tests de los algoritmos del modo investigador (2026-12-19).
- [ ] Partir `calibracion_screen.dart` y `mapa_screen.dart` en widgets más chicos.
- [ ] `permission_handler` 13: necesita compilar contra Android 37 (compileSdk 37).
- [x] Built-in Kotlin: `flutter_tts` se reemplazó por un canal nativo propio (2026-12-15).
- [ ] Probar la voz en iPhone (canal nativo con `AVSpeechSynthesizer`; requiere `pod install`), incluida
      la lista de voces de Ajustes (2026-12-19).
- [ ] iPhone: probar los permisos de ubicación (2026-12-19): negarlos, activarlos desde Ajustes y volver.
- [x] Giros perdidos al re-enrutar (2026-12-19): la ruta queda fija mientras el usuario la sigue
      (`SeguimientoRuta`) y cada giro se anuncia 2 m antes.
- [ ] Después de un desvío, la ruta nueva no sabe hacia dónde mira el usuario: dice «Camina…» aunque haya
      que dar media vuelta.

## Producto

- [x] Guardar los ajustes (ruta accesible, modo oscuro, texto grande, voz) entre sesiones (2026-12-20).
- [ ] Selector de entorno dentro de la app.
- [ ] Retroalimentación háptica y más indicaciones por voz.

## Fuera de alcance (ideas a futuro)

- **Guía en realidad aumentada.** Se planteó como la fase 3, pero se dejó fuera por la complejidad
  de alinear la cámara con el plano y el grafo. Nunca hubo una implementación funcional, y el
  placeholder se quitó el 2026-12-14. Si se retoma:
  - El placeholder tenía minimapa, botón de cámara en el mapa y cambio por inclinación con
    `sensors_plus` (acelerómetro cada 200 ms; entraba a AR con más de 35° y volvía al mapa con
    menos de 25°, con histéresis).
  - Hacen falta un plugin de AR (ARCore/ARKit), permiso de cámara y `NSMotionUsageDescription` en
    iOS, y una forma de anclar la cámara al plano. El tipo de nodo `MARCADOR_AR` (con `aruco_id`)
    quedó reservado para marcadores físicos que sirvan de ancla.
- `flutter_blue_plus` 2.x: no se adopta por su licencia y su ping de telemetría al compilar (ver
  [ADR-0009](adr/0009-pinning-dependencias.md)).
