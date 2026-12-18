import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'speech_input.dart';
import 'speech_input_stub.dart';

/// Android: the models in the APK, set up by MainActivity ("bizable/speech_input").
/// Elsewhere (iOS, desktop, tests) speech to text is not available.
SpeechBackend createSpeechBackend() => Platform.isAndroid ? AndroidSpeechBackend() : const UnsupportedSpeechBackend();

class AndroidSpeechBackend implements SpeechBackend {
  AndroidSpeechBackend() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'installProgress') return;
      final args = call.arguments as Map;
      final total = (args['total'] as num).toDouble();
      _onProgress?.call(total <= 0 ? 0 : (args['done'] as num) / total);
    });
  }

  static const _channel = MethodChannel('bizable/speech_input');
  final _recorder = AudioRecorder();
  void Function(double)? _onProgress;
  Map<String, String>? _paths;

  /// The longest recording: the Nepali model takes at most 60 seconds, and a shop
  /// sentence needs far less.
  static const maxSeconds = 30;

  @override
  bool get supported => true;

  @override
  Future<bool> installed() async {
    final status = await _channel.invokeMapMethod<String, Object?>('status');
    if (status == null) return false;
    _paths = {for (final e in status.entries) if (e.value is String) e.key: e.value! as String};
    return status['installed'] == true;
  }

  @override
  Future<void> install(void Function(double progress) progress) async {
    _onProgress = progress;
    try {
      final paths = await _channel.invokeMapMethod<String, String>('install');
      _paths = paths;
    } finally {
      _onProgress = null;
    }
  }

  @override
  Future<bool> startRecording() async {
    if (!await _recorder.hasPermission()) return false;
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/bizable_speech_${DateTime.now().millisecondsSinceEpoch}.wav';
    await _recorder.start(
      // The phone's speech-recognition microphone setting, with its noise and echo
      // reduction and level control: a shop is rarely quiet.
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
        autoGain: true,
        echoCancel: true,
        noiseSuppress: true,
        androidConfig: AndroidRecordConfig(audioSource: AndroidAudioSource.voiceRecognition),
      ),
      path: path,
    );
    return true;
  }

  @override
  Future<String?> stopRecording() => _recorder.stop();

  @override
  Future<void> cancelRecording() => _recorder.cancel();

  @override
  Stream<double> levels() =>
      _recorder.onAmplitudeChanged(const Duration(milliseconds: 150)).map((a) => a.current);

  @override
  Future<Uint8List?> read(String path) async {
    final file = File(path);
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<void> discard(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  @override
  Future<String?> keepAudio(Uint8List audio) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/bizable_voice_${DateTime.now().microsecondsSinceEpoch}.mp3');
    await file.writeAsBytes(audio, flush: true);
    return file.path;
  }

  @override
  Future<String> recognize(String path, String language, {bool detect = false}) async {
    try {
      if (detect) {
        // The owner may speak Nepali with the app in English, or the other way round:
        // Whisper (multilingual) tells which, then the model for that language is used.
        final paths = _paths ?? (await installed() ? _paths! : null);
        if (paths != null) {
          final encoder = paths['whisperEncoder']!, decoder = paths['whisperDecoder']!;
          try {
            language = _spokenAs(await Isolate.run(() => _spoken(path, encoder, decoder)), language);
          } catch (e) {
            debugPrint('Could not tell the language, using the app\'s: $e');
          }
        }
      }
      if (language == 'ne') {
        return await _channel.invokeMethod<String>('recognizeNepali', {'wavPath': path}) ?? '';
      }
      final paths = _paths ?? (await installed() ? _paths! : throw StateError('Speech models are not set up.'));
      final encoder = paths['whisperEncoder']!, decoder = paths['whisperDecoder']!, tokens = paths['whisperTokens']!;
      // Whisper runs in its own isolate, so the screen keeps moving while it works.
      return await Isolate.run(() => _whisper(path, encoder, decoder, tokens));
    } finally {
      // The recording was only needed to read it once.
      await discard(path);
    }
  }
}

/// 'en' or 'ne' for what Whisper heard as [lang]. Nepali is often heard as Hindi or
/// Marathi (the same script and many words), so those count as Nepali; anything else it
/// could not have been, and the app's [fallback] language is kept.
String _spokenAs(String lang, String fallback) {
  if (lang == 'en') return 'en';
  if (const {'ne', 'hi', 'mr', 'sa', 'bn', 'pa', 'gu', 'ur', 'bh', 'mai'}.contains(lang)) return 'ne';
  return fallback;
}

/// The language spoken in the recording at [wavPath], as Whisper's code ('en', 'ne', 'hi').
String _spoken(String wavPath, String encoder, String decoder) {
  sherpa.initBindings();
  final id = sherpa.SpokenLanguageIdentification(
    sherpa.SpokenLanguageIdentificationConfig(
      whisper: sherpa.SpokenLanguageIdentificationWhisperConfig(encoder: encoder, decoder: decoder),
      numThreads: 2,
    ),
  );
  try {
    final wave = sherpa.readWave(wavPath);
    if (wave.samples.isEmpty || wave.sampleRate <= 0) return '';
    final stream = id.createStream();
    try {
      stream.acceptWaveform(samples: wave.samples, sampleRate: wave.sampleRate);
      return id.compute(stream).lang;
    } finally {
      stream.free();
    }
  } finally {
    id.free();
  }
}

/// English speech to text with Whisper Tiny through sherpa-onnx.
String _whisper(String wavPath, String encoder, String decoder, String tokens) {
  sherpa.initBindings();
  final recognizer = sherpa.OfflineRecognizer(
    sherpa.OfflineRecognizerConfig(
      model: sherpa.OfflineModelConfig(
        whisper: sherpa.OfflineWhisperModelConfig(
          encoder: encoder,
          decoder: decoder,
          language: 'en',
          task: 'transcribe',
          tailPaddings: 1000,
        ),
        tokens: tokens,
        numThreads: 2,
        debug: false,
        provider: 'cpu',
        modelType: 'whisper',
      ),
    ),
  );
  try {
    final wave = sherpa.readWave(wavPath);
    if (wave.samples.isEmpty || wave.sampleRate <= 0) return '';
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: wave.samples, sampleRate: wave.sampleRate);
      recognizer.decode(stream);
      return recognizer.getResult(stream).text;
    } finally {
      stream.free();
    }
  } finally {
    recognizer.free();
  }
}
