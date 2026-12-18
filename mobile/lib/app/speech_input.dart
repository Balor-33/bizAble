import 'package:flutter/foundation.dart';

import '../features/assistant/speech_bridge.dart';
import 'speech_input_stub.dart' if (dart.library.ffi) 'speech_input_io.dart' as platform;

/// What the phone needs to turn speech into text, and how far along it is.
enum SpeechSetup {
  /// This device can't do it (web, iOS, desktop, tests).
  unavailable,

  /// Not checked yet.
  unknown,

  /// The models are being copied out of the app, during onboarding.
  running,

  /// Ready to listen.
  done,

  /// Setting up failed; [SpeechInput.error] says why.
  failed,
}

/// What was heard: the words as said, and the same sentence rewritten for the assistant
/// (numbers as digits, Nepali shop words as the words it matches).
class Heard {
  const Heard(this.said, this.command);

  /// The transcript, as the speech model wrote it (Devanagari for Nepali).
  final String said;

  /// What the assistant reads: "दुई केजी चामल बेचें" → "2 kg chamal sold".
  final String command;

  bool get isEmpty => command.trim().isEmpty;
}

/// The platform side of speech to text, swapped for a fake in tests.
abstract class SpeechBackend {
  /// False where speech to text can't run at all.
  bool get supported;

  /// Whether the models are already set up on this phone.
  Future<bool> installed();

  /// Copies the models out of the app; [progress] gets 0..1.
  Future<void> install(void Function(double progress) progress);

  /// Starts recording; false if the microphone was refused.
  Future<bool> startRecording();

  /// Stops recording and returns the recording's path, or null.
  Future<String?> stopRecording();

  Future<void> cancelRecording();

  /// The words in the recording at [path], in [language] ('ne' or 'en').
  Future<String> recognize(String path, String language);
}

/// Speech to text that runs entirely on the phone: Nepali with AI4Bharat IndicConformer,
/// English with Whisper Tiny, both shipped inside the APK. No sound and no transcript
/// leave the phone: the assistant reads the words here, and only the record the owner
/// confirms (product, quantity, price, payment) is sent to the BizAble server.
class SpeechInput extends ChangeNotifier {
  SpeechInput({SpeechBackend? backend}) : _backend = backend ?? platform.createSpeechBackend() {
    if (!_backend.supported) _setup = SpeechSetup.unavailable;
  }

  final SpeechBackend _backend;

  SpeechSetup _setup = SpeechSetup.unknown;
  double _progress = 0;
  String? _error;
  bool _listening = false;
  Future<void>? _preparing;

  SpeechSetup get setup => _setup;

  /// How much of the setup is done, 0..1.
  double get progress => _progress;
  String? get error => _error;

  /// The phone can do speech to text at all.
  bool get available => _setup != SpeechSetup.unavailable;

  /// Set up and able to listen now.
  bool get ready => _setup == SpeechSetup.done;
  bool get listening => _listening;

  /// Sets the models up if they aren't yet. Called during onboarding (and when an
  /// updated app opens), never in the middle of the owner's work. Safe to call often.
  Future<void> prepare() {
    if (_setup == SpeechSetup.unavailable || _setup == SpeechSetup.done) return Future.value();
    return _preparing ??= _prepare().whenComplete(() => _preparing = null);
  }

  Future<void> _prepare() async {
    try {
      if (await _backend.installed()) {
        _setup = SpeechSetup.done;
        _progress = 1;
        notifyListeners();
        return;
      }
      _setup = SpeechSetup.running;
      _error = null;
      notifyListeners();
      var shown = 0.0;
      await _backend.install((value) {
        _progress = value;
        // Every 2%, so the screen isn't rebuilt for each chunk copied.
        if (value - shown >= 0.02 || value >= 1) {
          shown = value;
          notifyListeners();
        }
      });
      _setup = SpeechSetup.done;
      _progress = 1;
    } catch (e) {
      _setup = SpeechSetup.failed;
      _error = '$e';
    }
    notifyListeners();
  }

  /// Starts listening. False if not ready or the microphone was refused.
  Future<bool> start() async {
    if (!ready || _listening) return false;
    final started = await _backend.startRecording();
    _listening = started;
    notifyListeners();
    return started;
  }

  /// Stops listening and works out what was said, in [language] ('ne' or 'en').
  /// Null if nothing could be heard.
  Future<Heard?> finish(String language) async {
    if (!_listening) return null;
    _listening = false;
    notifyListeners();
    final path = await _backend.stopRecording();
    if (path == null) return null;
    final said = (await _backend.recognize(path, language)).trim();
    return Heard(said, toBizAbleCommand(said));
  }

  Future<void> cancel() async {
    if (!_listening) return;
    _listening = false;
    notifyListeners();
    await _backend.cancelRecording();
  }
}
