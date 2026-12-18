import 'dart:ui' show PlatformDispatcher, TextDirection;

import 'package:flutter/semantics.dart';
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

/// Says [text] through TalkBack, marked with the app's [language] ('ne' or 'en') so
/// TalkBack reads Nepali with a Nepali voice. Flutter's own announcements carry no
/// language, so on Android this goes through MainActivity; elsewhere it falls back.
Future<void> announceToScreenReader(String text, {required String language}) async {
  try {
    await PhoneSettings._channel.invokeMethod<void>('announce', {'text': text, 'language': language});
    return;
  } on MissingPluginException {
    // iOS, web and tests.
  } on PlatformException {
    // Fall back to Flutter's announcement.
  }
  final view = PlatformDispatcher.instance.implicitView;
  if (view != null) await SemanticsService.sendAnnouncement(view, text, TextDirection.ltr);
}

/// Whether the phone's speech engine (the one TalkBack and read-aloud use) can say Nepali.
enum NepaliVoiceStatus {
  /// It can.
  ready,

  /// It can once the Nepali voice is downloaded.
  download,

  /// This engine has no Nepali voice; Google's speech engine has one.
  unsupported,

  /// Could not tell (not Android, or no speech engine).
  unknown,
}

class NepaliVoice {
  const NepaliVoice({this.status = NepaliVoiceStatus.unknown, this.engine = '', this.googleInstalled = false});

  final NepaliVoiceStatus status;

  /// The engine's name as Android shows it, such as "Speech Services by Google".
  final String engine;

  /// Google's speech engine is on the phone (it may not be the one chosen).
  final bool googleInstalled;

  /// Something can be done to make Nepali speech work.
  bool get needsAction => status == NepaliVoiceStatus.download || status == NepaliVoiceStatus.unsupported;

  static Future<NepaliVoice> check() async {
    try {
      final m = await PhoneSettings._channel.invokeMapMethod<String, Object?>('nepaliVoice');
      if (m == null) return const NepaliVoice();
      return NepaliVoice(
        status: NepaliVoiceStatus.values.firstWhere(
          (s) => s.name == m['status'],
          orElse: () => NepaliVoiceStatus.unknown,
        ),
        engine: (m['engine'] as String?) ?? '',
        googleInstalled: m['googleInstalled'] == true,
      );
    } on MissingPluginException {
      return const NepaliVoice();
    } on PlatformException {
      return const NepaliVoice();
    }
  }

  /// Opens the screen that fixes it: the voice download, Android's speech settings,
  /// or Google's speech engine in the Play Store. False if nothing could be opened.
  static Future<bool> get() async {
    try {
      final opened = await PhoneSettings._channel.invokeMethod<String>('getNepaliVoice');
      return opened != null && opened != 'none';
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
