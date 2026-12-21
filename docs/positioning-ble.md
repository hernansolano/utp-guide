# Posicionamiento BLE — Modelo y algoritmo

Este documento explica en detalle cómo UTP-Guide estima la posición del usuario dentro del edificio usando balizas Bluetooth Low Energy (BLE).

## El problema

Las técnicas tradicionales de localización (GPS) no funcionan en interiores. Los muros, el techo y las estructuras de concreto bloquean la señal de los satélites. Para guiar a un usuario dentro de un edificio necesitamos una técnica alternativa.

Las balizas BLE (iBeacon, Eddystone) emiten un anuncio periódico que cualquier dispositivo cercano puede recibir. Midiendo la **intensidad de la señal recibida (RSSI)** podemos estimar la **distancia** entre el dispositivo y la baliza. Con suficientes balizas en posiciones conocidas, podemos triangular la posición del usuario.

## El modelo de path-loss

La intensidad de una señal de radio decae con la distancia siguiendo una **ley de potencia** llamada modelo de path-loss log-normal. La ecuación es:

```
RSSI(d) = txPower - 10 · n · log₁₀(d)
```

Despejando `d`:

```
d = 10 ^ ((txPower - RSSI) / (10 · n))
```

Donde:

| Símbolo   | Significado |
|-----------|-------------|
| `d`       | Distancia entre el dispositivo y la baliza, en metros |
| `RSSI`    | Intensidad de la señal recibida, en dBm (negativo) |
| `txPower` | RSSI medido a 1 metro de la baliza, en dBm (calibrado) |
| `n`       | Exponente de pérdida del entorno (sin unidades) |

### El parámetro `n` (exponente de pérdida)

Es el parámetro más sensible al entorno. Determina qué tan rápido decae la señal con la distancia:

| Entorno                                  | Rango de `n` |
|------------------------------------------|--------------|
| Espacio libre (ideal, vacío)             | 2.0          |
| Oficinas con paredes ligeras (drywall)   | 2.5–3.0      |
| **Edificios con muros de concreto (FISC)** | **3.0–3.5**  |
| A través de muros densos (NLOS severo)   | 4.0–5.0      |

UTP-Guide usa **`n = 3.5`** como default de código (valor de literatura para concreto). Este valor puede ajustarse en `assets/data/beacon_config.json` sin recompilar.

**Medición real (EXP1, 2026-06-24):** en un pasillo del edificio se midió **`n ≈ 1.6`** (R² = 0.96) con **TxPower ≈ −59 dBm**. Es menor que el de espacio libre porque el pasillo actúa como guía de onda (las reflexiones en muros y piso suman señal). El entorno `demo` ya usa esos valores; dentro de los salones habrá que medir de nuevo.

Ver [ADR-0002](adr/0002-parametros-path-loss.md) para la justificación detallada.

#### Limitación: `n` uniforme en todo el piso

El modelo actual asume **un solo `n` global** que aplica por igual a todas las balizas y toda la planta. En la realidad `n` varía por zona:

- **Pasillos amplios** (LOS, pocas obstrucciones): `n` baja, 2.5–3.0
- **Salones con mobiliario y personas**: `n` sube, 3.0–4.0
- **Cerca de paredes externas o ductos metálicos**: `n` puede ser >4.0
- **Esquinas con reflexiones múltiples**: `n` efectivo difícil de modelar (multipath)

Para Fase 1 esta simplificación es aceptable porque:
1. El piloto es un solo piso del FISC con propagación relativamente uniforme
2. El `n` se calibra como promedio del comportamiento típico, no para el peor caso
3. El snap-to-graph corrige errores de hasta 3 m, lo que absorbe parte del sesgo de zona

Si en producción la precisión resulta insuficiente, las opciones de mejora son:

- **Mapa de zonas con `n` distinto**: definir polígonos en el grafo y asignar `n` por zona. Cambio invasivo en el modelo de datos.
- **Fingerprinting**: levantamiento empírico de RSSI por puntos de grilla, reemplaza el modelo de path-loss por matching con una base de datos. Más preciso pero requiere fase offline de medición (horas).
- **Filtro de Kalman**: suaviza el estimado entre actualizaciones, no resuelve el sesgo sistemático pero reduce el jitter visible.

Ver [ADR-0002](adr/0002-parametros-path-loss.md) y la propuesta de regresión lineal multi-distancia, que mitigaría este problema parcialmente al permitir un `n` distinto por baliza.

### El parámetro `txPower`

Es la potencia de señal medida a exactamente 1 metro de la baliza. Cada modelo de baliza tiene un valor distinto:

| Modelo            | txPower típico |
|-------------------|----------------|
| iBeacon iOS (Beacon Simulator) | -59 dBm |
| **Minew E2 Max (potencia reducida interior)** | **-65 dBm** |
| Minew E2 Max (potencia estándar) | -59 dBm |
| Estimote LTE Beacon | -77 dBm |

UTP-Guide soporta un `txPower_dbm_default` global y un `txPower_dbm` por baliza individual. Si una baliza tiene su propio campo, se usa ese; si no, el global.

## Trilateración por centroide ponderado

Con la distancia estimada a cada baliza y la posición conocida de cada baliza, queremos estimar la posición del usuario `(x, y)`.

UTP-Guide usa **centroide ponderado** en lugar de trilateración matricial clásica. El cálculo es:

```
x_usuario = Σ (xᵢ · wᵢ) / Σ wᵢ
y_usuario = Σ (yᵢ · wᵢ) / Σ wᵢ

donde wᵢ = 1 / dᵢ²
```

Es decir, cada baliza vota por su propia posición, y su voto pesa proporcionalmente al inverso del cuadrado de la distancia. Las balizas más cercanas tienen mucho más peso que las lejanas.

**Ventajas sobre trilateración matricial:**

1. Funciona con cualquier cantidad de balizas visibles (1, 2, 3+), no requiere exactamente 3
2. Robusto a una sola baliza con RSSI muy ruidosa (sus contribuciones se diluyen)
3. No falla con configuraciones geométricas degeneradas (balizas colineales)
4. Computacionalmente trivial — O(n) por estimación

**Desventajas:**

1. Sesgada hacia el interior del polígono de balizas — un usuario fuera del triángulo de balizas será reportado en el borde
2. Menos precisa que least-squares en condiciones ideales

Ver [ADR-0001](adr/0001-centroide-ponderado.md) para la decisión completa.

## Escaneo en Android

`BleService` mantiene un escaneo **continuo** y emite una lectura por anuncio recibido, con la hora en que llegó.

- **Límite de Android:** más de 5 inicios de escaneo en 30 s y el sistema deja de entregar resultados sin avisar. El servicio no pasa de 4, y renueva el escaneo cada 8 min porque los muy largos quedan degradados.
- **Filtro:** el sistema solo entrega los iBeacons con el UUID del proyecto. Con la pantalla de calibración abierta se escanea sin filtro, para diagnosticar.
- **Permisos:** hacen falta Dispositivos cercanos, ubicación **precisa** y la ubicación del teléfono encendida (ver [ADR-0004](adr/0004-permisos-runtime.md)).
- **Recuperación:** se reanuda solo al encender el Bluetooth o la ubicación, al volver de segundo plano y 10 s después de un fallo.

Para verlo en un teléfono o emulador: `adb shell dumpsys bluetooth_manager`, sección *GATT Scanner Map*.

## iPhone: una lectura por segundo

Core Location entrega cerca de **una lectura por segundo** por baliza, sin importar su intervalo. La ventana de 8
lecturas son entonces unos 8 s, no 2-4: en una simulación caminando a 1,2 m/s el punto va unos 4,5 m atrasado,
contra 1-2 m con 3 lecturas. Pendiente de decidir si la ventana pasa a medirse en segundos. Mientras tanto se puede
probar con el slider de ventana en `/calibracion`.

## Tramas de Minew que podrían servir

Definidas en *BeaconPlus Frame Definition* V005. Hoy la app solo lee el iBeacon estándar.

- **Info** (servicio `0xFFE1`, tipo `A1 08`): batería en %, MAC y nombre. Serviría para una pantalla de
  mantenimiento. No trae el minor, por eso hay que anotar la MAC de cada baliza.
- **«Fake iBeacon»** (servicio `0xFFF1`): UUID, major, minor, RSSI a 1 m y batería, pero sin el formato de Apple. En
  teoría iOS la entregaría por Core Bluetooth a más de una lectura por segundo. Falta confirmar que el firmware del
  E2 Max la ofrezca: el manual de configuración no la menciona.

## Filtros de ruido

El RSSI de BLE es ruidoso. Una lectura cruda puede variar ±5 dBm de un instante al siguiente para una baliza estacionaria — eso se traduce en variaciones de 1-2 metros en la distancia estimada. Aplicamos dos filtros:

### Filtro 1: Media móvil por baliza

Mantenemos una **cola circular de 8 lecturas recientes** por baliza con el **RSSI en dBm**. Se promedian los dBm y recién ese promedio pasa por el modelo de path-loss, con la calibración vigente.

```
ventana[minor] = Queue<double>  // RSSI, FIFO, max 8 entradas
distancia = 10^((txPower − mean(ventana[minor])) / (10·n))
```

**Por qué en dBm y no en metros (corregido el 2026-12-17):** la fórmula es exponencial, así que promediar distancias deja que una sola lectura mala domine. Con n=1,6 y txPower=-59, siete lecturas a -70 dBm (4,9 m) y una a -95 dBm (178 m) dan un promedio de **26,5 m**; promediando los dBm salen -73 dBm, o sea **7,6 m**. Además, como la ventana guarda RSSI, un cambio de `n` o de txPower en `/calibracion` se aplica a la próxima posición sin esperar a que la ventana se renueve.

**Por qué 8 lecturas:** cada anuncio recibido cuenta una sola vez, y una baliza típica emite ~2-5 por segundo. 8 lecturas representan ~2-4 segundos de historia, suficiente para suavizar fluctuaciones rápidas sin agregar lag perceptible.

### Filtro 2: Limpieza de balizas obsoletas

Si una baliza deja de estar en rango, sus últimas 8 lecturas siguen en memoria. Para evitar que una baliza "fantasma" siga sesgando la posición:

- Cada `BeaconReading` lleva un timestamp
- Antes de cada estimación de posición, eliminamos balizas cuya última lectura tenga más de **3 segundos**
- El umbral está en `beacon_config.json → calibracion → expiracion_lectura_segundos`

La limpieza corre con cada lectura y, además, con un timer de 1 s: si todas las balizas expiran, el servicio emite `null` (el punto azul desaparece) aunque no llegue ninguna lectura nueva. Antes solo corría con las lecturas y el punto se quedaba congelado al perder la señal.

### Filtro 3: Suavizado del punto

Después del snap, el punto se desliza hacia cada posición nueva con un filtro exponencial **por tiempo**: recorre `1 − e^(−Δt/τ)` del camino, con τ = 0,7 s. Al depender del tiempo y no de cuántas lecturas llegan, se comporta igual con 2 o con 6 balizas, y con las ráfagas de 1 Hz de iOS. Se puede apagar aparte del snap (Ajustes → Desarrollador, o `/calibracion`).

## Snap-to-graph

La posición cruda de la trilateración puede estar en cualquier lado: dentro de una pared, fuera del edificio, en una zona inaccesible. El **snap-to-graph** proyecta la posición al punto más cercano de cualquier **arista** del grafo de navegación.

Algoritmo:

```
1. Calcular (x_raw, y_raw) por centroide ponderado
2. Para cada arista (a, b) del grafo:
   - p* = punto más cercano a (x_raw, y_raw) en el segmento ab
   - d  = distancia euclidiana de (x_raw, y_raw) a p*
3. Tomar p* con d mínima
4. Si d_min ≤ tolerancia_snap (default 3m):
     → acercar la posición a mitad de camino hacia p* (pull suave, _factorSnap = 0,5)
   Si no:
     → reportar (x_raw, y_raw) sin modificar (el usuario está fuera del grafo)
```

**Snap por entorno:** el campo `snap_por_defecto` de `beacon_config.json` decide si el snap arranca encendido. Los entornos de pruebas y calibración lo ponen en `false` para medir sin que el grafo maquille el error; si falta, vale `true`. Antes el snap arrancaba siempre encendido y volvía a encenderse con cada reinicio. La validación de `/calibracion` mide siempre contra el centroide crudo (`posicionCrudaStream`), sin snap ni suavizado.

**Por qué proyectar a aristas y no solo a nodos:**

Si un usuario está caminando por un pasillo de 20 m, el nodo más cercano puede estar a 10 m de distancia (en el extremo del pasillo). Snap-a-nodo lo mostraría parpadeando entre los dos extremos. Snap-a-arista lo muestra exactamente sobre el pasillo, deslizándose a lo largo del segmento conforme camina. Es lo que el usuario espera ver.

Ver [ADR-0003](adr/0003-snap-to-graph-aristas.md) para más detalle.

## Configuración

Todos los parámetros viven en `assets/data/beacon_config.json`:

```json
{
  "uuid": "12345678-1234-1234-1234-123456789abc",
  "major": 1,
  "calibracion": {
    "txPower_dbm_default": -65,
    "n_exponente_perdida": 3.5,
    "ventana_media_movil": 8,
    "tolerancia_snap_metros": 3.0,
    "expiracion_lectura_segundos": 3,
    "snap_por_defecto": false
  },
  "beacons": [
    {"minor": 1, "x": 0.5, "y": 0.5, "txPower_dbm": -65, "descripcion": "..."},
    ...
  ]
}
```

Si estos parámetros cambian, **no hace falta recompilar** la app: solo reemplazar el archivo en `assets/data/` y reiniciar.

## Modo simulación (sin hardware)

Para iterar el pipeline sin balizas físicas, la app incluye `SimulatedBleService`. Cuando el toggle "Modo simulación" en Settings está activo, el `BleSourceMultiplexer` reemplaza el escaneo real por uno sintético:

1. El usuario arrastra el dedo sobre el mapa de `MapaScreen` para definir una "posición virtual"
2. Cada 500 ms, el simulador recorre las balizas registradas en `beacon_config.json` y calcula la distancia desde la posición virtual a cada una
3. Aplica el **inverso del modelo de path-loss** (`rssi = txPower − 10·n·log10(d)`) para producir un RSSI teórico
4. Le agrega ruido gaussiano con σ = 3 dBm para imitar la variación natural
5. Emite la lectura como `BeaconReading`, indistinguible de una real para el resto del pipeline

El dot azul que aparece en el mapa es el resultado de procesar esas lecturas sintéticas con el mismo algoritmo de trilateración + snap-to-graph que se usa en producción. Una cruz roja marca la posición virtual donde el usuario soltó el dedo — comparar dot azul vs cruz roja es el indicador visual de qué tan bien calibrado está el sistema.

Ver [ADR-0008](adr/0008-simulador-ble-para-testing.md) para el razonamiento completo.

## Pasos siguientes (Fase 2+)

- **Filtro de Kalman** para suavizado temporal entre estimaciones consecutivas
- **Calibración automática** del parámetro `n` usando posiciones conocidas (puntos de referencia ArUco)
- **Manejo de pisos** usando el campo `major` del iBeacon como identificador de piso
- **Persistencia local** del historial de RSSI para análisis offline

Ver el [roadmap](roadmap.md).
