import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import '../l10n/l10n.dart';
import 'app_state.dart';
import 'phone_settings.dart';
import 'speech_input.dart';

enum VoiceStep { idle, speaking, listening, paused, working }

/// One line of a spoken conversation, as it is shown: the app's question or the owner's answer.
class VoiceLine {
  const VoiceLine(this.text, {required this.fromApp});
  final String text;
  final bool fromApp;
}

/// Why listening gave nothing.
enum VoiceProblem { notReady, microphone, failed, nothingHeard }

/// What a voice form needs of a conversation: say something, ask and hear the answer, and
/// why nothing was heard. [VoiceSession] is the real one; tests script their own.
abstract class VoiceTalk {
  Future<void> say(String text);
  Future<Heard?> ask(String question);

  /// Why the last [ask] gave nothing (null: it was stopped).
  VoiceProblem? get problem;

  /// What to tell the owner about [problem].
  String explainProblem(VoiceProblem problem);
}

/// A spoken conversation: the app says something, then listens for the answer, which
/// ends when the owner taps Done, stops talking for a moment, or after [maxSeconds].
/// The owner can pause it (nothing is heard until Resume) or stop it.
class VoiceSession extends ChangeNotifier implements VoiceTalk {
  VoiceSession(this.app, {this.conversation = false});

  final AppState app;

  /// A conversation the owner started (filling Sell or a purchase): the questions are said
  /// even without Voice Assisted, and every line is kept in [log] to show.
  final bool conversation;

  /// What was said, both ways, in order.
  List<VoiceLine> get log => List.unmodifiable(_log);
  final _log = <VoiceLine>[];

  bool _paused = false;
  Completer<void>? _resume;

  VoiceStep _step = VoiceStep.idle;
  int _seconds = 0;
  VoiceProblem? _problem;
  bool _stopped = false;
  bool _disposed = false;
  Completer<void>? _doneTap;
  Timer? _tick;

  VoiceStep get step => _step;
  int get seconds => _seconds;

  /// What the app last asked, shown while it waits for the answer (not everyone hears it).
  String? get prompt => _prompt;
  String? _prompt;

  /// Why the last [listen] gave nothing.
  @override
  VoiceProblem? get problem => _problem;
  bool get active => _step != VoiceStep.idle;

  static const maxSeconds = 30;

  void _to(VoiceStep step) {
    _step = step;
    if (!_disposed) notifyListeners();
  }

  /// Says [text] and waits until it has been said.
  @override
  Future<void> say(String text) async {
    _stopped = false;
    _prompt = text;
    if (conversation) _log.add(VoiceLine(text, fromApp: true));
    _to(VoiceStep.speaking);
    // A moment after speaking, so the mic doesn't catch the end of the app's own voice.
    if (await app.talk(text, always: conversation) && !_paused) await Future<void>.delayed(const Duration(milliseconds: 350));
    if (_step == VoiceStep.speaking) _to(VoiceStep.idle);
    await _whilePaused();
  }

  /// Says [question], then listens for the answer.
  @override
  Future<Heard?> ask(String question) async {
    await say(question);
    if (_stopped) return null;
    return listen(announce: false);
  }

  bool get paused => _paused;

  /// Stops speaking or listening until [resume]; nothing said meanwhile is heard.
  void pause() {
    if (_paused || _step == VoiceStep.idle || _step == VoiceStep.working) return;
    _paused = true;
    _resume = Completer<void>();
    app.speech.stop();
    done();
    _to(VoiceStep.paused);
  }

  /// Goes on after [pause]: listens again for the answer.
  void resume() {
    if (!_paused) return;
    _paused = false;
    final r = _resume;
    if (r != null && !r.isCompleted) r.complete();
  }

  Future<void> _whilePaused() async {
    if (!_paused) return;
    _to(VoiceStep.paused);
    await _resume?.future;
  }

  /// Clears what is shown of the conversation.
  void clearLog() {
    _log.clear();
    if (!_disposed) notifyListeners();
  }

  /// Listens once. Null when nothing was heard or it was stopped; [problem] says why.
  /// [announce]: tell a screen reader user that it is listening first.
  Future<Heard?> listen({bool announce = true}) async {
    _stopped = false;
    _problem = null;
    final input = app.speechInput;
    if (!input.canListen) {
      _problem = VoiceProblem.notReady;
      input.prepare();
      return null;
    }
    await app.speech.stop();
    if (announce && app.voice && WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.accessibleNavigation) {
      // The screen reader speaks first, then the phone listens, so its voice isn't recorded.
      await announceToScreenReader(
        tr('Listening in {language}. Speak, then double-tap Done.', {'language': app.language.label}),
        language: app.language.code,
      );
      await Future<void>.delayed(const Duration(milliseconds: 2800));
      if (_stopped) return null;
    }
    while (true) {
      if (!await input.start()) {
        _problem = VoiceProblem.microphone;
        return null;
      }
      _seconds = 0;
      _to(VoiceStep.listening);
      final doneTap = _doneTap = Completer<void>();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        _seconds++;
        if (!_disposed) notifyListeners();
        if (_seconds >= maxSeconds) done();
      });
      await Future.any([doneTap.future, input.quiet()]);
      _tick?.cancel();
      if (_stopped) return null;
      if (!_paused) break;
      // Paused: what was recorded is dropped, and it listens afresh on Resume.
      await input.cancel();
      await _whilePaused();
      if (_stopped) return null;
    }
    _to(VoiceStep.working);
    Heard? heard;
    try {
      heard = await input.finish(app.language.code);
    } catch (e) {
      debugPrint('Listening failed: $e');
      _problem = VoiceProblem.failed;
    }
    if (_stopped) return null;
    _to(VoiceStep.idle);
    // The words as said, not the assistant's version: "हो" (yes) is filler to the assistant.
    if (_problem == null && (heard == null || heard.said.trim().isEmpty)) {
      _problem = VoiceProblem.nothingHeard;
      return null;
    }
    if (conversation && heard != null) _log.add(VoiceLine(heard.said, fromApp: false));
    return heard;
  }

  /// The owner tapped Done: stop listening and read what was said.
  void done() {
    final tap = _doneTap;
    if (tap != null && !tap.isCompleted) tap.complete();
  }

  /// Stops speaking and listening; the conversation ends.
  Future<void> stop() async {
    _stopped = true;
    _prompt = null;
    resume();
    _tick?.cancel();
    done();
    _to(VoiceStep.idle);
    await app.speech.stop();
    await app.speechInput.cancel();
  }

  @override
  String explainProblem(VoiceProblem problem) => explain(problem, app.speechInput);

  /// What to tell the owner about [problem].
  static String explain(VoiceProblem problem, SpeechInput input) => switch (problem) {
    VoiceProblem.notReady => input.setup == SpeechSetup.failed
        ? tr('Voice input could not be set up on this phone. Trying again now; you can type meanwhile.')
        : tr('Voice input is still being set up on this phone ({percent}%). Try again in a moment, or type.',
            {'percent': '${(input.progress * 100).floor()}'}),
    VoiceProblem.microphone =>
      tr('BizAble needs the microphone to hear you. Allow it in your phone’s settings, or type instead.'),
    VoiceProblem.failed => tr('Voice input stopped working on this phone. Please type instead.'),
    VoiceProblem.nothingHeard => tr('I didn’t catch that. Try again a little closer to the phone, or type it.'),
  };

  @override
  void dispose() {
    _disposed = true;
    _stopped = true;
    _tick?.cancel();
    done();
    resume();
    super.dispose();
  }
}
