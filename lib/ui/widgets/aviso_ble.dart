import 'package:flutter/foundation.dart';

import '../../services/ble_service.dart' show BleEstado;

/// Título y explicación del diálogo que se muestra cuando algo impide
/// recibir balizas, o `null` si el estado no requiere que el usuario actúe.
({String titulo, String mensaje})? avisoBle(BleEstado estado) =>
    switch (estado) {
      BleEstado.permisosNegados => (
          titulo: 'Activa los permisos',
          mensaje: defaultTargetPlatform == TargetPlatform.iOS
              ? 'UTP-Guide necesita tu ubicación para detectar las balizas y '
                  'calcular tu posición dentro del edificio. En Ajustes → '
                  'UTP Guide → Ubicación, elige "Al usar la app" y deja '
                  'activada la ubicación exacta.'
              : 'UTP-Guide necesita los permisos de Bluetooth (Dispositivos '
                  'cercanos) y de Ubicación precisa para detectar las balizas '
                  'y calcular tu posición dentro del edificio. Actívalos en '
                  'Ajustes del sistema → Apps → UTP Guide → Permisos.',
        ),
      BleEstado.bluetoothApagado => (
          titulo: 'Activa el Bluetooth',
          mensaje: 'El Bluetooth está apagado. Actívalo desde el panel de '
              'control rápido para ver tu posición en el mapa.',
        ),
      BleEstado.ubicacionApagada => (
          titulo: 'Activa la ubicación',
          mensaje: 'La ubicación del teléfono está apagada y sin ella el '
              'sistema no entrega las señales de las balizas. Actívala desde '
              'el panel de control rápido para ver tu posición en el mapa.',
        ),
      _ => null,
    };
