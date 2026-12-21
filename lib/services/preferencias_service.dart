import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Preferencia de texto: dónde se lee y cómo se cambia. Existe porque la voz
/// vive en `TtsService`, que expone un `ValueListenable` de solo lectura y un
/// método para cambiarla.
typedef PreferenciaTexto = ({
  ValueListenable<String?> valor,
  void Function(String? nuevo) cambiar,
});

/// Guarda los ajustes del usuario en el teléfono (`preferencias.json`, en la
/// carpeta privada de la app) y los recupera al abrirla.
///
/// Los ajustes siguen viviendo en sus notifiers: este servicio los rellena en
/// [cargar] y desde ahí guarda cada cambio, venga de la pantalla que venga.
///
/// Si no se puede leer o escribir (archivo dañado, web), la app sigue con los
/// valores por defecto y lo deja en el log.
class PreferenciasService {
  PreferenciasService({
    required this.interruptores,
    this.textos = const {},
    @visibleForTesting Future<Directory> Function()? carpeta,
  }) : _carpeta = carpeta ?? getApplicationSupportDirectory;

  /// Clave del JSON → ajuste de encendido/apagado.
  final Map<String, ValueNotifier<bool>> interruptores;

  /// Clave del JSON → ajuste de texto. `null` no se escribe.
  final Map<String, PreferenciaTexto> textos;

  final Future<Directory> Function() _carpeta;

  /// Cola de escrituras: una a la vez, para que dos cambios seguidos no se
  /// pisen en el archivo.
  Future<void> _escrituras = Future.value();

  /// Termina cuando ya se escribieron todos los cambios hechos hasta ahora.
  @visibleForTesting
  Future<void> get escriturasPendientes => _escrituras;

  /// Aplica lo guardado y empieza a guardar los cambios. Se llama una vez,
  /// antes de `runApp`, para que la app abra ya con el tema elegido.
  Future<void> cargar() async {
    try {
      final archivo = await _archivo();
      if (await archivo.exists()) {
        final datos = jsonDecode(await archivo.readAsString());
        if (datos is Map<String, dynamic>) _aplicar(datos);
      }
    } catch (e) {
      debugPrint('[Preferencias] no se pudieron leer, se usan los valores '
          'por defecto: $e');
    }
    for (final n in interruptores.values) {
      n.addListener(_guardar);
    }
    for (final t in textos.values) {
      t.valor.addListener(_guardar);
    }
  }

  void _aplicar(Map<String, dynamic> datos) {
    interruptores.forEach((clave, notifier) {
      if (datos[clave] case final bool v) notifier.value = v;
    });
    textos.forEach((clave, texto) {
      if (datos[clave] case final String v) texto.cambiar(v);
    });
  }

  void _guardar() {
    // Se toma la foto ahora: al escribir, los valores ya pudieron cambiar, y
    // ese cambio trae su propia escritura.
    final json = jsonEncode({
      for (final e in interruptores.entries) e.key: e.value.value,
      for (final e in textos.entries) e.key: ?e.value.valor.value,
    });
    _escrituras = _escrituras.then((_) => _escribir(json));
  }

  Future<void> _escribir(String json) async {
    try {
      final archivo = await _archivo();
      // Se escribe aparte y se renombra: si el sistema cierra la app a
      // mitad, queda el archivo anterior completo.
      final temporal = File('${archivo.path}.tmp');
      await temporal.writeAsString(json, flush: true);
      await temporal.rename(archivo.path);
    } catch (e) {
      debugPrint('[Preferencias] no se pudieron guardar: $e');
    }
  }

  Future<File> _archivo() async =>
      File('${(await _carpeta()).path}/preferencias.json');

  void dispose() {
    for (final n in interruptores.values) {
      n.removeListener(_guardar);
    }
    for (final t in textos.values) {
      t.valor.removeListener(_guardar);
    }
  }
}
