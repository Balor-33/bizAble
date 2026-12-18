import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;

import '../l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/biz_icon.dart';
import 'biz_able_theme.dart';

class FloatingNavItem {
  const FloatingNavItem(this.label, this.icon);

  final String label;
  final BizIcons icon;
}

/// A rounded navigation bar that floats above the page content.
///
/// On narrow screens (phones) it shows icons only; every item still has a
/// tooltip and a screen-reader label. Wider screens also show the labels.
/// [featuredIndex], the assistant, is a larger teal circle sitting in a curved
/// hump in the middle of the bar. One highlight sits behind the chosen item and
/// follows [position] (the page, as a fraction while swiping), so it slides along
/// with the finger.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.featuredIndex,
    this.position,
  });

  /// Below this width only icons are shown.
  static const labelBreakpoint = 600.0;

  static const _barHeight = 64.0;
  static const _barHeightWithLabels = 72.0;
  static const _maxBarWidth = 640.0;

  /// How far the hump rises above the bar, and the circle that sits in it.
  static const _bump = 22.0;
  static const _featuredSize = 60.0;

  final List<FloatingNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final int? featuredIndex;

  /// Where the pages are, 0 to items.length - 1, fractional mid-swipe. Without it the
  /// highlight sits on [selectedIndex].
  final ValueListenable<double>? position;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final background = p.highContrast ? Colors.white : Colors.white.withValues(alpha: 0.92);
    final featured = featuredIndex;

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showLabels = constraints.maxWidth >= labelBreakpoint;
          return Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxBarWidth),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LayoutBuilder(
                  builder: (context, outer) {
                    // Centre of the featured slot, for the hump and the circle.
                    final slotWidth = (outer.maxWidth - 12) / items.length;
                    final hump = featured == null ? null : 6 + slotWidth * (featured + 0.5);
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: _BarBackground(
                            hump: hump,
                            bump: _bump,
                            color: background,
                            border: p.highContrast ? p.text : p.border,
                            borderWidth: p.highContrast ? 1.5 : 1,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: _bump),
                          child: Container(
                            // Grows with large text instead of clipping labels.
                            constraints: BoxConstraints(
                              minHeight: showLabels ? _barHeightWithLabels : _barHeight,
                            ),
                            padding: const EdgeInsets.all(6),
                            child: IntrinsicHeight(
                              child: Stack(
                                children: [
                                  _Highlight(
                                    count: items.length,
                                    selectedIndex: selectedIndex,
                                    featuredIndex: featured,
                                    position: position,
                                  ),
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      for (var i = 0; i < items.length; i++)
                                        Expanded(
                                          child: i == featured
                                              // The circle is drawn above, in the hump.
                                              ? const SizedBox.shrink()
                                              : _NavButton(
                                                  item: items[i],
                                                  selected: i == selectedIndex,
                                                  showLabel: showLabels,
                                                  onTap: () => onSelected(i),
                                                ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (featured != null && hump != null)
                          Positioned(
                            top: 4,
                            left: hump - slotWidth / 2,
                            width: slotWidth,
                            child: _FeaturedButton(
                              item: items[featured],
                              selected: featured == selectedIndex,
                              showLabel: showLabels,
                              size: _featuredSize,
                              onTap: () => onSelected(featured),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The bar's shape: a long rounded bar whose top edge rises in a smooth hump at [hump].
class _BarPath {
  static Path of(Size size, double? hump, double bump) {
    final top = bump;
    final height = size.height - top;
    final r = math.min(32.0, height / 2);
    final w = size.width;
    final path = Path()..moveTo(r, top);
    if (hump != null) {
      const half = 58.0;
      path
        ..lineTo(hump - half, top)
        ..cubicTo(hump - 28, top, hump - 34, 0, hump, 0)
        ..cubicTo(hump + 34, 0, hump + 28, top, hump + half, top);
    }
    path
      ..lineTo(w - r, top)
      ..arcToPoint(Offset(w, top + r), radius: Radius.circular(r))
      ..lineTo(w, size.height - r)
      ..arcToPoint(Offset(w - r, size.height), radius: Radius.circular(r))
      ..lineTo(r, size.height)
      ..arcToPoint(Offset(0, size.height - r), radius: Radius.circular(r))
      ..lineTo(0, top + r)
      ..arcToPoint(Offset(r, top), radius: Radius.circular(r))
      ..close();
    return path;
  }
}

class _BarBackground extends StatelessWidget {
  const _BarBackground({
    required this.hump,
    required this.bump,
    required this.color,
    required this.border,
    required this.borderWidth,
  });

  final double? hump;
  final double bump;
  final Color color;
  final Color border;
  final double borderWidth;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ShadowPainter(hump, bump),
    child: ClipPath(
      clipper: _BarClipper(hump, bump),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: CustomPaint(
          painter: _FillPainter(hump, bump, color, border, borderWidth),
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

class _BarClipper extends CustomClipper<Path> {
  const _BarClipper(this.hump, this.bump);

  final double? hump;
  final double bump;

  @override
  Path getClip(Size size) => _BarPath.of(size, hump, bump);

  @override
  bool shouldReclip(_BarClipper old) => old.hump != hump || old.bump != bump;
}

class _ShadowPainter extends CustomPainter {
  const _ShadowPainter(this.hump, this.bump);

  final double? hump;
  final double bump;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawShadow(_BarPath.of(size, hump, bump), const Color(0x66172B3A), 8, false);
  }

  @override
  bool shouldRepaint(_ShadowPainter old) => old.hump != hump || old.bump != bump;
}

class _FillPainter extends CustomPainter {
  const _FillPainter(this.hump, this.bump, this.color, this.border, this.borderWidth);

  final double? hump;
  final double bump;
  final Color color;
  final Color border;
  final double borderWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final path = _BarPath.of(size, hump, bump);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        // Inside the clip only half the stroke shows: double it.
        ..strokeWidth = borderWidth * 2,
    );
  }

  @override
  bool shouldRepaint(_FillPainter old) =>
      old.hump != hump || old.color != color || old.border != border || old.borderWidth != borderWidth;
}

/// The pill behind the chosen item. It follows the pages while they move, and fades
/// out over the assistant, which has its own ring.
class _Highlight extends StatelessWidget {
  const _Highlight({
    required this.count,
    required this.selectedIndex,
    required this.featuredIndex,
    required this.position,
  });

  final int count;
  final int selectedIndex;
  final int? featuredIndex;
  final ValueListenable<double>? position;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pill = DecoratedBox(
      decoration: ShapeDecoration(
        color: p.tealLight,
        shape: p.highContrast
            ? StadiumBorder(side: BorderSide(color: p.teal, width: 2))
            : const StadiumBorder(),
      ),
    );
    Widget at(double page) => LayoutBuilder(
      builder: (context, box) {
        final slot = box.maxWidth / count;
        final away = featuredIndex == null ? 1.0 : (page - featuredIndex!).abs().clamp(0.0, 1.0);
        return Stack(
          children: [
            Positioned(
              left: slot * page + 2,
              width: slot - 4,
              top: 0,
              bottom: 0,
              child: Opacity(opacity: away, child: pill),
            ),
          ],
        );
      },
    );
    final listenable = position;
    if (listenable == null) return Positioned.fill(child: at(selectedIndex.toDouble()));
    return Positioned.fill(
      child: ValueListenableBuilder<double>(
        valueListenable: listenable,
        builder: (context, page, _) => at(page),
      ),
    );
  }
}

/// Screen-reader label, tooltip and the 48px tap target every item shares.
class _NavTarget extends StatelessWidget {
  const _NavTarget({
    required this.item,
    required this.selected,
    required this.showLabel,
    required this.onTap,
    required this.child,
  });

  final FloatingNavItem item;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const shape = StadiumBorder();
    return Semantics(
      button: true,
      selected: selected,
      label: tr(item.label),
      // The InkWell's own tap is hidden by excludeSemantics: screen readers use this one.
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: tr(item.label),
        excludeFromSemantics: true,
        // Labels are already visible on wide screens.
        triggerMode: showLabel ? TooltipTriggerMode.manual : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              customBorder: shape,
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.showLabel,
    required this.onTap,
  });

  final FloatingNavItem item;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final color = selected ? p.teal : p.muted;

    final icon = AnimatedScale(
      scale: selected ? 1.08 : 1,
      duration: duration,
      curve: Curves.easeOutCubic,
      child: BizIcon(item.icon, size: 21, color: color),
    );

    return _NavTarget(
      item: item,
      selected: selected,
      showLabel: showLabel,
      onTap: onTap,
      child: showLabel
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                icon,
                const SizedBox(height: 3),
                Text(
                  tr(item.label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: color,
                    fontWeight: selected ? BizType.heavy : BizType.semibold,
                  ),
                ),
              ],
            )
          : icon,
    );
  }
}

/// The assistant: a larger teal circle in the middle of the bar, ringed when open.
class _FeaturedButton extends StatelessWidget {
  const _FeaturedButton({
    required this.item,
    required this.selected,
    required this.showLabel,
    required this.size,
    required this.onTap,
  });

  final FloatingNavItem item;
  final bool selected;
  final bool showLabel;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final circle = AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: p.teal,
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? p.yellow : Colors.transparent,
          width: 3,
        ),
        boxShadow: const [
          BoxShadow(color: Color(0x40115E59), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      alignment: Alignment.center,
      child: BizIcon(item.icon, size: 28, color: Colors.white),
    );
    return _NavTarget(
      item: item,
      selected: selected,
      showLabel: showLabel,
      onTap: onTap,
      child: showLabel
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                circle,
                const SizedBox(height: 2),
                Text(
                  tr(item.label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: p.teal,
                    fontWeight: BizType.heavy,
                  ),
                ),
              ],
            )
          : circle,
    );
  }
}
