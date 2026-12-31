import 'package:flutter/material.dart';
import 'package:myapp/app/theme.dart';

part 'marz_icon_paths.dart';

/// MarzNet's own icons. The shapes are drawn in brand/make_icons.py.
enum MarzIcons {
  home,
  search,
  add,
  videos,
  grid,
  tagged,
  orbit,
  bell,
  person,
  chat,
  heart,
  comment,
  share,
  bookmark,
  bag,
  music,
  photo,
  camera,
  record,
  tag,
  story,
  eye,
  people,
  bin,
  bagged,
  crop,
  adjust,
  filter,
  text,
  draw,
  sticker,
  undo,
  redo,
  compare,
  rotate,
  flip,
  close,
  sound,
  muted,
}

/// One of [MarzIcons], in the colour and size of the icons around it, with a
/// coral detail.
class MarzIcon extends StatelessWidget {
  const MarzIcon(
    this.icon, {
    super.key,
    this.on = true,
    this.size,
    this.color,
    this.shadow = false,
    this.semanticLabel,
  });

  final MarzIcons icon;

  /// Whether it has its coral detail. Off for a tab that is not open, or a
  /// post that is not liked or saved.
  final bool on;
  final double? size;

  /// The outline.
  final Color? color;

  /// A soft edge, to stand out over photos and videos.
  final bool shadow;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final ink = color ?? theme.color ?? Theme.of(context).colorScheme.onSurface;
    return Semantics(
      label: semanticLabel,
      child: CustomPaint(
        size: Size.square(size ?? theme.size ?? 24),
        painter: _MarzIconPainter(
          icon: icon,
          ink: ink.withValues(alpha: ink.a * (theme.opacity ?? 1)),
          // A faded icon, such as a disabled button's, has a faded detail.
          accent: on ? AppColors.coral.withValues(alpha: ink.a * (theme.opacity ?? 1)) : null,
          shadow: shadow,
        ),
      ),
    );
  }
}

/// Draws the MarzNet planet [side] across, from the top left.
void paintPlanet(Canvas canvas, double side) {
  canvas
    ..save()
    ..translate(side / 2, side / 2)
    ..scale(side / 800)
    ..drawCircle(Offset.zero, 400, Paint()..color = AppColors.coral);
  for (final (x, y, radius) in _craters) {
    canvas.drawCircle(Offset(x, y), radius, Paint()..color = AppColors.crater);
  }
  canvas.restore();
}

/// The MarzNet wordmark, with its arrow-shaped Z in coral.
class WordmarkPainter extends CustomPainter {
  const WordmarkPainter({required this.ink});

  /// Width over height.
  static const shape = 1880 / 390;

  /// The height of the capitals, as a share of the whole.
  static const capitals = 341 / 390;

  /// The colour of the letters.
  final Color ink;

  // The holes in the "a" and "e" are drawn as shapes inside them.
  static final _word = _MarzIconPainter._read(_letters)..fillType = PathFillType.evenOdd;
  static final _z = _MarzIconPainter._read(_arrows);

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.width / 1880, size.height / 390)
      ..drawPath(_word, Paint()..color = ink)
      ..drawPath(_z, Paint()..color = AppColors.coral);
  }

  @override
  bool shouldRepaint(WordmarkPainter old) => old.ink != ink;
}

/// Draws [icon] on a white disc [side] across, from the top left.
void paintIconSticker(Canvas canvas, MarzIcons icon, double side) {
  canvas
    ..drawCircle(Offset(side / 2, side / 2), side / 2, Paint()..color = Colors.white)
    ..save()
    ..translate(side * 0.19, side * 0.19);
  _MarzIconPainter(icon: icon, ink: const Color(0xFF141413), accent: AppColors.coral, shadow: false)
      .paint(canvas, Size.square(side * 0.62));
  canvas.restore();
}

/// How a part of an icon is coloured.
enum _Role {
  /// The outline.
  ink,

  /// Coral behind the outline. Left out when the icon is off.
  inside,

  /// A coral detail, in the outline's colour when the icon is off.
  mark,
}

class _Part {
  const _Part(this.role, this.width, this.path);

  final _Role role;

  /// The width of the line, or 0 for a filled shape.
  final double width;

  /// The same text as an SVG path, on a 24 by 24 grid.
  final String path;
}

class _MarzIconPainter extends CustomPainter {
  const _MarzIconPainter({
    required this.icon,
    required this.ink,
    required this.accent,
    required this.shadow,
  });

  final MarzIcons icon;
  final Color ink;
  final Color? accent;
  final bool shadow;

  static final Map<String, Path> _paths = {};

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    if (shadow) _draw(canvas, (_) => const Color(0x99000000), blur: 1.6);
    _draw(
      canvas,
      (role) => switch (role) {
        _Role.ink => ink,
        _Role.inside => accent,
        _Role.mark => accent ?? ink,
      },
    );
  }

  void _draw(Canvas canvas, Color? Function(_Role role) colour, {double blur = 0}) {
    for (final part in _parts[icon]!) {
      final shade = colour(part.role);
      if (shade == null) continue;
      final paint = Paint()
        ..color = shade
        ..isAntiAlias = true;
      if (part.width > 0) {
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = part.width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
      }
      if (blur > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
      canvas.drawPath(_paths.putIfAbsent(part.path, () => _read(part.path)), paint);
    }
  }

  /// Reads the few SVG commands that the icons use, all in absolute places.
  static Path _read(String text) {
    final path = Path();
    for (final step in RegExp('([MLCAZ])([^MLCAZ]*)').allMatches(text)) {
      final n = [
        for (final number in step[2]!.trim().split(' '))
          if (number.isNotEmpty) double.parse(number),
      ];
      switch (step[1]) {
        case 'M':
          path.moveTo(n[0], n[1]);
        case 'L':
          path.lineTo(n[0], n[1]);
        case 'C':
          path.cubicTo(n[0], n[1], n[2], n[3], n[4], n[5]);
        case 'A':
          path.arcToPoint(
            Offset(n[5], n[6]),
            radius: Radius.elliptical(n[0], n[1]),
            rotation: n[2],
            largeArc: n[3] == 1,
            clockwise: n[4] == 1,
          );
        case 'Z':
          path.close();
      }
    }
    return path;
  }

  @override
  bool shouldRepaint(_MarzIconPainter old) =>
      old.icon != icon || old.ink != ink || old.accent != accent || old.shadow != shadow;
}
