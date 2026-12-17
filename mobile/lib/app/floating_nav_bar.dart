import 'dart:ui' show ImageFilter;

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
/// One highlight slides sideways to the chosen item (instantly when the
/// device asks for less motion). [featuredIndex], the assistant, sits in the
/// middle as a larger teal circle.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.featuredIndex,
  });

  /// Below this width only icons are shown.
  static const labelBreakpoint = 600.0;

  static const _barHeight = 64.0;
  static const _barHeightWithLabels = 72.0;
  static const _maxBarWidth = 640.0;

  final List<FloatingNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final int? featuredIndex;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final background = p.highContrast
        ? Colors.white
        : Colors.white.withValues(alpha: 0.9);
    final radius = BorderRadius.circular(_barHeightWithLabels / 2);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);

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
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x1F172B3A),
                        blurRadius: 24,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: radius,
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                      child: Container(
                        // Grows with large text instead of clipping labels.
                        constraints: BoxConstraints(
                          minHeight: showLabels
                              ? _barHeightWithLabels
                              : _barHeight,
                        ),
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: background,
                          borderRadius: radius,
                          border: Border.all(
                            color: p.border,
                            width: p.highContrast ? 1.5 : 1,
                          ),
                        ),
                        child: LayoutBuilder(
                          builder: (context, inner) {
                            final slot = inner.maxWidth / items.length;
                            final onFeatured = selectedIndex == featuredIndex;
                            return IntrinsicHeight(
                              child: Stack(
                                children: [
                                  // The highlight slides to the chosen item;
                                  // the featured circle shows its own.
                                  AnimatedPositioned(
                                    duration: duration,
                                    curve: Curves.easeOutCubic,
                                    left: slot * selectedIndex + 2,
                                    width: slot - 4,
                                    top: 0,
                                    bottom: 0,
                                    child: AnimatedOpacity(
                                      duration: duration,
                                      opacity: onFeatured ? 0 : 1,
                                      child: DecoratedBox(
                                        decoration: ShapeDecoration(
                                          color: p.tealLight,
                                          shape: p.highContrast
                                              ? StadiumBorder(
                                                  side: BorderSide(
                                                    color: p.teal,
                                                    width: 2,
                                                  ),
                                                )
                                              : const StadiumBorder(),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (var i = 0; i < items.length; i++)
                                        Expanded(
                                          child: i == featuredIndex
                                              ? _FeaturedButton(
                                                  item: items[i],
                                                  selected: i == selectedIndex,
                                                  showLabel: showLabels,
                                                  onTap: () => onSelected(i),
                                                )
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
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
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
    final size = showLabel ? 38.0 : 52.0;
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
          BoxShadow(
            color: Color(0x33115E59),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: BizIcon(item.icon, size: showLabel ? 19 : 24, color: Colors.white),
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
