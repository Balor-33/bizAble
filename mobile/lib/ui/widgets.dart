import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../app/biz_able_theme.dart';
import 'biz_icon.dart';
import '../l10n/l10n.dart';

// ---------------------------------------------------------------- Buttons --

enum BizButtonStyle { primary, secondary, ghost, danger, small }

/// The design's `.button` family: primary (teal fill), secondary (teal
/// outline), ghost (teal text), danger (red text) and small (outlined).
class BizButton extends StatelessWidget {
  const BizButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.style = BizButtonStyle.primary,
    this.icon,
    this.trailingIcon,
    this.expand = false,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final BizButtonStyle style;
  final BizIcons? icon;
  final BizIcons? trailingIcon;
  final bool expand;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (
      Color bg,
      Color fg,
      BorderSide side,
      double baseHeight,
    ) = switch (style) {
      BizButtonStyle.primary => (p.teal, Colors.white, BorderSide.none, 50.0),
      BizButtonStyle.secondary => (
        Colors.white,
        p.teal,
        BorderSide(color: p.teal, width: 1.5),
        48.0,
      ),
      BizButtonStyle.ghost => (
        Colors.transparent,
        p.teal,
        BorderSide.none,
        44.0,
      ),
      BizButtonStyle.danger => (
        Colors.transparent,
        p.error,
        BorderSide.none,
        44.0,
      ),
      BizButtonStyle.small => (
        Colors.white,
        p.teal,
        BorderSide(color: p.teal),
        44.0,
      ),
    };
    final disabled = onPressed == null;
    // Simplified: bigger buttons with bigger words.
    final height = baseHeight + (p.simple ? 10 : 0);
    final textStyle = TextStyle(
      color: fg,
      fontWeight: BizType.semibold,
      fontSize: (style == BizButtonStyle.small ? BizType.readable : BizType.body) + (p.simple ? 2 : 0),
    );
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          BizIcon(icon!, color: fg, size: p.simple ? 23 : 20),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(label, style: textStyle, textAlign: TextAlign.center),
        ),
        if (trailingIcon != null) ...[
          const SizedBox(width: 8),
          BizIcon(trailingIcon!, color: fg, size: 18),
        ],
      ],
    );
    return Semantics(
      button: true,
      enabled: !disabled,
      label: semanticLabel,
      // A label of its own hides the InkWell's tap from screen readers: this one replaces it.
      onTap: semanticLabel == null ? null : onPressed,
      excludeSemantics: semanticLabel != null,
      child: Opacity(
        opacity: disabled ? 0.5 : 1,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BizRadius.sm),
            side: side,
          ),
          elevation: style == BizButtonStyle.primary && !disabled ? 2 : 0,
          shadowColor: p.teal.withValues(alpha: 0.4),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(BizRadius.sm),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: height),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: style == BizButtonStyle.primary ? 20 : 14,
                  vertical: 6,
                ),
                child: Center(widthFactor: expand ? null : 1, child: content),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 46px square bordered icon button (`.icon-button`).
class BizIconButton extends StatelessWidget {
  const BizIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.light = false,
    this.badge = false,
    this.size = 46,
    this.bordered = true,
    this.iconTurns = 0,
  });

  final BizIcons icon;
  final String label;
  final VoidCallback? onPressed;

  /// White-on-teal variant used in the dashboard header.
  final bool light;

  /// Yellow notification dot.
  final bool badge;
  final double size;
  final bool bordered;
  final double iconTurns;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = light ? Colors.white : p.text;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: label,
        child: Material(
          color: light ? Colors.white.withValues(alpha: 0.1) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
            side: bordered
                ? BorderSide(
                    color: light
                        ? Colors.white.withValues(alpha: 0.25)
                        : p.border,
                  )
                : BorderSide.none,
          ),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(13),
            child: SizedBox.square(
              dimension: math.max(size, p.simple ? 52 : 44),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  BizIcon(icon, color: fg, turns: iconTurns),
                  if (badge)
                    Positioned(
                      right: 7,
                      top: 7,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: p.yellow,
                          shape: BoxShape.circle,
                          border: Border.all(color: p.teal, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small teal text action ("View all", "Read aloud").
class BizTextButton extends StatelessWidget {
  const BizTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.color,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final BizIcons? icon;
  final Color? color;

  /// Read by screen readers instead of [label], when the label alone is too short.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    // Nothing to do: muted, and announced as dimmed.
    final fg = onPressed == null ? context.palette.muted : (color ?? context.palette.teal);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticLabel,
      // A label of its own hides the InkWell's tap from screen readers: this one replaces it.
      onTap: semanticLabel == null ? null : onPressed,
      excludeSemantics: semanticLabel != null,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(BizRadius.sm),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: context.palette.simple ? 52 : 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  BizIcon(icon!, size: 17, color: fg),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: fg,
                      fontSize: context.palette.simple ? BizType.body : BizType.readable,
                      fontWeight: BizType.semibold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- Structure --

/// White page header with bottom border (`.page-header`).
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            this.title,
            style: TextStyle(
              fontSize: 20,
              fontWeight: BizType.semibold,
              letterSpacing: -0.3,
              color: p.text,
            ),
          ),
        ),
        // Simplified leaves out the explanation under the title.
        if (subtitle != null && !p.simple)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle!,
              style: TextStyle(color: p.muted, fontSize: BizType.readable),
            ),
          ),
      ],
    );
    final back = onBack == null
        ? null
        : BizIconButton(
            icon: BizIcons.arrow,
            iconTurns: 0.5,
            label: tr('Go back'),
            onPressed: onBack,
          );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: p.border)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Several actions on a narrow phone go under the title, so they never squeeze it.
              final below = actions.length > 1 && constraints.maxWidth < 380;
              final top = Row(
                children: [
                  if (back != null) ...[back, const SizedBox(width: 12)],
                  Expanded(child: title),
                  if (!below)
                    for (final action in actions) ...[
                      const SizedBox(width: 10),
                      action,
                    ],
                ],
              );
              if (!below) return top;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  top,
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: actions,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class SectionHeading extends StatelessWidget {
  const SectionHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 24, 2, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      letterSpacing: -0.2,
                      color: p.text,
                    ),
                  ),
                ),
                if (subtitle != null && !p.simple)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      subtitle!,
                      style: TextStyle(
                        color: p.muted,
                        fontSize: BizType.readable,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// "YOUR BUSINESS, YOUR WAY" style label.
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: TextStyle(
      color: color ?? context.palette.teal,
      fontSize: 12,
      fontWeight: BizType.heavy,
      letterSpacing: 1.2,
    ),
  );
}

/// Muted uppercase group label ("YOUR EXPERIENCE").
class GroupLabel extends StatelessWidget {
  const GroupLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(3, 22, 3, 8),
    child: Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          color: context.palette.muted,
          fontSize: BizType.readable,
          fontWeight: BizType.heavy,
          letterSpacing: 1,
        ),
      ),
    ),
  );
}

/// Rounded surface used for cards. Tappable when [onTap] is set.
class BizCard extends StatelessWidget {
  const BizCard({
    super.key,
    required this.child,
    this.color,
    this.borderColor,
    this.radius = BizRadius.md,
    this.padding = const EdgeInsets.all(14),
    this.shadow = false,
    this.onTap,
    this.borderWidth = 1,
    this.gradient,
  });

  final Widget child;
  final Color? color;
  final Color? borderColor;
  final double radius;
  final EdgeInsetsGeometry padding;
  final bool shadow;
  final VoidCallback? onTap;
  final double borderWidth;
  final Gradient? gradient;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: borderColor == Colors.transparent
          ? BorderSide.none
          : BorderSide(color: borderColor ?? p.border, width: borderWidth),
    );
    Widget body = Padding(padding: padding, child: child);
    if (onTap != null) {
      body = InkWell(onTap: onTap, customBorder: shape, child: body);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: shadow ? p.shadowSoft : null,
        gradient: gradient,
      ),
      child: Material(
        color: gradient != null ? Colors.transparent : (color ?? Colors.white),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: body,
      ),
    );
  }
}

/// An icon in its colour. Plain by default: boxes around every icon made screens busy.
/// [boxed] keeps a coloured badge behind it, for the few places that are an avatar.
class IconTile extends StatelessWidget {
  const IconTile({
    super.key,
    required this.icon,
    required this.background,
    required this.foreground,
    this.size = 38,
    this.iconSize = 22,
    this.radius = 11,
    this.turns = 0,
    this.boxed = false,
  });

  final BizIcons icon;
  final Color background;
  final Color foreground;
  final double size;
  final double iconSize;
  final double radius;
  final double turns;
  final bool boxed;

  @override
  Widget build(BuildContext context) {
    final glyph = BizIcon(icon, size: iconSize, color: foreground, turns: turns);
    if (!boxed) return glyph;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: glyph,
    );
  }
}

class LogoMark extends StatelessWidget {
  const LogoMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/images/bizable_logo.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) =>
        BizIcon(BizIcons.spark, size: size * 0.6, color: context.palette.teal),
  );
}

// --------------------------------------------------------------- Controls --

/// Grey track with a white selected pill (`.segmented`).
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    required this.label,
  });

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      label: label,
      container: true,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: p.track,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Row(
          children: [
            for (final (value, text) in options)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: _SegmentButton(
                    text: text,
                    active: value == selected,
                    onTap: () => onChanged(value),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.text,
    required this.active,
    required this.onTap,
  });

  final String text;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: active,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(BizRadius.sm),
          boxShadow: active ? p.shadowSoft : null,
          border: active && p.highContrast
              ? Border.all(color: p.teal, width: 2)
              : null,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(BizRadius.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Center(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: active ? p.teal : p.muted,
                  fontWeight: BizType.semibold,
                  fontSize: BizType.readable,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Search field plus filter button (`.search-row`).
class SearchRow extends StatelessWidget {
  const SearchRow({
    super.key,
    required this.hint,
    required this.onChanged,
    this.onFilter,
    this.filterLabel,
    this.filterActive = false,
  });

  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback? onFilter;
  final String? filterLabel;
  final bool filterActive;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Expanded(
          child: TextField(
            onChanged: onChanged,
            textInputAction: TextInputAction.search,
            style: TextStyle(color: p.text, fontSize: BizType.body),
            decoration: InputDecoration(
              hintText: hint,
              prefixIcon: Padding(
                padding: const EdgeInsets.only(left: 13, right: 8),
                child: BizIcon(BizIcons.search, color: p.muted),
              ),
              prefixIconConstraints: const BoxConstraints(minWidth: 0),
            ),
          ),
        ),
        if (onFilter != null) ...[
          const SizedBox(width: 8),
          BizIconButton(
            icon: BizIcons.filter,
            label: filterLabel ?? tr('Filter'),
            onPressed: onFilter,
            size: 48,
            badge: filterActive,
          ),
        ],
      ],
    );
  }
}

/// The design's toggle: dark slate track when off, teal when on.
class BizToggle extends StatelessWidget {
  const BizToggle({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Semantics(
      toggled: value,
      label: label,
      button: true,
      onTap: () => onChanged(!value),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(
          width: 56,
          height: 44,
          child: Center(
            child: AnimatedContainer(
              duration: duration,
              width: 52,
              height: 32,
              padding: const EdgeInsets.all(4),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              decoration: BoxDecoration(
                color: value ? p.teal : const Color(0xFF516775),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: p.border),
              ),
              child: Container(
                width: 24,
                height: 24,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Title + description on the left, a control on the right.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.liveSubtitle = false,
  });

  final String title;
  final String subtitle;
  final Widget trailing;
  final bool liveSubtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 68),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: BizType.bold,
                      fontSize: BizType.readable,
                      color: p.text,
                    ),
                  ),
                  // Simplified keeps a live value (the text size) but not explanations.
                  if (!p.simple || liveSubtitle) ...[
                    const SizedBox(height: 3),
                    Semantics(
                      liveRegion: liveSubtitle,
                      child: Text(
                        subtitle,
                        style: TextStyle(
                          color: p.muted,
                          fontSize: BizType.readable,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// White bordered list with dividers (`.settings-list`, `.menu-list`).
class GroupedList extends StatelessWidget {
  const GroupedList({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return BizCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: p.border),
            children[i],
          ],
        ],
      ),
    );
  }
}

class TextSizeRow extends StatelessWidget {
  const TextSizeRow({super.key, required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget step(BizIcons icon, String label, int delta, bool enabled) =>
        Semantics(
          button: true,
          enabled: enabled,
          label: label,
          onTap: enabled ? () => appState.changeTextSize(delta) : null,
          excludeSemantics: true,
          child: InkWell(
            onTap: enabled ? () => appState.changeTextSize(delta) : null,
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: BizIcon(
                  icon,
                  size: 18,
                  color: enabled ? p.text : p.muted.withValues(alpha: 0.5),
                ),
              ),
            ),
          ),
        );
    return SettingRow(
      title: tr('Text size'),
      subtitle: tr('{textSize}%', {'textSize': appState.textSize}),
      liveSubtitle: true,
      trailing: Container(
        decoration: ShapeDecoration(
          shape: StadiumBorder(side: BorderSide(color: p.muted)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              step(
                BizIcons.minus,
                tr('Decrease text size'),
                -10,
                appState.textSize > AppState.minTextSize,
              ),
              step(
                BizIcons.plus,
                tr('Increase text size'),
                10,
                appState.textSize < AppState.maxTextSize,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// High Contrast / Voice Assisted / Simplified / Reduced motion switches.
List<Widget> settingToggles(AppState appState) => [
  SettingRow(
    title: tr('High Contrast'),
    subtitle: Preset.contrast.description,
    trailing: BizToggle(
      value: appState.highContrast,
      onChanged: appState.setHighContrast,
      label: tr('High Contrast'),
    ),
  ),
  SettingRow(
    title: tr('Voice Assisted'),
    subtitle: Preset.voice.description,
    trailing: BizToggle(
      value: appState.voice,
      onChanged: appState.setVoice,
      label: tr('Voice Assisted'),
    ),
  ),
  SettingRow(
    title: tr('Simplified'),
    subtitle: Preset.simple.description,
    trailing: BizToggle(
      value: appState.simple,
      onChanged: appState.setSimple,
      label: tr('Simplified'),
    ),
  ),
  SettingRow(
    title: tr('Reduced motion'),
    subtitle: tr('Limit animation and movement'),
    trailing: BizToggle(
      value: appState.reduceMotion,
      onChanged: appState.setReduceMotion,
      label: tr('Reduced motion'),
    ),
  ),
];

enum PresetLayout { grid, list }

BizIcons _presetIcon(Preset preset) => switch (preset) {
  Preset.standard || Preset.contrast => BizIcons.eye,
  Preset.voice => BizIcons.speaker,
  Preset.simple => BizIcons.menu,
};

/// The four preset cards, as a 2-column grid (sheet) or a list.
class PresetOptions extends StatelessWidget {
  const PresetOptions({
    super.key,
    required this.appState,
    this.layout = PresetLayout.list,
  });

  final AppState appState;
  final PresetLayout layout;

  @override
  Widget build(BuildContext context) {
    final cards = [
      for (final preset in Preset.values)
        _PresetCard(
          preset: preset,
          selected: appState.isPresetSelected(preset),
          compact: layout == PresetLayout.grid,
          onTap: () => appState.selectPreset(preset),
        ),
    ];
    final oneColumn = layout == PresetLayout.list || appState.largeText;
    return Semantics(
      container: true,
      label: tr('Accessibility presets'),
      child: oneColumn
          ? Column(
              children: [
                for (final card in cards)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: card,
                  ),
              ],
            )
          : Column(
              children: [
                for (var i = 0; i < cards.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: cards[i]),
                          const SizedBox(width: 8),
                          Expanded(child: cards[i + 1]),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.preset,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final Preset preset;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final indicator = Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? p.teal : Colors.transparent,
        border: Border.all(color: selected ? p.teal : p.border),
      ),
      child: selected
          ? const Center(
              child: BizIcon(BizIcons.check, size: 15, color: Colors.white),
            )
          : null,
    );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          preset.title,
          style: TextStyle(
            fontWeight: BizType.bold,
            fontSize: BizType.readable,
            color: p.text,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          preset.description,
          style: TextStyle(
            color: p.muted,
            fontSize: BizType.readable,
            height: 1.3,
          ),
        ),
      ],
    );
    final iconTile = IconTile(
      icon: _presetIcon(preset),
      background: p.tealLight,
      foreground: p.teal,
      size: compact ? 34 : 42,
      radius: 12,
    );
    return Semantics(
      button: true,
      selected: selected,
      child: BizCard(
        onTap: onTap,
        radius: 14,
        color: selected ? p.selectedSurface : Colors.white,
        borderColor: selected ? p.teal : p.border,
        borderWidth: selected ? 2 : 1.5,
        padding: EdgeInsets.all(compact ? 12 : 14),
        child: compact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [iconTile, const Spacer(), indicator],
                  ),
                  const SizedBox(height: 10),
                  texts,
                ],
              )
            : Row(
                children: [
                  iconTile,
                  const SizedBox(width: 12),
                  Expanded(child: texts),
                  const SizedBox(width: 8),
                  indicator,
                ],
              ),
      ),
    );
  }
}

/// In Simplified mode, wraps secondary content in a collapsed section
/// (the design's `<details>`); otherwise shows it directly.
class SimplifiedDetails extends StatelessWidget {
  const SimplifiedDetails({
    super.key,
    required this.simple,
    required this.label,
    required this.child,
  });

  final bool simple;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!simple) return child;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: BizCard(
        padding: EdgeInsets.zero,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            title: Text(
              label,
              style: TextStyle(
                color: p.teal,
                fontWeight: BizType.semibold,
                fontSize: BizType.body,
              ),
            ),
            iconColor: p.teal,
            collapsedIconColor: p.teal,
            childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [child],
          ),
        ),
      ),
    );
  }
}
