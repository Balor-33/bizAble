import 'dart:async';

import 'package:flutter/foundation.dart';

import '../features/assistant/speech_bridge.dart';
import 'speech_input_stub.dart' if (dart.library.ffi) 'speech_input_io.dart' as platform;

/// What the phone needs to turn speech into text on its own, and how far along it is.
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
  const Heard(this.said, this.command, {this.online = false});

  /// The transcript, as the speech model wrote it (Devanagari for Nepali).
  final String said;

  /// What the assistant reads: "दुई केजी चामल बेचें" → "2 kg chamal sold".
  final String command;

  /// Heard by ElevenLabs rather than the phone's own model.
  final bool online;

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

  /// How loud the microphone is while recording, in dBFS (0 is loudest), a few times a
  /// second. Empty where it can't be measured.
  Stream<double> levels();

  /// The recording at [path], to send to ElevenLabs.
  Future<Uint8List?> read(String path);

  /// Deletes the recording at [path].
  Future<void> discard(String path);

  /// The words in the recording at [path], in [language] ('ne' or 'en'), by the phone's
  /// own models. With [detect], the phone first tells which of the two was spoken
  /// ([language] is then only the fallback). Deletes the recording.
  Future<String> recognize(String path, String language, {bool detect = false});

  /// Saves [audio] (an MP3 of the ElevenLabs voice) where the phone can play it; its path.
  Future<String?> keepAudio(Uint8List audio);
}

/// ElevenLabs, through the BizAble server.
abstract class OnlineSpeech {
  /// The server has ElevenLabs set up.
  Future<bool> available();

  /// The words in [wav]. [language] is the app's; the owner may speak the other one, so
  /// it is worked out from the speech. [words]: the shop's product names, to hear right.
  Future<String> transcribe(Uint8List wav, String language, {List<String> words = const []});

  /// An MP3 of [text] in the ElevenLabs voice.
  Future<Uint8List> speak(String text);
}

/// Speech to text and the app's spoken questions.
///
/// ElevenLabs (Scribe for the words, its voice for the questions) is the main engine when
/// the owner has online voice on, which setup says. The phone's own models, shipped in the
/// APK (Nepali: AI4Bharat IndicConformer; English: Whisper Tiny), take over whenever it
/// can't be used: offline, the server without a key, a slow or failed answer, today's limit
/// used, or online voice off. Either way the words are worked out on the phone: only the
/// record the owner confirms (product, quantity, price, payment) is saved to the server.
class SpeechInput extends ChangeNotifier {
  SpeechInput({SpeechBackend? backend}) : _backend = backend ?? platform.createSpeechBackend() {
    if (!_backend.supported) _setup = SpeechSetup.unavailable;
  }

  final SpeechBackend _backend;

  /// Set by the app when it has a BizAble server (not in the offline demo).
  OnlineSpeech? online;

  /// Whether the owner allows online voice now (signed in, the switch on, not offline).
  bool Function() allowOnline = () => false;

  SpeechSetup _setup = SpeechSetup.unknown;
  double _progress = 0;
  String? _error;
  bool _listening = false;
  Future<void>? _preparing;
  bool? _serverHasVoice;

  // After a failure, ElevenLabs is left alone for a while, so the owner doesn't wait on it.
  DateTime _hearFailed = DateTime(0);
  DateTime _speakFailed = DateTime(0);
  static const _rest = Duration(minutes: 2);

  // The app asks the same few questions again and again: each voice file is fetched once.
  final _voiceFiles = <String, String>{};

  SpeechSetup get setup => _setup;

  /// How much of the setup is done, 0..1.
  double get progress => _progress;
  String? get error => _error;

  /// The phone's own speech to text exists here at all.
  bool get available => _setup != SpeechSetup.unavailable;

  /// The phone's own models are set up.
  bool get ready => _setup == SpeechSetup.done;
  bool get listening => _listening;

  /// ElevenLabs can be tried now.
  bool get onlineOn => online != null && _serverHasVoice != false && allowOnline();

  bool _fresh(DateTime failed) => DateTime.now().difference(failed) > _rest;

  /// Something can turn speech into text right now.
  bool get canListen => available && (ready || (onlineOn && _fresh(_hearFailed)));

  /// Asks the server whether ElevenLabs is set up. Called after sign-in.
  Future<void> checkOnline() async {
    final o = online;
    if (o == null) return;
    _serverHasVoice = await o.available();
    notifyListeners();
  }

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

  /// Starts listening. False if nothing can listen now or the microphone was refused.
  Future<bool> start() async {
    if (!canListen || _listening) return false;
    bool started;
    try {
      started = await _backend.startRecording();
    } catch (e) {
      debugPrint('The microphone could not start: $e');
      started = false;
    }
    _listening = started;
    notifyListeners();
    return started;
  }

  /// Completes when the owner has spoken and then stopped for a moment, or said nothing at
  /// all for [silence]. Never completes where loudness can't be measured.
  ///
  /// Measured against the room: a busy shop's background is louder than a quiet one's, so
  /// speech is what rises well above that, and quiet is a return to it. Any sound in
  /// between keeps listening, so a pause inside a price ("एक हजार ... पाँच सय") is not
  /// taken as the end.
  Future<void> quiet({Duration silence = const Duration(seconds: 7)}) {
    final done = Completer<void>();
    final started = DateTime.now();
    var spoke = false;
    DateTime? hush;
    double? room;
    late final StreamSubscription<double> sub;
    sub = _backend.levels().listen((db) {
      final now = DateTime.now();
      // The room's level: follows quieter sound at once, and louder sound that isn't
      // speech only slowly (a fan switched on); never the owner's voice.
      final loud = room != null && db > (room! + 12).clamp(-52.0, -20.0);
      final r = room = room == null || db < room! ? db : (loud ? room! : room! + (db - room!) * 0.03);
      if (loud) {
        spoke = true;
        hush = null;
      } else if (db < r + 6) {
        hush ??= now;
      } else {
        hush = null;
      }
      final stopped = spoke && hush != null && now.difference(hush!) > const Duration(milliseconds: 1500);
      final nothing = !spoke && now.difference(started) > silence;
      if ((stopped || nothing || !_listening) && !done.isCompleted) {
        done.complete();
        sub.cancel();
      }
    }, onError: (Object e) {
      // Loudness can't be read: wait for Done (or the time limit) instead.
      debugPrint('Microphone level unavailable: $e');
      sub.cancel();
    });
    return done.future;
  }

  /// The shop's product names, sent to ElevenLabs so it hears them right.
  List<String> Function()? words;

  /// Stops listening and works out what was said, in Nepali or English whichever the app's
  /// [language] ('ne' or 'en' is only the first guess): by
  /// ElevenLabs when online voice is on, else (or if that fails) by the phone's models.
  /// Null if nothing could be heard.
  Future<Heard?> finish(String language) async {
    if (!_listening) return null;
    _listening = false;
    notifyListeners();
    final path = await _backend.stopRecording();
    if (path == null) return null;
    if (onlineOn && _fresh(_hearFailed)) {
      try {
        final wav = await _backend.read(path);
        if (wav != null) {
          final said = (await online!.transcribe(wav, language, words: words?.call() ?? const [])).trim();
          await _backend.discard(path);
          return Heard(said, toBizAbleCommand(said), online: true);
        }
      } catch (e) {
        debugPrint('Online speech to text failed, using the phone: $e');
        _hearFailed = DateTime.now();
      }
    }
    if (!ready) {
      await _backend.discard(path);
      throw StateError('Voice input is still being set up on this phone.');
    }
    final said = (await _backend.recognize(path, language, detect: true)).trim();
    return Heard(said, toBizAbleCommand(said));
  }

  Future<void> cancel() async {
    if (!_listening) return;
    _listening = false;
    notifyListeners();
    await _backend.cancelRecording();
  }

  /// A playable file of [text] in the ElevenLabs voice, or null to use the phone's voice.
  Future<String?> voiceFile(String text) async {
    if (!onlineOn || !_fresh(_speakFailed)) return null;
    final kept = _voiceFiles[text];
    if (kept != null) return kept;
    try {
      final path = await _backend.keepAudio(await online!.speak(text));
      if (path != null) {
        if (_voiceFiles.length >= 60) _voiceFiles.remove(_voiceFiles.keys.first);
        _voiceFiles[text] = path;
      }
      return path;
    } catch (e) {
      debugPrint('Online voice failed, using the phone: $e');
      _speakFailed = DateTime.now();
      return null;
    }
  }
}
