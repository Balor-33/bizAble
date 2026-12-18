import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path_drawing/path_drawing.dart';

/// The line icons from the BizAble design, drawn from its 24x24 SVG paths
/// (stroke 1.9, round caps). Circles and rects are written as path data.
enum BizIcons {
  accessibility(
    'M10,4.5a2,2 0 1,0 4,0a2,2 0 1,0 -4,0 '
    'M5 8.5c4.5 1.6 9.5 1.6 14 0M12 7v5m0 0-4 8m4-8 4 8',
  ),
  arrow('m9 18 6-6-6-6'),
  arrowIn('M7 17 17 7M8 7h9v9'),
  arrowOut('M17 7 7 17M16 17H7V8'),
  bell('M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4'),
  box('m21 8-9 5-9-5m9 5v9M4 6l8-4 8 4v12l-8 4-8-4Z'),
  chart('M4 19V9m6 10V5m6 14v-7m4 7H2'),
  check('m5 12 4 4L19 6'),
  chevron('m6 9 6 6 6-6'),
  close('M18 6 6 18M6 6l12 12'),
  copy(
    'M11,9h7a2,2 0 0 1 2,2v7a2,2 0 0 1 -2,2h-7a2,2 0 0 1 -2,-2v-7a2,2 0 0 1 2,-2z '
    'M15 9V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h3',
  ),
  edit('M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L8 18l-4 1 1-4Z'),
  eye(
    'M2 12s3.5-6 10-6 10 6 10 6-3.5 6-10 6S2 12 2 12 '
    'M9.5,12a2.5,2.5 0 1,0 5,0a2.5,2.5 0 1,0 -5,0',
  ),
  filter('M4 5h16M7 12h10m-7 7h4'),
  home('m3 11 9-8 9 8M5 10v10h14V10M9 20v-6h6v6'),
  insights('M4 19V9m6 10V5m6 14v-7M3 6l6-3 6 4 6-5'),
  language(
    'M3,12a9,9 0 1,0 18,0a9,9 0 1,0 -18,0 '
    'M3 12h18M12 3a15 15 0 0 1 0 18M12 3a15 15 0 0 0 0 18',
  ),
  menu('M4 6h16M4 12h16M4 18h16'),
  mic(
    'M12,2h0a3,3 0 0 1 3,3v7a3,3 0 0 1 -3,3h0a3,3 0 0 1 -3,-3v-7a3,3 0 0 1 3,-3z '
    'M5 11a7 7 0 0 0 14 0M12 18v4m-4 0h8',
  ),
  minus('M5 12h14'),
  pause('M8 5v14m8-14v14'),
  play('M7 4v16l13-8Z'),
  plus('M12 5v14M5 12h14'),
  profile('M8,8a4,4 0 1,0 8,0a4,4 0 1,0 -8,0 M4 21a8 8 0 0 1 16 0'),
  search('M4,11a7,7 0 1,0 14,0a7,7 0 1,0 -14,0 m16 9-4-4'),
  send('m22 2-7 20-4-9-9-4ZM22 2 11 13'),
  settings(
    'M9,12a3,3 0 1,0 6,0a3,3 0 1,0 -6,0 '
    'M19.4 15a1.7 1.7 0 0 0 .3 1.9l.1.1-2.8 2.8-.1-.1a1.7 1.7 0 0 0-1.9-.3 '
    '1.7 1.7 0 0 0-1 1.6v.2h-4V21a1.7 1.7 0 0 0-1-1.6 1.7 1.7 0 0 0-1.9.3'
    'l-.1.1L4.2 17l.1-.1a1.7 1.7 0 0 0 .3-1.9A1.7 1.7 0 0 0 3 14H3v-4h.1'
    'a1.7 1.7 0 0 0 1.6-1 1.7 1.7 0 0 0-.3-1.9L4.2 7 7 4.2l.1.1a1.7 1.7 0 0 0 '
    '1.9.3 1.7 1.7 0 0 0 1-1.6V3h4v.1a1.7 1.7 0 0 0 1 1.6 1.7 1.7 0 0 0 '
    '1.9-.3l.1-.1L19.8 7l-.1.1a1.7 1.7 0 0 0-.3 1.9 1.7 1.7 0 0 0 1.6 1h.2v4'
    'H21a1.7 1.7 0 0 0-1.6 1Z',
  ),
  spark(
    'm12 2 1.5 5.5L19 9l-5.5 1.5L12 16l-1.5-5.5L5 9l5.5-1.5Zm7 13 .7 2.3L22 '
    '18l-2.3.7L19 21l-.7-2.3L16 18l2.3-.7Z',
  ),
  speaker('M11 5 6 9H2v6h4l5 4ZM15 9a4 4 0 0 1 0 6m3-9a8 8 0 0 1 0 12'),
  transactions('M7 7h13l-3-3m3 3-3 3M17 17H4l3 3m-3-3 3-3'),
  volume('M11 5 6 9H2v6h4l5 4ZM15 9a4 4 0 0 1 0 6');

  const BizIcons(this.svgPath);

  final String svgPath;
}

class BizIcon extends StatelessWidget {
  const BizIcon(
    this.icon, {
    super.key,
    this.size = 22,
    this.color,
    this.turns = 0,
  });

  final BizIcons icon;
  final double size;
  final Color? color;

  /// Rotation in full turns (0.5 = 180°).
  final double turns;

  static final _cache = <BizIcons, Path>{};

  @override
  Widget build(BuildContext context) {
    final resolved = color ?? IconTheme.of(context).color ?? Colors.black;
    Widget painted = CustomPaint(
      size: Size.square(size),
      painter: _IconPainter(
        _cache.putIfAbsent(icon, () => parseSvgPathData(icon.svgPath)),
        resolved,
      ),
    );
    if (turns != 0) {
      painted = Transform.rotate(angle: turns * 2 * math.pi, child: painted);
    }
    return ExcludeSemantics(
      child: SizedBox.square(dimension: size, child: painted),
    );
  }
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.path, this.color);

  final Path path;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      old.path != path || old.color != color;
}
