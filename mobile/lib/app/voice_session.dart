import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import '../l10n/l10n.dart';
import 'app_state.dart';
import 'phone_settings.dart';
import 'speech_input.dart';

enum VoiceStep { idle, speaking, listening, working }

/// Why listening gave nothing.
enum VoiceProblem { notReady, microphone, failed, nothingHeard }

/// A spoken conversation: the app says something, then listens for the answer, which
/// ends when the owner taps Done, stops talking for a moment, or after [maxSeconds].
class VoiceSession extends ChangeNotifier {
  VoiceSession(this.app);

  final AppState app;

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
  VoiceProblem? get problem => _problem;
  bool get active => _step != VoiceStep.idle;

  static const maxSeconds = 30;

  void _to(VoiceStep step) {
    _step = step;
    if (!_disposed) notifyListeners();
  }

  /// Says [text] and waits until it has been said.
  Future<void> say(String text) async {
    _stopped = false;
    _prompt = text;
    _to(VoiceStep.speaking);
    // A moment after speaking, so the mic doesn't catch the end of the app's own voice.
    if (await app.talk(text)) await Future<void>.delayed(const Duration(milliseconds: 350));
    if (_step == VoiceStep.speaking) _to(VoiceStep.idle);
  }

  /// Says [question], then listens for the answer.
  Future<Heard?> ask(String question) async {
    await say(question);
    if (_stopped) return null;
    return listen(announce: false);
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
    _tick?.cancel();
    done();
    _to(VoiceStep.idle);
    await app.speech.stop();
    await app.speechInput.cancel();
  }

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
    super.dispose();
  }
}
