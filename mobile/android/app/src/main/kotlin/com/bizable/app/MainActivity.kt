package com.bizable.app

import android.os.Bundle
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Hosts the Flutter UI, the "bizable/speech" channel used by the Voice Assisted
 * preset (see lib/app/speech.dart) and "bizable/accessibility", which reads the
 * phone's accessibility settings for the first-run setup (lib/app/phone_settings.dart).
 */
class MainActivity : FlutterActivity() {
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val speech = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bizable/speech")
        channel = speech
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bizable/accessibility")
            .setMethodCallHandler { call, result ->
                if (call.method == "phoneSettings") result.success(phoneSettings()) else result.notImplemented()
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
                "stop" -> {
                    tts?.stop()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        tts = TextToSpeech(this) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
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
        val locale = if (language == "ne") Locale("ne", "NP") else Locale.ENGLISH
        if (engine.isLanguageAvailable(locale) >= TextToSpeech.LANG_AVAILABLE) {
            engine.language = locale
        }
        engine.setSpeechRate(rate)
        engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "bizable")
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

    override fun onDestroy() {
        tts?.shutdown()
        tts = null
        super.onDestroy()
    }
}
