import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';

/// The phone's own accessibility settings, read once when the app is first set up
/// so BizAble starts the way the person already uses their phone.
///
/// Flutter reports TalkBack/VoiceOver, "Remove animations" and (iOS, Android 14+)
/// higher contrast itself. On Android, MainActivity.kt also answers
/// "bizable/accessibility" with the same three, including "High contrast text",
/// which older Android versions don't pass to Flutter.
class PhoneSettings {
  const PhoneSettings({
    this.screenReader = false,
    this.highContrast = false,
    this.reduceMotion = false,
  });

  /// TalkBack or VoiceOver is on: Voice Assisted.
  final bool screenReader;

  /// High contrast text or Increase contrast: High Contrast.
  final bool highContrast;

  /// Remove animations or Reduce motion: Reduced motion.
  final bool reduceMotion;

  static const _channel = MethodChannel('bizable/accessibility');

  static Future<PhoneSettings> read() async {
    final features = PlatformDispatcher.instance.accessibilityFeatures;
    var screenReader = features.accessibleNavigation;
    var highContrast = features.highContrast;
    var reduceMotion = features.disableAnimations || features.reduceMotion;
    try {
      final native = await _channel.invokeMapMethod<String, bool>('phoneSettings');
      if (native != null) {
        screenReader |= native['screenReader'] ?? false;
        highContrast |= native['highContrast'] ?? false;
        reduceMotion |= native['reduceMotion'] ?? false;
      }
    } on MissingPluginException {
      // iOS, web and tests: Flutter's own flags are all there is.
    } on PlatformException {
      // Settings could not be read: keep Flutter's flags.
    }
    return PhoneSettings(
      screenReader: screenReader,
      highContrast: highContrast,
      reduceMotion: reduceMotion,
    );
  }
}
