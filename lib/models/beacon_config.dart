/// Configuración de una baliza BLE individual y de los parámetros
/// globales de calibración del sistema de posicionamiento.
///
/// Ambos modelos se cargan desde `assets/data/beacon_config.json` y son
/// inmutables después de la carga. Para modificarlos, editar el archivo
/// JSON y reiniciar la app (no requiere recompilar).
///
/// Ver `docs/positioning-ble.md` para el contexto físico y
/// `docs/adr/0002-parametros-path-loss.md` para la justificación de los
/// valores por defecto.
library;

import 'dart:math';

/// Configuración de una baliza física individual.
///
/// El campo [txPowerDbm] sobreescribe el `txPower_dbm_default` global
/// para esta baliza específica. Esto permite calibrar cada baliza por
/// separado, lo que es necesario porque dos balizas del mismo modelo y
/// configuración pueden tener un RSSI a 1 m que varía ±3 dBm debido a
/// tolerancia de fabricación y orientación.
class ConfigBeacon {
  /// Identificador iBeacon Minor (16 bits). Único dentro del UUID/Major.
  final int minor;

  /// Posición física de la baliza en metros, sistema de coordenadas del
  /// grafo (origen en esquina superior izquierda).
  final double x;
  final double y;

  /// RSSI medido a exactamente 1 metro de la baliza.
  ///
  /// Si es `null`, se usa el `txPowerDbmDefault` de [CalibracionPositioning].
  /// El valor debe ser negativo (típicamente entre -45 y -80).
  final double? txPowerDbm;

  /// Texto humano para identificar la baliza en logs y herramientas de
  /// debugging. No se muestra al usuario final.
  final String descripcion;

  const ConfigBeacon({
    required this.minor,
    required this.x,
    required this.y,
    required this.descripcion,
    this.txPowerDbm,
  });

  factory ConfigBeacon.fromJson(Map<String, dynamic> json) {
    return ConfigBeacon(
      minor: json['minor'] as int,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      // El campo es opcional — si no está, queda en null y se usa el global.
      txPowerDbm: (json['txPower_dbm'] as num?)?.toDouble(),
      descripcion: json['descripcion'] as String? ?? '',
    );
  }
}

/// Parámetros globales del modelo de path-loss y filtros del
/// `PositioningService`.
///
/// Los valores por defecto corresponden a un entorno interior con muros
/// de concreto (caso FISC). Para otros edificios, recalibrar siguiendo
/// el procedimiento en `docs/setup-beacons.md`.
class CalibracionPositioning {
  /// RSSI medido a 1 m, usado cuando una baliza no tiene su propio
  /// `txPowerDbm`. Valor típico: -65 dBm para Minew E2 Max a -12 dBm
  /// de potencia de transmisión.
  final double txPowerDbmDefault;

  /// Exponente del modelo de path-loss log-normal. Determina la tasa
  /// de decaimiento de la señal con la distancia.
  ///
  /// Rangos típicos:
  /// - 2.0    espacio libre
  /// - 2.5-3.0 oficinas con paredes ligeras
  /// - 3.0-4.0 edificios con muros de concreto (este es el caso FISC)
  /// - 4.0+   propagación a través de muros densos
  final double nExponentePerdida;

  /// Cantidad de lecturas RSSI que se promedian por baliza antes de
  /// usarlas en la trilateración.
  ///
  /// Más lecturas = más suavizado pero más lag. Default: 8.
  final int ventanaMediaMovil;

  /// Distancia máxima (en metros) a una arista del grafo para considerar
  /// válido el snap-to-graph. Más allá de este umbral, se reporta la
  /// posición cruda sin proyectar.
  final double toleranciaSnapMetros;

  /// Segundos que una baliza puede no ser detectada antes de
  /// considerarse fuera de rango y excluirse de la trilateración.
  ///
  /// Beacon Simulator emite cada 500 ms; 3 s = 6 anuncios consecutivos
  /// perdidos antes de descartar.
  final int expiracionLecturaSegundos;

  /// Si el snap-to-graph arranca activado con este entorno (campo
  /// opcional `snap_por_defecto`). Los entornos de prueba y calibración lo
  /// ponen en `false` para medir sin que el grafo maquille el error; si
  /// falta, vale `true` (comportamiento de producción). Ver ADR-0003.
  final bool snapPorDefecto;

  /// txPower aplicados en vivo por baliza desde la pantalla de
  /// Calibración (minor → dBm). Tienen prioridad sobre el `txPower_dbm`
  /// del archivo. No se leen del JSON: al exportar se escriben como el
  /// `txPower_dbm` de cada baliza.
  final Map<int, double> txPowerPorBaliza;

  const CalibracionPositioning({
    required this.txPowerDbmDefault,
    required this.nExponentePerdida,
    required this.ventanaMediaMovil,
    required this.toleranciaSnapMetros,
    required this.expiracionLecturaSegundos,
    this.snapPorDefecto = true,
    this.txPowerPorBaliza = const {},
  });

  /// Rango aceptado de `n`. Fuera de él la fórmula de path-loss da
  /// distancias absurdas (con n ≤ 0, división por cero o NaN).
  static const double nMinimo = 1.0;
  static const double nMaximo = 6.0;

  /// Distancia estimada (m) con el modelo de path-loss log-normal:
  /// `d = 10^((txPower − rssi) / (10·n))`. Única implementación de la
  /// fórmula: la usan el servicio de posicionamiento, la pantalla de
  /// calibración y los algoritmos del Modo Investigador.
  static double distanciaDesdeRssi({
    required double rssi,
    required double txPower,
    required double n,
  }) =>
      pow(10.0, (txPower - rssi) / (10.0 * n)).toDouble();

  /// txPower efectivo de una baliza: override en vivo, luego el del
  /// archivo ([txPowerArchivo]) y por último el default global.
  double txPowerEfectivo(int minor, double? txPowerArchivo) =>
      txPowerPorBaliza[minor] ?? txPowerArchivo ?? txPowerDbmDefault;

  CalibracionPositioning copyWith({
    double? txPowerDbmDefault,
    double? nExponentePerdida,
    int? ventanaMediaMovil,
    double? toleranciaSnapMetros,
    int? expiracionLecturaSegundos,
    bool? snapPorDefecto,
    Map<int, double>? txPowerPorBaliza,
  }) =>
      CalibracionPositioning(
        txPowerDbmDefault: txPowerDbmDefault ?? this.txPowerDbmDefault,
        nExponentePerdida: nExponentePerdida ?? this.nExponentePerdida,
        ventanaMediaMovil: ventanaMediaMovil ?? this.ventanaMediaMovil,
        toleranciaSnapMetros: toleranciaSnapMetros ?? this.toleranciaSnapMetros,
        expiracionLecturaSegundos:
            expiracionLecturaSegundos ?? this.expiracionLecturaSegundos,
        snapPorDefecto: snapPorDefecto ?? this.snapPorDefecto,
        txPowerPorBaliza: Map.unmodifiable(
            txPowerPorBaliza ?? this.txPowerPorBaliza),
      );

  /// Valores por defecto para edificio FISC (muros de concreto).
  ///
  /// Se usan cuando `beacon_config.json` no incluye el bloque
  /// `calibracion`. Ver `docs/adr/0002-parametros-path-loss.md`.
  static const defaults = CalibracionPositioning(
    txPowerDbmDefault: -65.0,
    nExponentePerdida: 3.5,
    ventanaMediaMovil: 8,
    toleranciaSnapMetros: 3.0,
    expiracionLecturaSegundos: 3,
  );

  /// Parsea desde JSON aplicando defaults si faltan campos.
  ///
  /// Aplica defaults silenciosamente (sin lanzar excepción) para que el
  /// archivo pueda evolucionar agregando campos sin romper apps viejas.
  /// Los valores fuera de rango se recortan: un `n` de 0 o una ventana de
  /// 0 lecturas romperían el cálculo (NaN o todas las balizas con el
  /// mismo peso). Acepta enteros escritos como `8.0`.
  factory CalibracionPositioning.fromJson(Map<String, dynamic> json) {
    double? leerDouble(String clave) {
      final v = (json[clave] as num?)?.toDouble();
      return v != null && v.isFinite ? v : null;
    }

    final n = leerDouble('n_exponente_perdida');
    final ventana = leerDouble('ventana_media_movil');
    final tolerancia = leerDouble('tolerancia_snap_metros');
    final expiracion = leerDouble('expiracion_lectura_segundos');
    return CalibracionPositioning(
      txPowerDbmDefault:
          leerDouble('txPower_dbm_default') ?? defaults.txPowerDbmDefault,
      nExponentePerdida: n == null
          ? defaults.nExponentePerdida
          : n.clamp(nMinimo, nMaximo),
      ventanaMediaMovil: ventana == null
          ? defaults.ventanaMediaMovil
          : max(1, ventana.round()),
      toleranciaSnapMetros: tolerancia == null
          ? defaults.toleranciaSnapMetros
          : max(0.0, tolerancia),
      expiracionLecturaSegundos: expiracion == null
          ? defaults.expiracionLecturaSegundos
          : max(1, expiracion.round()),
      snapPorDefecto: json['snap_por_defecto'] as bool? ?? true,
    );
  }
}
