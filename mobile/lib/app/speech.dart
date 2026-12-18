import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'phone_settings.dart';

/// Read-aloud for the Voice Assisted preset.
///
/// Talks to the platform text-to-speech engine (Android TextToSpeech,
/// iOS AVSpeechSynthesizer) over a small method channel implemented in
/// MainActivity.kt and AppDelegate.swift, so no plugin is needed.
/// Where no engine is available (web, desktop, tests) it reports that
/// instead, and every message is also shown on screen.
class SpeechController extends ChangeNotifier {
  SpeechController({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('bizable/speech') {
    _channel.setMethodCallHandler(_onNativeEvent);
  }

  final MethodChannel _channel;

  bool _speaking = false;
  String _status = '';

  /// Completes when what is being said or played ends.
  Completer<void>? _ended;

  bool get speaking => _speaking;

  /// Message shown in the status bar when reading fails or is unavailable.
  String get status => _status;

  Future<void> speak(
    String text, {
    double rate = 1.0,
    String language = 'en',
  }) async {
    await stop();
    // With TalkBack or VoiceOver on, a second voice would talk over it: give the
    // words to the screen reader, which reads them in the person's own voice and speed.
    if (PlatformDispatcher.instance.accessibilityFeatures.accessibleNavigation) {
      await announceToScreenReader(text, language: language);
      return;
    }
    try {
      _speaking = true;
      notifyListeners();
      await _channel.invokeMethod<void>('speak', {
        'text': text,
        'rate': rate,
        'language': language,
      });
    } on MissingPluginException {
      _fail(
        'Read-aloud is unavailable on this device. All guidance is also shown as text.',
      );
    } on PlatformException {
      _fail(
        'Playback could not start. You can still read the guidance on screen.',
      );
    }
  }

  /// Says [text] in the phone's voice and waits until it has been said. Returns at once
  /// where there is no voice (the words are on screen as well).
  Future<void> speakAndWait(String text, {double rate = 1.0, String language = 'en'}) async {
    await stop();
    final ended = _ended = Completer<void>();
    try {
      _speaking = true;
      notifyListeners();
      await _channel.invokeMethod<void>('speak', {'text': text, 'rate': rate, 'language': language});
    } on MissingPluginException {
      _speaking = false;
      return;
    } on PlatformException {
      _speaking = false;
      return;
    }
    // Long enough for any question; a lost "done" never stops the conversation.
    await ended.future.timeout(Duration(milliseconds: 4000 + 120 * text.length), onTimeout: () {});
  }

  /// Plays the voice file at [path] (the ElevenLabs voice) and waits until it ends. False if
  /// it could not be played, for the caller to use the phone's voice instead.
  Future<bool> playAndWait(String path) async {
    await stop();
    final ended = _ended = Completer<void>();
    try {
      _speaking = true;
      notifyListeners();
      await _channel.invokeMethod<void>('play', {'path': path});
    } on MissingPluginException {
      _speaking = false;
      return false;
    } on PlatformException {
      _speaking = false;
      return false;
    }
    await ended.future.timeout(const Duration(seconds: 40), onTimeout: () {});
    // An "error" from the player leaves a status message.
    return _status.isEmpty;
  }

  void _end() {
    final ended = _ended;
    _ended = null;
    if (ended != null && !ended.isCompleted) ended.complete();
  }

  Future<void> stop() async {
    _end();
    final wasActive = _speaking || _status.isNotEmpty;
    _speaking = false;
    _status = '';
    if (wasActive) notifyListeners();
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Nothing to stop.
    } on PlatformException {
      // Engine already idle.
    }
  }

  void _fail(String message) {
    _speaking = false;
    _status = message;
    notifyListeners();
    _end();
  }

  Future<void> _onNativeEvent(MethodCall call) async {
    switch (call.method) {
      case 'done':
        _speaking = false;
        notifyListeners();
        _end();
      case 'error':
        _fail(
          'Playback could not start. You can still read the guidance on screen.',
        );
    }
  }
}
