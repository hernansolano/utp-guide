package com.utpguide.utp_guide

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

/**
 * Texto a voz con el motor del sistema (`android.speech.tts.TextToSpeech`).
 *
 * Reemplaza a flutter_tts: la app solo necesita configurar, hablar y detener, y
 * así no depende de un plugin que aplica el plugin de Kotlin antiguo (incompatible
 * con el Kotlin integrado de AGP 9). Todo ocurre en el dispositivo, sin red.
 *
 * Canal `utp_guide/tts`:
 * - `configurar` {velocidad, tono, volumen} → idioma elegido (String) o null si no
 *   hay voz en español.
 * - `voces` → lista de las voces en español instaladas ({id, idioma, calidad,
 *   sinConexion, predeterminada}); quién es la mejor lo decide `TtsService`.
 * - `hablar` {texto, voz} → true si quedó encolado. Interrumpe la locución
 *   anterior. Con `voz` null (o ya desinstalada) elige el motor por idioma.
 * - `detener` → null.
 */
class TtsChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, "utp_guide/tts")
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val ids = AtomicInteger()

    private var tts: TextToSpeech? = null
    private var listo = false
    private var falloInit = false

    /** Llamadas que llegaron antes de que el motor terminara de iniciar. */
    private val pendientes = mutableListOf<Pair<MethodCall, MethodChannel.Result>>()

    private var velocidad = 1.0f
    private var tono = 1.0f
    private var volumen = 1.0f
    private var focusRequest: AudioFocusRequest? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when {
            falloInit -> responderSinMotor(call, result)
            !listo -> {
                pendientes.add(call to result)
                iniciarMotor()
            }
            else -> despachar(call, result)
        }
    }

    private fun iniciarMotor() {
        if (tts != null) return
        tts = TextToSpeech(context) { estado ->
            // El callback llega en el hilo principal.
            if (estado == TextToSpeech.SUCCESS) {
                listo = true
                tts?.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}
                    override fun onDone(utteranceId: String?) = terminada(utteranceId)
                    @Deprecated("Requerido por la API anterior a 21")
                    override fun onError(utteranceId: String?) = terminada(utteranceId)
                    override fun onError(utteranceId: String?, errorCode: Int) =
                        terminada(utteranceId)
                    override fun onStop(utteranceId: String?, interrupted: Boolean) =
                        terminada(utteranceId)
                })
            } else {
                Log.w(TAG, "El motor de texto a voz no inició (estado $estado)")
                falloInit = true
                tts?.shutdown()
                tts = null
            }
            val cola = pendientes.toList()
            pendientes.clear()
            cola.forEach { (c, r) -> if (listo) despachar(c, r) else responderSinMotor(c, r) }
        }
    }

    /**
     * Locución en curso. Al cortar una frase con otra (QUEUE_FLUSH), el aviso
     * de "detenida" de la anterior llega DESPUÉS de pedir el foco para la
     * nueva: solo la locución vigente puede soltar el foco de audio.
     */
    @Volatile private var actual: String? = null

    private fun terminada(utteranceId: String?) {
        if (utteranceId != null && utteranceId == actual) {
            actual = null
            soltarFoco()
        }
    }

    private fun despachar(call: MethodCall, result: MethodChannel.Result) {
        val motor = tts ?: return responderSinMotor(call, result)
        when (call.method) {
            "configurar" -> {
                velocidad = (call.argument<Double>("velocidad") ?: 1.0).toFloat()
                tono = (call.argument<Double>("tono") ?: 1.0).toFloat()
                volumen = (call.argument<Double>("volumen") ?: 1.0).toFloat()
                motor.setSpeechRate(velocidad)
                motor.setPitch(tono)
                result.success(elegirIdioma(motor))
            }
            "voces" -> result.success(listarVoces(motor))
            "hablar" -> {
                val texto = call.argument<String>("texto").orEmpty()
                if (texto.isBlank()) return result.success(false)
                aplicarVoz(motor, call.argument<String>("voz"))
                pedirFoco()
                val params = Bundle().apply {
                    putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, volumen)
                }
                val id = "utp-${ids.incrementAndGet()}"
                actual = id
                val ok = motor.speak(texto, TextToSpeech.QUEUE_FLUSH, params, id) ==
                    TextToSpeech.SUCCESS
                if (!ok) soltarFoco()
                result.success(ok)
            }
            "detener" -> {
                actual = null
                motor.stop()
                soltarFoco()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Prefiere español latinoamericano (la app usa español neutro) y cae a
     * España o a cualquier español instalado. Devuelve la etiqueta elegida.
     */
    private fun elegirIdioma(motor: TextToSpeech): String? {
        val candidatos = listOf("es-419", "es-US", "es-MX", "es-ES", "es")
            .map { Locale.forLanguageTag(it) }
        for (locale in candidatos) {
            val disp = motor.isLanguageAvailable(locale)
            if (disp >= TextToSpeech.LANG_AVAILABLE) {
                motor.setLanguage(locale)
                return locale.toLanguageTag()
            }
        }
        Log.w(TAG, "No hay voz en español instalada")
        return null
    }

    /** Voces del motor. Algunos motores devuelven null o lanzan al listarlas. */
    private fun vocesDe(motor: TextToSpeech): Collection<Voice> =
        try {
            motor.voices ?: emptyList()
        } catch (e: RuntimeException) {
            Log.w(TAG, "El motor no pudo listar sus voces", e)
            emptyList()
        }

    /**
     * Voces en español instaladas. Se omiten los alias de Google como
     * `es-US-language`: no son una voz concreta, sino "la que toque" para ese
     * idioma, que repite otra de la lista y puede resolverse por internet.
     */
    private fun listarVoces(motor: TextToSpeech): List<Map<String, Any?>> {
        val porDefecto = try {
            motor.defaultVoice?.name
        } catch (e: RuntimeException) {
            Log.w(TAG, "El motor no informó su voz por defecto", e)
            null
        }
        return vocesDe(motor)
            .filter { v ->
                v.locale.language in setOf("es", "spa") &&
                    !v.name.endsWith("-language") &&
                    v.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true
            }
            .map { v ->
                mapOf(
                    "id" to v.name,
                    "idioma" to v.locale.toLanguageTag(),
                    "calidad" to when {
                        v.quality >= Voice.QUALITY_VERY_HIGH -> 3
                        v.quality >= Voice.QUALITY_HIGH -> 2
                        else -> 1
                    },
                    "sinConexion" to !v.isNetworkConnectionRequired,
                    "predeterminada" to (v.name == porDefecto),
                )
            }
    }

    /** Voz aplicada al motor; evita volver a buscarla en cada frase. */
    private var vozAplicada: String? = null

    private fun aplicarVoz(motor: TextToSpeech, id: String?) {
        if (id == vozAplicada) return
        val voz = id?.let { vocesDe(motor).firstOrNull { v -> v.name == it } }
        if (voz != null && motor.setVoice(voz) == TextToSpeech.SUCCESS) {
            vozAplicada = id
        } else {
            vozAplicada = null
            elegirIdioma(motor)
        }
    }

    private fun responderSinMotor(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "configurar" -> result.success(null)
            "voces" -> result.success(emptyList<Any>())
            "hablar" -> result.success(false)
            "detener" -> result.success(null)
            else -> result.notImplemented()
        }
    }

    /** Baja el volumen de la música mientras habla (en vez de pausarla). */
    private fun pedirFoco() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = focusRequest ?: AudioFocusRequest
                .Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .build()
                .also { focusRequest = it }
            audioManager.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                null,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
            )
        }
    }

    private fun soltarFoco() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(null)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        tts?.stop()
        tts?.shutdown()
        tts = null
        soltarFoco()
    }

    private companion object {
        const val TAG = "UtpGuideTts"
    }
}
