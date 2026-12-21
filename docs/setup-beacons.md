# Instalación y calibración de balizas BLE

Este documento describe el procedimiento físico para instalar las balizas Minew E2 Max en un piso y calibrar los parámetros del sistema de posicionamiento.

> **Prerrequisito:** el piso debe estar ya modelado en `assets/maps/<edificio>_<piso>.svg` y `assets/data/grafo.json`. Las coordenadas de las balizas que se registran en `beacon_config.json` están en el mismo sistema (metros desde la esquina superior izquierda) que los nodos del grafo. Ver [`map-format.md`](map-format.md) para el procedimiento de autoría del mapa.

## 1. Hardware

### Modelo recomendado

**Minew E2 Max** (nRF52, BLE 5.0). Datos de la ficha del fabricante:

- 4 pilas AA reemplazables (5800 mAh en total), hasta 10 años con la configuración de fábrica
- 72 × 72 × 23 mm, 145 g, IP65, con botón y LED. Vienen en cajas de 8
- Hasta 240 m en espacio abierto. Con esa potencia una baliza se oye desde otros pasillos: por eso se baja
- De fábrica: iBeacon con UUID `E2C56DB5-DFFB-48D2-B060-D0F5A71096E0`, Major 0, Minor 0, 0 dBm, −59 dBm a 1 m, cada 900 ms. **Así la app la ignora**: hay que configurarla

### Cantidad mínima

| Área | Balizas mínimas | Distribución recomendada |
|------|----------------|--------------------------|
| Salón individual (≤ 30 m²) | 2 | Esquinas opuestas |
| Pasillo recto (≤ 20 m) | 2 | Cada extremo |
| Pasillo largo (> 20 m) | 3+ | Cada extremo + medio |
| Intersección de pasillos | 1 | Centro de la intersección |
| Piso completo | Depende del plano | Ver abajo |

### Cuántas balizas para un piso completo

Las balizas del entorno `demo` son ficticias, igual que su plano. Para el piso del piloto la cantidad salió de
simular el centroide de la app con dos modelos de propagación hechos por separado, probando todas las
cantidades de 8 a 40. Con la persona quieta y sin snap:

| Balizas | Error medio (modelo 1 / modelo 2) |
|---|---|
| 16 | 5,8 / 4,3 m |
| **20** | **5,2 / 3,7 m** |
| 25 | 4,8 / 3,4 m |
| 30 | 4,5 / 3,1 m |

- **No hay una cantidad óptima:** desde 20, cada baliza extra mejora unos 10 cm o menos. Cortar en 20 o en 30
  es un criterio de costo.
- **El óptimo es plano:** moverlas hasta 1,5 m a lo largo de la pared cambia el error medio en menos de 0,1 m.
- **Con pocas no hay redundancia:** si se apaga una de los extremos, esa zona del piso queda mal ubicada.

Es una simulación, no una medición: sirve para comparar repartos, no para prometer precisión. Lo que más pesa y
falta medir es cuánto varía la señal de un punto a otro.

## 2. Configuración de cada baliza

Con la app **BeaconSET Plus** (BeaconSET+) de Minew. Contraseña de fábrica: `minew123`.

| Campo | Valor |
|-------|-------|
| **Slot 1, tipo** | iBeacon |
| **UUID** | El de tu proyecto. Genera uno propio: `12345678-1234-1234-1234-123456789abc` es solo un ejemplo |
| **Major** | Número del piso: debe coincidir con `major` de `beacon_config.json` |
| **Minor** | Único por baliza (1, 2, 3…) |
| **Radio Power** | **−4 dBm**, igual en todas |
| **Adv. Interval** | **400 ms** |
| **RSSI@1m** | Da igual: la app usa el de `beacon_config.json` |
| **Trigger** | Apagado. Con el trigger encendido y sin «Always advertise», solo emite al tocar el botón |
| **Slot con Info** | Dejarlo (4000 ms): informa la batería y la MAC |
| **Los demás slots** (UID, URL, TLM) | NO DATA |

- **Batería:** con solo iBeacon a 400 ms e Info salen unos 2,8 anuncios por segundo, parecido a los ~2,7 de fábrica con todos los slots encendidos. La duración debería ser similar.
- **Seguridad:** cambia la contraseña. Al terminar la calibración conviene ponerlas en no conectable (ahorra ~20 % y nadie las reconfigura). Prueba antes con una sola que puedas volver a conectarte.
- **«Power off»** la deja muda hasta usar el botón.
- Anota la **MAC** junto al minor: es lo que muestra la trama Info cuando haya que cambiar pilas.

> **Importante:** todas las balizas del proyecto comparten el mismo UUID. El UUID identifica al sistema UTP-Guide; Major identifica el piso; Minor identifica la baliza individual.
>
> **La app descarta las lecturas cuyo Major no coincide** con el `major` de `beacon_config.json`, y también los Minor que no estén registrados ahí (desde el 2026-10-28). Si una baliza no aparece en el mapa pero sí en el diagnóstico de Calibración, revisa primero su Major.

## 3. Instalación física

### Posicionamiento

- **Altura:** 2.4 - 2.8 m del suelo (arriba de las puertas, debajo del techo)
- **Orientación:** la cara con el sensor BLE hacia el espacio abierto del pasillo o sala
- **Espacio libre:** al menos 30 cm de cualquier objeto metálico grande (extintores, tableros eléctricos, ductos)
- **Fijación:** soporte con tornillos en pared de concreto o repello. El fabricante solo recomienda el adhesivo en superficies lisas (metal, vidrio, cerámica, acrílico, PVC)
- **Lejos de esquinas y obstáculos**; en espacios altos, en la pared y no en el techo

### Plano de instalación

Por cada baliza, anotar en una hoja de campo:

| Minor | Ubicación descriptiva | x (m) | y (m) | TX Power | Fecha |
|-------|----------------------|-------|-------|----------|-------|
| 1 | Pared norte, esquina NO | 0.5 | 0.5 | -4 dBm | 2026-05-20 |
| 2 | Pared sur, esquina SE | 4.5 | 4.5 | -4 dBm | 2026-05-20 |
| ... | | | | | |

Las coordenadas `(x, y)` se miden desde la **esquina superior izquierda** del plano, en **metros**, con cinta métrica o medidor láser.

## 4. Configuración del sistema

Una vez instaladas, registrar todas las balizas en `assets/data/beacon_config.json`:

```json
{
  "uuid": "12345678-1234-1234-1234-123456789abc",
  "major": 1,
  "calibracion": {
    "txPower_dbm_default": -65,
    "n_exponente_perdida": 3.5,
    "ventana_media_movil": 8,
    "tolerancia_snap_metros": 3.0,
    "expiracion_lectura_segundos": 3
  },
  "beacons": [
    {"minor": 1, "x": 0.5, "y": 0.5, "txPower_dbm": -65, "descripcion": "Pared norte, esquina NO"},
    {"minor": 2, "x": 4.5, "y": 4.5, "txPower_dbm": -65, "descripcion": "Pared sur, esquina SE"}
  ]
}
```

> **Nota:** el `txPower_dbm` en el archivo es el RSSI **medido a 1 metro de distancia**, no la potencia de transmisión configurada en la baliza. Estos números son diferentes. Ver paso 5.

## 5. Calibración con la pantalla `/calibracion`

Desde la versión actual, el procedimiento de campo se hace dentro de la app. Abrir Ajustes → Desarrollador → "Calibración BLE (campo)". Ahí:

1. **Stats en vivo:** cada baliza detectada muestra RSSI actual y promedio sobre N muestras, con desviación estándar y distancia calculada usando la calibración vigente.
2. **Herramienta "Distancia conocida":** ingresa la distancia real desde donde estás parado y la app sugiere qué valor de `n` o `txPower` haría que el cálculo coincida con la realidad.
3. **Sliders en vivo:** mueve `n`, ventana de media móvil y tolerancia de snap para ver el efecto inmediatamente. Cuando los valores se sientan bien, copia el bloque JSON sugerido en la sección "Aplicar permanentemente" y pégalo en `assets/data/beacon_config.json`.
4. **Export CSV:** botón de copia al portapapeles que produce un CSV listo para pegar en Sheets/Excel.

En builds de debug la sección Desarrollador se ve siempre. En release (por ejemplo, el `.ipa`) se activa con **7 toques en «Versión»**, en Ajustes → Acerca de, y queda activada hasta que elijas «Ocultar estas opciones».

Las secciones 5 y 6 originales (cálculo manual de `txPower` y `n`) se mantienen abajo para referencia teórica y para casos donde la pantalla no esté disponible (por ejemplo, build de release antes de un deploy).

## 5b. Calibración manual del `txPower` por baliza

Para cada baliza, medir el RSSI a 1 metro exacto:

1. Caminar hasta estar a **1.00 m exactos** de la baliza (cinta métrica)
2. Mantener el teléfono a la altura del pecho, sin obstrucciones entre el teléfono y la baliza
3. Esperar 10 segundos para que el promedio se estabilice
4. Anotar el RSSI promedio que reporta la app

El valor anotado es el `txPower_dbm` a registrar en `beacon_config.json` para esa baliza específica.

**Por qué cada baliza puede tener un valor distinto:**

- Tolerancia de fabricación (±2 dBm normal entre unidades del mismo lote)
- Orientación de la antena
- Materiales cercanos (un panel de yeso vs. una pared de concreto detrás de la baliza)

## 6. Calibración del exponente `n`

El parámetro `n` describe qué tan rápido decae la señal con la distancia en el ambiente específico. Procedimiento:

1. Elegir una baliza ya calibrada (con su `txPower_dbm` correcto)
2. Posicionarse a distancias conocidas: 1 m, 2 m, 3 m, 5 m, 8 m
3. Para cada distancia, anotar el RSSI promedio (10 s de muestreo)
4. Resolver `n` con la ecuación:

```
n = (txPower - RSSI) / (10 · log₁₀(d))
```

5. Calcular el promedio de `n` para todas las distancias
6. Registrar en `beacon_config.json → calibracion → n_exponente_perdida`

**Valores esperados para FISC:**

| Distancia (m) | RSSI esperado @ txPower=-65, n=3.5 |
|---------------|------------------------------------|
| 1             | -65 dBm                            |
| 2             | -75.5 dBm                          |
| 3             | -81.7 dBm                          |
| 5             | -89.5 dBm                          |
| 8             | -96.6 dBm                          |

Si tus mediciones reales se desvían más de 3 dBm de la tabla, recalibra `n`.

## 7. Verificación

Con `beacon_config.json` actualizado, abrir la app y validar:

1. **Chip BLE en MapaScreen:** debe mostrar el número correcto de balizas detectadas en cada zona
2. **Coordenadas en la NavigationCard:** caminar a posiciones conocidas y verificar que las coordenadas reportadas coincidan con ±1.5 m
3. **Punto azul en el mapa:** debe estar visible y moverse suavemente cuando caminas, sin saltos bruscos ni parpadeos

Si el sistema reporta consistentemente posiciones lejanas o el punto salta:

- Saltos bruscos → aumentar `ventana_media_movil` a 10-12
- Posición sesgada hacia balizas específicas → calibrar `txPower_dbm` de esas balizas
- Posición fuera del grafo → verificar `tolerancia_snap_metros` y cobertura del grafo

## 8. Mantenimiento

- **Anual:** verificar batería de las balizas (la app de Minew reporta el voltaje)
- **Tras renovación del edificio:** recalibrar todas las balizas en zonas modificadas (las nuevas paredes cambian el patrón de propagación)
- **Tras quejas de usuarios:** revisar la zona reportada como problemática, verificar que las balizas locales siguen funcionando y bien fijadas

## Referencias

- iBeacon Specification (Apple): https://developer.apple.com/ibeacon/
- Minew E2 Max datasheet: https://www.minew.com/product/e2-max/
- Path Loss Models for Indoor Propagation: Rappaport, T.S. "Wireless Communications: Principles and Practice"
