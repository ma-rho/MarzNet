import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// Draws edited photos. The preview and the shared file both come from
/// [paint], so what people see is what they share.
class PhotoPainter {
  PhotoPainter._(this._program);

  static PhotoPainter? _loaded;

  static Future<PhotoPainter> load() async => _loaded ??=
      PhotoPainter._(await ui.FragmentProgram.fromAsset('shaders/photo_look.frag'));

  final ui.FragmentProgram _program;

  /// Fills [frame], from the top left, with [photo] as [edit] says.
  ///
  /// [plain] leaves out everything but the crop, to compare with.
  void paint(
    Canvas canvas,
    Size frame,
    ui.Image photo,
    PhotoEdit edit, {
    bool plain = false,
    bool overlays = true,
  }) {
    final size = Size(photo.width.toDouble(), photo.height.toDouble());
    final area = Offset.zero & frame;
    canvas
      ..save()
      ..clipRect(area)
      // Behind photos with see-through parts.
      ..drawRect(area, Paint()..color = Colors.white)
      ..save();
    final placement = edit.crop.place(size, frame)..apply(canvas, frame);
    _colour(canvas, frame, photo, size, plain ? const PhotoLook() : edit.look, placement.scale);
    canvas.restore();
    if (!plain) paintOver(canvas, frame, edit, overlays: overlays);
    canvas.restore();
  }

  /// Everything that goes on top of the picture, and nothing else.
  static void paintOver(Canvas canvas, Size frame, PhotoEdit edit, {bool overlays = true}) {
    final vignette = edit.look.of(Adjustment.vignette);
    if (vignette > 0) _vignette(canvas, Offset.zero & frame, vignette);
    if (edit.strokes.isNotEmpty) _strokes(canvas, frame, edit.strokes);
    if (!overlays) return;
    for (final overlay in edit.overlays) {
      _overlay(canvas, frame, overlay);
    }
  }

  void _colour(
    Canvas canvas,
    Size frame,
    ui.Image photo,
    Size size,
    PhotoLook look,
    double scale,
  ) {
    final area = Offset.zero & size;
    if (look.isUntouched) {
      canvas.drawImage(photo, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
      return;
    }
    final shader = _program.fragmentShader();
    var slot = 0;
    void add(double value) => shader.setFloat(slot++, value);
    add(size.width);
    add(size.height);
    look.mix.rows.forEach(add);
    add(look.of(Adjustment.highlights));
    add(look.of(Adjustment.shadows));
    add(look.of(Adjustment.sharpness));
    // The same step on a small preview as on the full photo.
    add(frame.shortestSide / 1080 / scale);
    shader.setImageSampler(0, photo, filterQuality: FilterQuality.medium);
    canvas.drawRect(area, Paint()..shader = shader);
  }

  static void _vignette(Canvas canvas, Rect area, double amount) {
    canvas.drawRect(
      area,
      Paint()
        ..shader = ui.Gradient.radial(
          area.center,
          area.size.longestSide * 0.72,
          [const Color(0x00000000), Color.fromRGBO(0, 0, 0, 0.75 * amount)],
          const [0.45, 1],
          TileMode.clamp,
          // Follows the shape of the photo.
          (Matrix4.identity()
                ..translateByDouble(area.center.dx, area.center.dy, 0, 1)
                ..scaleByDouble(
                  area.width / area.size.longestSide,
                  area.height / area.size.longestSide,
                  1,
                  1,
                )
                ..translateByDouble(-area.center.dx, -area.center.dy, 0, 1))
              .storage,
        ),
    );
  }

  static void _strokes(Canvas canvas, Size frame, List<Stroke> strokes) {
    // On a layer of its own, so the eraser only touches the drawing.
    canvas.saveLayer(Offset.zero & frame, Paint());
    for (final stroke in strokes) {
      final width = stroke.width * frame.width;
      final path = strokePath(stroke.points, frame);
      Paint pen(double width, Color colour) => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = colour;
      switch (stroke.brush) {
        case Brush.pen:
          canvas.drawPath(path, pen(width, stroke.colour));
        case Brush.marker:
          canvas.drawPath(path, pen(width * 2.4, stroke.colour.withValues(alpha: 0.45)));
        case Brush.glow:
          canvas
            ..drawPath(
              path,
              pen(width * 2.2, stroke.colour.withValues(alpha: 0.8))
                ..maskFilter = MaskFilter.blur(BlurStyle.normal, width),
            )
            ..drawPath(path, pen(width * 0.7, Colors.white));
        case Brush.eraser:
          canvas.drawPath(
            path,
            pen(width * 2.4, const Color(0xFF000000))..blendMode = BlendMode.clear,
          );
      }
    }
    canvas.restore();
  }

  /// A smooth line through [points].
  static Path strokePath(List<Offset> points, Size frame) {
    Offset at(int i) => Offset(points[i].dx * frame.width, points[i].dy * frame.height);
    final path = Path();
    if (points.isEmpty) return path;
    path.moveTo(at(0).dx, at(0).dy);
    // A dot is a line too short to see, with round ends.
    if (points.length == 1) path.lineTo(at(0).dx + 0.01, at(0).dy);
    for (var i = 1; i < points.length - 1; i++) {
      final middle = (at(i) + at(i + 1)) / 2;
      path.quadraticBezierTo(at(i).dx, at(i).dy, middle.dx, middle.dy);
    }
    if (points.length > 1) path.lineTo(at(points.length - 1).dx, at(points.length - 1).dy);
    return path;
  }

  // --- Text and stickers ---

  static TextPainter _words(TextOverlay overlay, Size frame, {Paint? outline}) {
    final filled = overlay.backing == TextBacking.solid;
    return TextPainter(
      text: TextSpan(
        text: overlay.text,
        style: TextStyle(
          fontFamily: overlay.face.family,
          fontFamilyFallback: overlay.face.fallbacks,
          fontSize: frame.width * 0.085 * overlay.scale,
          height: 1.2,
          fontWeight: FontWeight.w700,
          foreground: outline,
          color: outline != null
              ? null
              : filled
                  ? readableOn(overlay.colour)
                  : overlay.colour,
          shadows: outline != null || overlay.backing != TextBacking.none
              ? null
              : [Shadow(color: const Color(0x73000000), blurRadius: frame.width * 0.012)],
        ),
      ),
      textAlign: overlay.align,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: frame.width * 0.86 * math.max(1, overlay.scale));
  }

  /// Black or white, whichever can be read on [colour].
  static Color readableOn(Color colour) =>
      colour.computeLuminance() > 0.4 ? const Color(0xFF0F0E0E) : Colors.white;

  static double _stickerSide(StickerOverlay overlay, Size frame) =>
      frame.width * 0.2 * overlay.scale;

  /// How much room [overlay] takes before it is turned.
  static Size overlaySize(StudioOverlay overlay, Size frame) {
    switch (overlay) {
      case StickerOverlay():
        return Size.square(_stickerSide(overlay, frame));
      case TextOverlay():
        final words = _words(overlay, frame);
        final size = words.size;
        words.dispose();
        final pad = frame.width * 0.03 * overlay.scale;
        return Size(size.width + pad * 2, size.height + pad);
    }
  }

  /// The front overlay under [point], or null. A little generous, so small
  /// ones can be picked up.
  static StudioOverlay? overlayAt(Offset point, List<StudioOverlay> overlays, Size frame) {
    for (final overlay in overlays.reversed) {
      final away =
          point - Offset(overlay.at.dx * frame.width, overlay.at.dy * frame.height);
      final c = math.cos(-overlay.angle), s = math.sin(-overlay.angle);
      final x = away.dx * c - away.dy * s, y = away.dx * s + away.dy * c;
      final size = overlaySize(overlay, frame);
      if (x.abs() <= math.max(size.width / 2, 22) && y.abs() <= math.max(size.height / 2, 22)) {
        return overlay;
      }
    }
    return null;
  }

  static void _overlay(Canvas canvas, Size frame, StudioOverlay overlay) {
    canvas
      ..save()
      ..translate(overlay.at.dx * frame.width, overlay.at.dy * frame.height)
      ..rotate(overlay.angle);
    switch (overlay) {
      case TextOverlay():
        final size = overlaySize(overlay, frame);
        if (overlay.backing == TextBacking.solid) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(center: Offset.zero, width: size.width, height: size.height),
              Radius.circular(frame.width * 0.022 * overlay.scale),
            ),
            Paint()..color = overlay.colour,
          );
        }
        if (overlay.backing == TextBacking.outline) {
          final line = _words(
            overlay,
            frame,
            outline: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = frame.width * 0.014 * overlay.scale
              ..strokeJoin = StrokeJoin.round
              ..color = readableOn(overlay.colour),
          );
          line
            ..paint(canvas, Offset(-line.width / 2, -line.height / 2))
            ..dispose();
        }
        final words = _words(overlay, frame);
        words
          ..paint(canvas, Offset(-words.width / 2, -words.height / 2))
          ..dispose();
      case StickerOverlay(:final emoji, :final icon):
        final side = _stickerSide(overlay, frame);
        if (emoji != null) {
          final face = TextPainter(
            text: TextSpan(text: emoji, style: TextStyle(fontSize: side * 0.82, height: 1)),
            textDirection: TextDirection.ltr,
          )..layout();
          face
            ..paint(canvas, Offset(-face.width / 2, -face.height / 2))
            ..dispose();
        } else {
          canvas.translate(-side / 2, -side / 2);
          icon == null ? paintPlanet(canvas, side) : paintIconSticker(canvas, icon, side);
        }
    }
    canvas.restore();
  }
}

/// Reads [bytes] as a picture no longer than [longest] on either side.
Future<ui.Image> readPhoto(Uint8List bytes, {required int longest}) =>
    _read(bytes, (size) => longest / size.longestSide);

Future<ui.Image> _read(Uint8List bytes, double Function(Size size) shrink) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final by = shrink(Size(width.toDouble(), height.toDouble()));
      return by >= 1
          ? const ui.TargetImageSize()
          : ui.TargetImageSize(
              width: math.max(1, (width * by).round()),
              height: math.max(1, (height * by).round()),
            );
    },
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// The finished photo, ready for the usual compression.
///
/// It is drawn from the original at the size it is shared, so it is resized
/// once and compressed once, and never enlarged.
Future<Uint8List> finishPhoto(Uint8List original, PhotoEdit edit) async {
  final painter = await PhotoPainter.load();
  final shared = PhotoSize.post.shortSide.toDouble();
  final photo = await _read(original, (size) {
    final kept = edit.crop.pixels(size).shortestSide;
    // Very large photos are held to a size that any phone has memory for.
    return math.min(shared / kept, 6000 / size.longestSide);
  });
  try {
    final kept = edit.crop.pixels(Size(photo.width.toDouble(), photo.height.toDouble()));
    final size = Size(
      math.max(1, kept.width.roundToDouble()),
      math.max(1, kept.height.roundToDouble()),
    );
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), size, photo, edit);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.toInt(), size.height.toInt());
    picture.dispose();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const PhotoException();
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    photo.dispose();
  }
}
