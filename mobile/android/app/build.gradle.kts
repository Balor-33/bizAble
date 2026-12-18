import java.nio.ByteBuffer
import java.nio.ByteOrder

plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Speech to text (lib/app/speech_input.dart). IndicConformer (Kotlin, ai.onnxruntime) and
// sherpa-onnx (Whisper) both load a library named libonnxruntime.so, each built against a
// different ONNX Runtime patch release that asks for its own symbol version tag (VERS_x.y.z).
// An APK holds only one libonnxruntime.so and Android's linker rejects a mismatched tag
// ("cannot locate symbol OrtGetApiBase"). So the app ships Microsoft's runtime and retags
// sherpa-onnx's requirement to the same version; ONNX Runtime keeps its C API fixed within a
// minor release, so this is only allowed when major.minor match. Ported from the speech lab.
val onnxRuntimeVersion = "1.28.0"
val sherpaOnnxAndroidPlugins = listOf(
    "sherpa_onnx_android_arm64",
    "sherpa_onnx_android_armeabi",
    "sherpa_onnx_android_x86",
    "sherpa_onnx_android_x86_64",
)
val onnxRuntimeNative: Configuration by configurations.creating

android {
    namespace = "com.bizable.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.bizable.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    sourceSets {
        getByName("main") {
            jniLibs.srcDir(layout.buildDirectory.dir("generated/onnxruntime-jni").get().asFile)
            jniLibs.srcDir(layout.buildDirectory.dir("generated/sherpa-onnx-jni").get().asFile)
        }
    }

    packaging {
        jniLibs {
            // The app's own jniLibs (generated below) win over the plugin and AAR copies.
            pickFirsts += listOf("**/libonnxruntime.so", "**/libsherpa-onnx-c-api.so")
        }
    }

    // The speech models are already compressed; storing them as they are makes the
    // first-run copy (SpeechModels.kt) faster.
    androidResources {
        noCompress += listOf("onnx")
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// google-services.json is kept out of git. Without it the app still builds,
// with push notifications off.
googleServices {
    missingGoogleServicesStrategy =
        com.google.gms.googleservices.GoogleServicesPlugin.MissingGoogleServicesStrategy.WARN
}

dependencies {
    onnxRuntimeNative("com.microsoft.onnxruntime:onnxruntime-android:$onnxRuntimeVersion") {
        isTransitive = false
    }
    implementation("com.microsoft.onnxruntime:onnxruntime-android:$onnxRuntimeVersion")
}

val extractOnnxRuntimeNative = tasks.register<Sync>("extractOnnxRuntimeNative") {
    from({ zipTree(onnxRuntimeNative.singleFile) }) {
        include("jni/**/libonnxruntime.so")
        eachFile { relativePath = RelativePath(true, *relativePath.segments.drop(1).toTypedArray()) }
        includeEmptyDirs = false
    }
    into(layout.buildDirectory.dir("generated/onnxruntime-jni"))
}

val patchSherpaOnnxNative = tasks.register<Sync>("patchSherpaOnnxNative") {
    val found = sherpaOnnxAndroidPlugins.mapNotNull { rootProject.findProject(":$it") }
    if (found.isEmpty()) {
        throw GradleException("No sherpa_onnx_android_* plugin project found; run flutter pub get.")
    }
    found.forEach { plugin ->
        from(File(plugin.projectDir, "src/main/jniLibs")) { include("*/libsherpa-onnx-c-api.so") }
    }
    into(layout.buildDirectory.dir("generated/sherpa-onnx-jni"))
    val wanted = onnxRuntimeVersion
    inputs.property("onnxRuntimeVersion", wanted)
    doLast {
        destinationDir.walkTopDown().filter { it.isFile }.forEach { lib ->
            val from = retagOnnxRuntime(lib, wanted)
            if (from != null) logger.lifecycle("Retagged ${lib.parentFile.name}/${lib.name}: libonnxruntime.so $from -> VERS_$wanted")
        }
    }
}

tasks.named("preBuild").configure {
    dependsOn(extractOnnxRuntimeNative, patchSherpaOnnxNative)
}

/**
 * Rewrites the libonnxruntime.so entry of an ELF library's version-needs table
 * (.gnu.version_r) so it asks for VERS_<version>. Returns the old tag, or null if unchanged.
 */
fun retagOnnxRuntime(lib: File, version: String): String? {
    val bytes = lib.readBytes()
    val buf = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
    if (buf.getInt(0) != 0x464c457f || bytes[5].toInt() != 1) throw GradleException("$lib: not a little-endian ELF file")
    val is64 = bytes[4].toInt() == 2
    val shoff = if (is64) buf.getLong(0x28) else (buf.getInt(0x20).toLong() and 0xffffffffL)
    val shentsize = buf.getShort(if (is64) 0x3A else 0x2E).toInt() and 0xffff
    val shnum = buf.getShort(if (is64) 0x3C else 0x30).toInt() and 0xffff
    fun sectionBase(i: Int) = (shoff + i.toLong() * shentsize).toInt()
    fun sectionOffset(i: Int): Int {
        val base = sectionBase(i)
        return (if (is64) buf.getLong(base + 0x18) else (buf.getInt(base + 0x10).toLong() and 0xffffffffL)).toInt()
    }
    fun sectionLink(i: Int) = buf.getInt(sectionBase(i) + if (is64) 0x28 else 0x18)
    fun cString(off: Int): String {
        var end = off
        while (bytes[end].toInt() != 0) end++
        return String(bytes, off, end - off, Charsets.US_ASCII)
    }
    fun sameMinor(a: String, b: String) = a.split(".").take(2) == b.split(".").take(2)
    fun elfHash(s: String): Int {
        var h = 0L
        for (c in s) {
            h = (h shl 4) + c.code
            val g = h and 0xf0000000L
            if (g != 0L) h = h xor (g ushr 24)
            h = h and g.inv()
        }
        return h.toInt()
    }

    val wantedTag = "VERS_$version"
    var oldTag: String? = null
    for (i in 0 until shnum) {
        if (buf.getInt(sectionBase(i) + 4) != 0x6ffffffe) continue // SHT_GNU_verneed
        val strtab = sectionOffset(sectionLink(i))
        var vn = sectionOffset(i)
        while (true) {
            val count = buf.getShort(vn + 2).toInt() and 0xffff
            val file = cString(strtab + buf.getInt(vn + 4))
            var aux = vn + buf.getInt(vn + 8)
            for (a in 0 until count) {
                val nameOff = strtab + buf.getInt(aux + 8)
                val tag = cString(nameOff)
                if (file == "libonnxruntime.so" && tag.startsWith("VERS_") && tag != wantedTag) {
                    if (tag.length != wantedTag.length || !sameMinor(tag, wantedTag)) {
                        throw GradleException(
                            "$lib needs libonnxruntime.so $tag but the app ships $wantedTag. " +
                                "Pick an onnxruntime-android version with the same major.minor as sherpa-onnx."
                        )
                    }
                    val name = wantedTag.toByteArray(Charsets.US_ASCII)
                    System.arraycopy(name, 0, bytes, nameOff, name.size)
                    buf.putInt(aux, elfHash(wantedTag))
                    oldTag = tag
                }
                val nextAux = buf.getInt(aux + 12)
                if (nextAux == 0) break
                aux += nextAux
            }
            val nextVn = buf.getInt(vn + 12)
            if (nextVn == 0) break
            vn += nextVn
        }
    }
    if (oldTag != null) lib.writeBytes(bytes)
    return oldTag
}
