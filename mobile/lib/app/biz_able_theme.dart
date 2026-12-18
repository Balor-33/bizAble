import 'package:material_ui/material_ui.dart';

/// Design tokens from the BizAble Figma Make design (bizable.css `:root`).
///
/// Widgets read colours through [BizPalette] (`context.palette`) so the
/// High Contrast preset can swap them, exactly like the design's
/// `.high-contrast` class does.
@immutable
class BizPalette extends ThemeExtension<BizPalette> {
  const BizPalette({
    required this.teal,
    required this.tealDark,
    required this.tealLight,
    required this.text,
    required this.muted,
    required this.border,
    required this.background,
    required this.highContrast,
    this.simple = false,
  });

  static const standard = BizPalette(
    teal: Color(0xFF075B63),
    tealDark: Color(0xFF04464D),
    tealLight: Color(0xFFE1F0EF),
    text: Color(0xFF172B3A),
    muted: Color(0xFF4E626F),
    border: Color(0xFFDCE4E8),
    background: Color(0xFFF8FAFC),
    highContrast: false,
  );

  static const contrast = BizPalette(
    teal: Color(0xFF003F46),
    tealDark: Color(0xFF05131C),
    tealLight: Color(0xFFE1F0EF),
    text: Color(0xFF07151D),
    muted: Color(0xFF243640),
    border: Color(0xFF51646D),
    background: Color(0xFFFFFFFF),
    highContrast: true,
  );

  final Color teal;
  final Color tealDark;
  final Color tealLight;
  final Color text;
  final Color muted;
  final Color border;
  final Color background;
  final bool highContrast;

  /// Simplified: the app is shown in black and white, buttons are bigger and
  /// secondary lines (notes, subtitles, explanations) are left out.
  final bool simple;

  BizPalette withSimple(bool simple) => BizPalette(
    teal: teal,
    tealDark: tealDark,
    tealLight: tealLight,
    text: text,
    muted: muted,
    border: border,
    background: background,
    highContrast: highContrast,
    simple: simple,
  );

  // Colours the design keeps the same in both modes.
  Color get surface => Colors.white;
  Color get blue => const Color(0xFFDCEAF7);
  Color get blueText => const Color(0xFF225D8D);
  Color get blueStrong => const Color(0xFF8EBADD);
  Color get yellow => const Color(0xFFF4C95D);
  Color get yellowLight => const Color(0xFFFFF6D7);
  Color get yellowText => const Color(0xFF795700);
  Color get success => const Color(0xFF246B45);
  Color get successLight => const Color(0xFFE4F3EA);
  Color get error => const Color(0xFFB42318);
  Color get errorLight => const Color(0xFFFEEBE8);
  Color get purple => const Color(0xFF6849A8);
  Color get purpleLight => const Color(0xFFEEE9FA);
  Color get selectedSurface => const Color(0xFFF4FBFA);
  Color get track => const Color(0xFFE8EEF1);

  List<BoxShadow> get shadowSoft => const [
    BoxShadow(color: Color(0x12172B3A), blurRadius: 12, offset: Offset(0, 3)),
  ];
  List<BoxShadow> get shadow => const [
    BoxShadow(color: Color(0x17172B3A), blurRadius: 30, offset: Offset(0, 10)),
  ];

  @override
  BizPalette copyWith() => this;

  @override
  BizPalette lerp(BizPalette? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

extension BizPaletteContext on BuildContext {
  BizPalette get palette =>
      Theme.of(this).extension<BizPalette>() ?? BizPalette.standard;
}

abstract final class BizRadius {
  static const sm = 10.0;
  static const md = 16.0;
  static const lg = 24.0;
}

abstract final class BizSpacing {
  static const page = 20.0;
  static const minTouch = 44.0;
}

/// Type scale. The design sets most secondary text to a 14px "readable"
/// size and body text to 16px; both grow with the app's text-size setting
/// through MediaQuery's text scaler.
abstract final class BizType {
  static const readable = 14.0;
  static const body = 16.0;
  static const bold = FontWeight.w700;
  static const semibold = FontWeight.w600;
  static const heavy = FontWeight.w800;
}

abstract final class BizAbleTheme {
  static ThemeData light({bool highContrast = false, bool simple = false}) {
    final p = (highContrast ? BizPalette.contrast : BizPalette.standard).withSimple(simple);
    final scheme =
        ColorScheme.fromSeed(
          seedColor: p.teal,
          brightness: Brightness.light,
        ).copyWith(
          primary: p.teal,
          onPrimary: Colors.white,
          secondary: p.yellow,
          onSecondary: p.text,
          surface: p.background,
          onSurface: p.text,
          onSurfaceVariant: p.muted,
          outline: p.border,
          error: p.error,
          onError: Colors.white,
        );

    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    return base.copyWith(
      extensions: [p],
      scaffoldBackgroundColor: p.background,
      textTheme: base.textTheme.apply(bodyColor: p.text, displayColor: p.text),
      iconTheme: IconThemeData(color: p.text),
      dividerColor: p.border,
      focusColor: p.tealDark.withValues(alpha: 0.18),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.text,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BizRadius.sm),
        ),
      ),
      // Fields are a soft fill with a clear line underneath, not boxes: the line is dark
      // enough to see (well over 3:1) and turns thick teal when the field has focus.
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.disabled) || p.highContrast
              ? p.background
              : const Color(0xFFEEF2F5),
        ),
        hintStyle: TextStyle(color: p.muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
        border: _line(p.muted, 1.5),
        enabledBorder: _line(p.highContrast ? p.text : p.muted, p.highContrast ? 2 : 1.5),
        focusedBorder: _line(p.teal, 3),
        disabledBorder: _line(p.border, 1),
        errorBorder: _line(p.error, 1.5),
        focusedErrorBorder: _line(p.error, 3),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        showDragHandle: false,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }

  static UnderlineInputBorder _line(Color color, double width) => UnderlineInputBorder(
    borderRadius: const BorderRadius.vertical(top: Radius.circular(BizRadius.sm)),
    borderSide: BorderSide(color: color, width: width),
  );
}
