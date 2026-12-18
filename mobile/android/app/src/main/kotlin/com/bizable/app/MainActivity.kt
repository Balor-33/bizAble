package com.bizable.app

import android.content.ActivityNotFoundException
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.text.SpannableString
import android.text.Spanned
import android.text.style.LocaleSpan
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.bizable.app.speech.IndicConformerEngine
import com.bizable.app.speech.SpeechModels
import java.util.Locale
import java.util.concurrent.Executors

/**
 * Hosts the Flutter UI, the "bizable/speech" channel (the phone's voice, and playback of
 * the ElevenLabs voice the app fetched; see lib/app/speech.dart) and "bizable/accessibility", which reads the
 * phone's accessibility settings for the first-run setup, says announcements through
 * TalkBack in the app's language and checks the phone has a Nepali voice
 * (lib/app/phone_settings.dart), and "bizable/speech_input", the on-phone speech to text
 * (lib/app/speech_input.dart): it sets the models up during onboarding and runs the Nepali
 * model, the fallback when ElevenLabs (through the BizAble server) can't be reached.
 */
class MainActivity : FlutterActivity() {
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var channel: MethodChannel? = null
    /** Work waiting for the speech engine to start. */
    private val whenReady = mutableListOf<(TextToSpeech?) -> Unit>()
    /** Model copying and Nepali recognition, one at a time, off the main thread. */
    private val speechWork = Executors.newSingleThreadExecutor()
    private var nepali: IndicConformerEngine? = null
    /** Plays the ElevenLabs voice (an MP3 the app fetched from the BizAble server). */
    private var player: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val speech = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bizable/speech")
        channel = speech
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bizable/accessibility")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "phoneSettings" -> result.success(phoneSettings())
                    "announce" -> {
                        announce(call.argument<String>("text") ?: "", call.argument<String>("language") ?: "en")
                        result.success(null)
                    }
                    "nepaliVoice" -> withEngine { result.success(nepaliVoice(it)) }
                    "getNepaliVoice" -> withEngine { result.success(getNepaliVoice(it)) }
                    else -> result.notImplemented()
                }
            }
        val input = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bizable/speech_input")
        input.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(
                    mapOf("installed" to SpeechModels.installed(applicationContext)) + SpeechModels.paths(applicationContext)
                )
                "install" -> inBackground(result) {
                    SpeechModels.install(applicationContext) { done, total ->
                        runOnUiThread { input.invokeMethod("installProgress", mapOf("done" to done, "total" to total)) }
                    }
                    SpeechModels.paths(applicationContext)
                }
                "loadNepali" -> inBackground(result) {
                    nepali ?: IndicConformerEngine.create(applicationContext).also { nepali = it }
                    true
                }
                "recognizeNepali" -> {
                    val wav = call.argument<String>("wavPath")
                    if (wav.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENT", "A WAV file path is required.", null)
                    } else {
                        inBackground(result) {
                            val engine = nepali ?: IndicConformerEngine.create(applicationContext).also { nepali = it }
                            engine.transcribe(wav)["text"] as String
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        speech.setMethodCallHandler { call, result ->
            when (call.method) {
                "speak" -> {
                    val text = call.argument<String>("text") ?: ""
                    val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                    val language = call.argument<String>("language") ?: "en"
                    if (!ttsReady) {
                        result.error("unavailable", "Text-to-speech is not ready", null)
                    } else {
                        speak(text, rate, language)
                        result.success(null)
                    }
                }
                "play" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENT", "An audio file path is required.", null)
                    } else {
                        tts?.stop()
                        play(path, result)
                    }
                }
                "stop" -> {
                    tts?.stop()
                    stopPlayer()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** Plays [path]; "done" (or "error") goes to Dart when it ends, as for the phone's voice. */
    private fun play(path: String, result: MethodChannel.Result) {
        stopPlayer()
        val mp = MediaPlayer()
        player = mp
        try {
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            mp.setDataSource(path)
            mp.setOnCompletionListener {
                if (player === it) stopPlayer()
                channel?.invokeMethod("done", null)
            }
            mp.setOnErrorListener { it, _, _ ->
                if (player === it) stopPlayer()
                channel?.invokeMethod("error", null)
                true
            }
            mp.setOnPreparedListener { it.start() }
            mp.prepareAsync()
            result.success(null)
        } catch (e: Exception) {
            stopPlayer()
            result.error("unavailable", e.message, null)
        }
    }

    private fun stopPlayer() {
        val mp = player ?: return
        player = null
        try { mp.stop() } catch (_: IllegalStateException) {}
        mp.release()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        tts = TextToSpeech(this) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            val waiting = whenReady.toList()
            whenReady.clear()
            waiting.forEach { it(if (ttsReady) tts else null) }
            tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}

                override fun onDone(utteranceId: String?) {
                    runOnUiThread { channel?.invokeMethod("done", null) }
                }

                @Deprecated("Deprecated in Java")
                override fun onError(utteranceId: String?) {
                    runOnUiThread { channel?.invokeMethod("error", null) }
                }
            })
        }
    }

    private fun speak(text: String, rate: Float, language: String) {
        val engine = tts ?: return
        val locale = localeFor(language)
        if (engine.isLanguageAvailable(locale) >= TextToSpeech.LANG_AVAILABLE) {
            engine.language = locale
        }
        engine.setSpeechRate(rate)
        engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "bizable")
    }

    private fun <T> inBackground(result: MethodChannel.Result, work: () -> T) {
        speechWork.execute {
            try {
                val value = work()
                runOnUiThread { result.success(value) }
            } catch (e: LinkageError) {
                runOnUiThread { result.error("NATIVE_LINK_ERROR", e.message ?: e.javaClass.simpleName, null) }
            } catch (e: Exception) {
                runOnUiThread { result.error("SPEECH_ERROR", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    /** Runs [work] once the speech engine has started (null if it failed to). */
    private fun withEngine(work: (TextToSpeech?) -> Unit) {
        if (ttsReady || tts == null) work(if (ttsReady) tts else null) else whenReady.add(work)
    }

    private fun localeFor(language: String): Locale =
        if (language == "ne") Locale("ne", "NP") else Locale.ENGLISH

    /**
     * Says [text] through TalkBack, marked with the app's language so TalkBack picks
     * the Nepali voice for Nepali (Flutter's own announcements carry no language).
     */
    private fun announce(text: String, language: String) {
        if (text.isEmpty()) return
        val spoken = SpannableString(text)
        spoken.setSpan(LocaleSpan(localeFor(language)), 0, text.length, Spanned.SPAN_INCLUSIVE_INCLUSIVE)
        @Suppress("DEPRECATION")
        window.decorView.announceForAccessibility(spoken)
    }

    /**
     * Whether the phone's speech engine, the one TalkBack and read-aloud use, can say
     * Nepali: "ready", "download" (it can, once the voice is downloaded),
     * "unsupported" (this engine has no Nepali) or "unknown" (no engine).
     */
    private fun nepaliVoice(engine: TextToSpeech?): Map<String, Any?> {
        if (engine == null) return mapOf("status" to "unknown")
        val nepali = Locale("ne", "NP")
        val available = try { engine.isLanguageAvailable(nepali) } catch (e: Exception) { TextToSpeech.LANG_NOT_SUPPORTED }
        val voices = try { engine.voices?.filter { it.locale.language == "ne" } } catch (e: Exception) { null } ?: emptyList()
        val installed = voices.filter {
            TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features && !it.isNetworkConnectionRequired
        }
        val status = when {
            available == TextToSpeech.LANG_MISSING_DATA -> "download"
            available < TextToSpeech.LANG_AVAILABLE -> "unsupported"
            voices.isNotEmpty() && installed.isEmpty() -> "download"
            else -> "ready"
        }
        val engines = try { engine.engines } catch (e: Exception) { emptyList() }
        val current = engine.defaultEngine
        return mapOf(
            "status" to status,
            "engine" to (engines.firstOrNull { it.name == current }?.label ?: current),
            "googleInstalled" to engines.any { it.name == GOOGLE_TTS },
        )
    }

    /**
     * Opens the screen that fixes what [nepaliVoice] found: the engine's voice
     * download, Android's speech settings (to choose Google's engine), or Google's
     * engine in the Play Store. Returns which one opened, or "none".
     */
    private fun getNepaliVoice(engine: TextToSpeech?): String {
        val voice = nepaliVoice(engine)
        val status = voice["status"]
        val googleInstalled = voice["googleInstalled"] == true
        fun open(intent: Intent): Boolean = try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true
        } catch (e: ActivityNotFoundException) { false } catch (e: SecurityException) { false }
        val settings = Intent("com.android.settings.TTS_SETTINGS")
        return when {
            status == "download" && engine != null &&
                open(Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA).setPackage(engine.defaultEngine)) -> "install"
            status == "download" && open(settings) -> "settings"
            googleInstalled && open(settings) -> "settings"
            open(Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$GOOGLE_TTS"))) -> "store"
            open(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$GOOGLE_TTS"))) -> "store"
            else -> "none"
        }
    }

    /** TalkBack, "High contrast text" and "Remove animations", as the phone has them now. */
    private fun phoneSettings(): Map<String, Boolean> {
        val resolver = contentResolver
        val manager = getSystemService(ACCESSIBILITY_SERVICE) as? AccessibilityManager
        val highTextContrast = try {
            // Not in the public SDK constants, but readable and stable since Android 5.
            Settings.Secure.getInt(resolver, "high_text_contrast_enabled", 0) == 1
        } catch (e: Exception) {
            false
        }
        val noAnimations = try {
            Settings.Global.getFloat(resolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        } catch (e: Exception) {
            false
        }
        return mapOf(
            "screenReader" to (manager?.isTouchExplorationEnabled == true),
            "highContrast" to highTextContrast,
            "reduceMotion" to noAnimations,
        )
    }

    private companion object {
        const val GOOGLE_TTS = "com.google.android.tts"
    }

    override fun onDestroy() {
        speechWork.execute {
            nepali?.close()
            nepali = null
        }
        speechWork.shutdown()
        stopPlayer()
        tts?.shutdown()
        tts = null
        super.onDestroy()
    }
}
