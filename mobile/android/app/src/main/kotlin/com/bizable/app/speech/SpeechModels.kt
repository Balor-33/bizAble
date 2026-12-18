package com.bizable.app.speech

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.FlutterInjector
import java.io.File
import java.security.DigestInputStream
import java.security.MessageDigest

/**
 * The speech models ship inside the APK (pubspec.yaml, assets/models). ONNX Runtime and
 * sherpa-onnx open models by file path, so during setup they are copied once into the
 * app's own storage. A stamp holding the app's install time marks the copy as done; an
 * app update writes new models, so it copies again.
 */
internal object SpeechModels {
    /** Each file, its size and (for the big ones) its SHA-256, checked while it is copied. */
    private val files = listOf(
        ModelFile("indicconformer-ne/model.int8.onnx", IndicConformerEngine.MODEL_BYTES, IndicConformerEngine.MODEL_SHA256),
        ModelFile("indicconformer-ne/vocab.txt", 2_811L, null),
        ModelFile("whisper/encoder.int8.onnx", 12_937_772L, "d24fb083ae3b1041fc24e97971d60e280c9342201fbb67b0ab428a8b4a51a434"),
        ModelFile("whisper/decoder.int8.onnx", 89_855_401L, "d2fece8dd42771f1df975c6c0445770d0c292bf7547c2cae04a6c0cc57540925"),
        ModelFile("whisper/tokens.txt", 866_987L, null),
    )

    private data class ModelFile(val path: String, val bytes: Long, val sha256: String?)

    fun directory(context: Context): File = File(context.filesDir, "models")

    private fun stamp(context: Context) = File(directory(context), "installed")

    private fun installTime(context: Context): String = try {
        val info = if (Build.VERSION.SDK_INT >= 33) {
            context.packageManager.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0)
        }
        "${info.lastUpdateTime}"
    } catch (e: Exception) {
        "unknown"
    }

    fun installed(context: Context): Boolean {
        val stamp = stamp(context)
        if (!stamp.isFile || runCatching { stamp.readText() }.getOrNull() != installTime(context)) return false
        return files.all { File(directory(context), it.path).length() == it.bytes }
    }

    /** Where Dart finds the Whisper files for sherpa-onnx. */
    fun paths(context: Context): Map<String, String> {
        val root = directory(context)
        return mapOf(
            "whisperEncoder" to File(root, "whisper/encoder.int8.onnx").absolutePath,
            "whisperDecoder" to File(root, "whisper/decoder.int8.onnx").absolutePath,
            "whisperTokens" to File(root, "whisper/tokens.txt").absolutePath,
        )
    }

    /**
     * Copies every model out of the APK, reporting bytes copied so far out of the total.
     * Runs off the main thread. Throws if a file is missing from the APK or does not match.
     */
    fun install(context: Context, progress: (Long, Long) -> Unit) {
        if (installed(context)) {
            val total = files.sumOf { it.bytes }
            progress(total, total)
            return
        }
        val root = directory(context)
        stamp(context).delete()
        val loader = FlutterInjector.instance().flutterLoader()
        val total = files.sumOf { it.bytes }
        var done = 0L
        var lastReport = -1L
        val buffer = ByteArray(256 * 1024)
        for (file in files) {
            val target = File(root, file.path)
            target.parentFile?.mkdirs()
            val partial = File(target.path + ".part")
            val digest = MessageDigest.getInstance("SHA-256")
            val key = loader.getLookupKeyForAsset("assets/models/${file.path}")
            try {
                DigestInputStream(context.assets.open(key), digest).use { input ->
                    partial.outputStream().use { output ->
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            output.write(buffer, 0, count)
                            done += count
                            // About every 1%, so the progress bar moves without flooding the channel.
                            if (done - lastReport > total / 100) {
                                lastReport = done
                                progress(done, total)
                            }
                        }
                    }
                }
                require(partial.length() == file.bytes) {
                    "${file.path} is ${partial.length()} bytes; expected ${file.bytes}."
                }
                file.sha256?.let { expected ->
                    val actual = digest.digest().joinToString("") { "%02x".format(it) }
                    require(actual.equals(expected, ignoreCase = true)) { "${file.path} does not match its checksum." }
                }
                target.delete()
                require(partial.renameTo(target)) { "Could not save ${file.path}." }
            } catch (e: Exception) {
                partial.delete()
                throw e
            }
        }
        stamp(context).writeText(installTime(context))
        progress(total, total)
    }
}
