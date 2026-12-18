import 'dart:ui' show PlatformDispatcher, TextDirection;

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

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
    final dispatcher = PlatformDispatcher.instance;
    final view = dispatcher.implicitView;
    if (dispatcher.accessibilityFeatures.accessibleNavigation && view != null) {
      await SemanticsService.sendAnnouncement(view, text, TextDirection.ltr);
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

  Future<void> stop() async {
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
  }

  Future<void> _onNativeEvent(MethodCall call) async {
    switch (call.method) {
      case 'done':
        _speaking = false;
        notifyListeners();
      case 'error':
        _fail(
          'Playback could not start. You can still read the guidance on screen.',
        );
    }
  }
}
