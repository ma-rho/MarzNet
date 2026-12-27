import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:myapp/services/post_service.dart' show ChosenFile;
import 'package:myapp/widgets/marz_icon.dart';

/// Everything done to a photo in MarzNet Studio.
///
/// It is a list of instructions, kept apart from the photo. The original is
/// never changed, so any part can be undone or edited again until it is shared.
class PhotoEdit {
  const PhotoEdit({
    this.crop = const PhotoCrop(),
    this.look = const PhotoLook(),
    this.strokes = const [],
    this.overlays = const [],
  });

  final PhotoCrop crop;
  final PhotoLook look;

  /// Drawing, under the text and stickers.
  final List<Stroke> strokes;

  /// Text and stickers, with the front one last.
  final List<StudioOverlay> overlays;

  /// Nothing to do, so the file can be shared exactly as it came.
  bool get isUntouched =>
      crop.isUntouched && look.isUntouched && strokes.isEmpty && overlays.isEmpty;

  PhotoEdit copyWith({
    PhotoCrop? crop,
    PhotoLook? look,
    List<Stroke>? strokes,
    List<StudioOverlay>? overlays,
  }) =>
      PhotoEdit(
        crop: crop ?? this.crop,
        look: look ?? this.look,
        strokes: strokes ?? this.strokes,
        overlays: overlays ?? this.overlays,
      );

  StudioOverlay? overlay(int? id) {
    for (final overlay in overlays) {
      if (overlay.id == id) return overlay;
    }
    return null;
  }

  /// Swaps in [changed] for the one with the same ID.
  PhotoEdit withOverlay(StudioOverlay changed) => copyWith(
        overlays: [for (final o in overlays) o.id == changed.id ? changed : o],
      );

  PhotoEdit withoutOverlay(int id) =>
      copyWith(overlays: [for (final o in overlays) if (o.id != id) o]);

  /// Adds [overlay], or moves it, to the front.
  PhotoEdit inFront(StudioOverlay overlay) =>
      copyWith(overlays: [for (final o in overlays) if (o.id != overlay.id) o, overlay]);
}

/// A photo on its way to being shared: the original, what was done to it and
/// the finished picture.
class StudioPhoto {
  const StudioPhoto({
    required this.name,
    required this.original,
    this.edit = const PhotoEdit(),
    this.finished,
  });

  final String name;
  final Uint8List original;
  final PhotoEdit edit;

  /// Null while there is nothing to do to the original.
  final Uint8List? finished;

  /// Editing would stop a GIF moving.
  bool get canEdit => !name.toLowerCase().endsWith('.gif');

  /// What gets uploaded.
  ChosenFile get file => finished == null
      ? (name: name, bytes: original)
      // Named as a photo, so uploading compresses it once, as a JPEG.
      : (name: '${name.replaceFirst(RegExp(r'\.\w+$'), '')}.jpg', bytes: finished!);
}

// --- Cropping ---------------------------------------------------------------

enum CropShape {
  original('Original', null),
  square('1:1', 1),
  portrait('4:5', 4 / 5),
  wide('16:9', 16 / 9),
  tall('9:16', 9 / 16);

  const CropShape(this.label, this.ratio);

  final String label;

  /// Width over height, or null for the photo's own.
  final double? ratio;
}

/// Which part of a photo is kept, and which way up.
class PhotoCrop {
  const PhotoCrop({
    this.shape = CropShape.original,
    this.quarterTurns = 0,
    this.flipped = false,
    this.straighten = 0,
    this.zoom = 1,
    this.centre = const Offset(0.5, 0.5),
  });

  static const largestZoom = 6.0;

  final CropShape shape;

  /// Clockwise, 0 to 3.
  final int quarterTurns;

  /// Mirrored left to right, as seen.
  final bool flipped;

  /// A small turn to level it, in radians.
  final double straighten;

  /// 1 is as much of the photo as fits.
  final double zoom;

  /// The middle of the kept part, as a share of the photo's own size.
  final Offset centre;

  bool get isUntouched =>
      shape == CropShape.original &&
      quarterTurns == 0 &&
      !flipped &&
      straighten == 0 &&
      zoom == 1 &&
      centre == const Offset(0.5, 0.5);

  double get angle => quarterTurns * math.pi / 2 + straighten;

  PhotoCrop copyWith({
    CropShape? shape,
    int? quarterTurns,
    bool? flipped,
    double? straighten,
    double? zoom,
    Offset? centre,
  }) =>
      PhotoCrop(
        shape: shape ?? this.shape,
        quarterTurns: (quarterTurns ?? this.quarterTurns) % 4,
        flipped: flipped ?? this.flipped,
        straighten: straighten ?? this.straighten,
        zoom: zoom ?? this.zoom,
        centre: centre ?? this.centre,
      );

  /// The finished shape, width over height.
  double aspect(Size photo) =>
      shape.ratio ?? (quarterTurns.isOdd ? photo.height / photo.width : photo.width / photo.height);

  /// How large a pixel of the photo is, when the finished height is 1.
  double _scale(Size photo) {
    final a = aspect(photo);
    final c = math.cos(angle).abs(), s = math.sin(angle).abs();
    // The smallest that leaves no empty corners, however it is turned.
    return zoom * math.max((a * c + s) / photo.width, (a * s + c) / photo.height);
  }

  /// The size of the kept part, in the photo's pixels.
  Size pixels(Size photo) {
    final scale = _scale(photo);
    return Size(aspect(photo) / scale, 1 / scale);
  }

  /// Keeps the whole frame inside the photo.
  PhotoCrop settled(Size photo) {
    final a = aspect(photo), scale = _scale(photo);
    final c = math.cos(angle).abs(), s = math.sin(angle).abs();
    double keep(double at, double half) => half >= 0.5 ? 0.5 : at.clamp(half, 1 - half);
    return copyWith(
      centre: Offset(
        keep(centre.dx, (a * c + s) / 2 / scale / photo.width),
        keep(centre.dy, (a * s + c) / 2 / scale / photo.height),
      ),
    );
  }

  /// Where the photo goes in a [frame] of the finished shape.
  CropPlacement place(Size photo, Size frame) => CropPlacement(
        scale: _scale(photo) * frame.height,
        angle: angle,
        flipped: flipped,
        centre: Offset(centre.dx * photo.width, centre.dy * photo.height),
      );

  /// Moves the photo by [delta] and zooms it by [zoomBy], as seen in [frame].
  PhotoCrop moved(Offset delta, double zoomBy, Size photo, Size frame) {
    final now = place(photo, frame);
    final seen = Offset(flipped ? -delta.dx : delta.dx, delta.dy);
    final c = math.cos(-angle), s = math.sin(-angle);
    final along = Offset(seen.dx * c - seen.dy * s, seen.dx * s + seen.dy * c) / now.scale;
    return copyWith(
      zoom: (zoom * zoomBy).clamp(1.0, largestZoom),
      centre: centre - Offset(along.dx / photo.width, along.dy / photo.height),
    ).settled(photo);
  }
}

class CropPlacement {
  const CropPlacement({
    required this.scale,
    required this.angle,
    required this.flipped,
    required this.centre,
  });

  final double scale;
  final double angle;
  final bool flipped;

  /// The pixel of the photo that sits in the middle of the frame.
  final Offset centre;

  /// The same as [apply], for a widget the size of the photo.
  Matrix4 matrix(Size frame) => Matrix4.identity()
    ..translateByDouble(frame.width / 2, frame.height / 2, 0, 1)
    ..scaleByDouble(flipped ? -1 : 1, 1, 1, 1)
    ..rotateZ(angle)
    ..scaleByDouble(scale, scale, 1, 1)
    ..translateByDouble(-centre.dx, -centre.dy, 0, 1);

  /// Makes [canvas] measure in the photo's pixels.
  void apply(Canvas canvas, Size frame) {
    canvas
      ..translate(frame.width / 2, frame.height / 2)
      ..scale(flipped ? -1 : 1, 1)
      ..rotate(angle)
      ..scale(scale)
      ..translate(-centre.dx, -centre.dy);
  }
}

// --- Colour -----------------------------------------------------------------

enum Adjustment {
  brightness('Brightness'),
  contrast('Contrast'),
  saturation('Saturation'),
  warmth('Warmth'),
  highlights('Highlights'),
  shadows('Shadows'),
  sharpness('Sharpness', 0),
  vignette('Vignette', 0),
  fade('Fade', 0);

  const Adjustment(this.label, [this.least = -1]);

  final String label;

  /// -1 for something that goes both ways, 0 for something that only adds.
  final double least;
}

/// How colours are mixed: three rows of red, green, blue and an amount to add.
class ColourMix {
  const ColourMix(this.rows);

  static const none = ColourMix([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]);

  final List<double> rows;

  /// In the form Flutter and video tools use, which adds amounts out of 255.
  List<double> get matrix => [
        for (var row = 0; row < 3; row++) ...[
          rows[row * 4], rows[row * 4 + 1], rows[row * 4 + 2], 0, rows[row * 4 + 3] * 255, //
        ],
        0, 0, 0, 1, 0,
      ];

  /// This, then [next].
  ColourMix then(ColourMix next) {
    final a = rows, b = next.rows;
    return ColourMix([
      for (var row = 0; row < 3; row++)
        for (var column = 0; column < 4; column++)
          b[row * 4] * a[column] +
              b[row * 4 + 1] * a[4 + column] +
              b[row * 4 + 2] * a[8 + column] +
              (column == 3 ? b[row * 4 + 3] : 0),
    ]);
  }

  /// Part of the way from no change to this.
  ColourMix faded(double amount) => ColourMix([
        for (var i = 0; i < 12; i++) none.rows[i] + (rows[i] - none.rows[i]) * amount,
      ]);

  static ColourMix scaled(double r, double g, double b, [double add = 0]) =>
      ColourMix([r, 0, 0, add, 0, g, 0, add, 0, 0, b, add]);

  static ColourMix brightness(double v) => scaled(1 + 0.25 * v, 1 + 0.25 * v, 1 + 0.25 * v, 0.14 * v);

  static ColourMix contrast(double v) {
    final by = 1 + (v > 0 ? 0.8 : 0.55) * v;
    return scaled(by, by, by, 0.5 * (1 - by));
  }

  static ColourMix saturation(double v) {
    final by = 1 + v;
    const r = 0.2126, g = 0.7152, b = 0.0722;
    final q = 1 - by;
    return ColourMix([
      r * q + by, g * q, b * q, 0, //
      r * q, g * q + by, b * q, 0, //
      r * q, g * q, b * q + by, 0,
    ]);
  }

  static ColourMix warmth(double v) => scaled(1 + 0.14 * v, 1 + 0.02 * v, 1 - 0.16 * v);

  /// Lifts the blacks and softens the whites, like an old print.
  static ColourMix fade(double v) => scaled(1 - 0.3 * v, 1 - 0.3 * v, 1 - 0.3 * v, 0.17 * v);

  /// Leans everything towards [colour].
  static ColourMix tint(Color colour, double v) => ColourMix([
        1 - v, 0, 0, colour.r * v, //
        0, 1 - v, 0, colour.g * v, //
        0, 0, 1 - v, colour.b * v,
      ]);
}

/// MarzNet's own filters, named after places on and around Mars.
enum PhotoFilter {
  none('None'),
  dust('Dust'),
  rust('Rust'),
  dawn('Dawn'),
  olympus('Olympus'),
  polar('Polar'),
  vallis('Vallis'),
  eclipse('Eclipse'),
  phobos('Phobos'),
  deimos('Deimos');

  const PhotoFilter(this.label);

  final String label;

  ColourMix get mix => switch (this) {
        none => ColourMix.none,
        dust => ColourMix.fade(0.6)
            .then(ColourMix.warmth(0.5))
            .then(ColourMix.saturation(-0.25)),
        rust => ColourMix.contrast(0.18)
            .then(ColourMix.warmth(0.8))
            .then(ColourMix.tint(const Color(0xFFFC5343), 0.08)),
        dawn => ColourMix.brightness(0.25)
            .then(ColourMix.tint(const Color(0xFFFFB59E), 0.14))
            .then(ColourMix.saturation(0.1)),
        olympus => ColourMix.contrast(0.35).then(ColourMix.saturation(0.3)),
        polar => ColourMix.warmth(-0.7)
            .then(ColourMix.brightness(0.15))
            .then(ColourMix.saturation(-0.1)),
        vallis => ColourMix.tint(const Color(0xFF0E4F47), 0.12)
            .then(ColourMix.contrast(0.25))
            .then(ColourMix.warmth(0.2)),
        eclipse => ColourMix.brightness(-0.25)
            .then(ColourMix.contrast(0.3))
            .then(ColourMix.saturation(-0.35)),
        phobos => ColourMix.saturation(-1).then(ColourMix.contrast(0.2)),
        deimos => ColourMix.saturation(-1)
            .then(ColourMix.fade(0.5))
            .then(ColourMix.tint(const Color(0xFF6B4A3A), 0.12)),
      };
}

class PhotoLook {
  const PhotoLook({
    this.amounts = const {},
    this.filter = PhotoFilter.none,
    this.intensity = 1,
  });

  final Map<Adjustment, double> amounts;
  final PhotoFilter filter;

  /// How strong the filter is, from 0 to 1.
  final double intensity;

  double of(Adjustment kind) => amounts[kind] ?? 0;

  bool get isUntouched =>
      (filter == PhotoFilter.none || intensity == 0) && amounts.values.every((v) => v == 0);

  PhotoLook adjusted(Adjustment kind, double amount) => PhotoLook(
        amounts: {...amounts, kind: amount.clamp(kind.least, 1).toDouble()},
        filter: filter,
        intensity: intensity,
      );

  PhotoLook filtered(PhotoFilter filter, {double intensity = 1}) =>
      PhotoLook(amounts: amounts, filter: filter, intensity: intensity.clamp(0, 1).toDouble());

  /// Every colour change as one. Highlights, shadows, sharpness and vignette
  /// depend on more than a pixel's colour, so they are drawn separately.
  ColourMix get mix => ColourMix.brightness(of(Adjustment.brightness))
      .then(ColourMix.contrast(of(Adjustment.contrast)))
      .then(ColourMix.saturation(of(Adjustment.saturation)))
      .then(ColourMix.warmth(of(Adjustment.warmth)))
      .then(filter.mix.faded(intensity))
      .then(ColourMix.fade(of(Adjustment.fade)));
}

// --- Drawing ----------------------------------------------------------------

enum Brush {
  pen('Pen'),
  marker('Marker'),
  glow('Glow'),
  eraser('Eraser');

  const Brush(this.label);

  final String label;
}

class Stroke {
  const Stroke({
    required this.brush,
    required this.colour,
    required this.width,
    required this.points,
  });

  final Brush brush;
  final Color colour;

  /// As a share of the finished width, like the points.
  final double width;

  /// As shares of the finished width and height.
  final List<Offset> points;

  Stroke through(Offset point) =>
      Stroke(brush: brush, colour: colour, width: width, points: [...points, point]);
}

// --- Text and stickers ------------------------------------------------------

/// Something placed on top, which can be moved, resized and turned.
sealed class StudioOverlay {
  const StudioOverlay({
    required this.id,
    this.at = const Offset(0.5, 0.5),
    this.scale = 1,
    this.angle = 0,
  });

  final int id;

  /// The middle, as shares of the finished width and height.
  final Offset at;
  final double scale;
  final double angle;

  StudioOverlay placed({Offset? at, double? scale, double? angle});
}

enum TextFace {
  /// The phone's own font.
  clean('Clean', null, []),
  marz('Marz', 'Bricolage Grotesque', []),
  classic('Classic', 'Georgia', ['serif']),
  typewriter('Type', 'Courier New', ['monospace']),
  hand('Hand', 'Marker Felt', ['casual', 'cursive']);

  const TextFace(this.label, this.family, this.fallbacks);

  final String label;
  final String? family;
  final List<String> fallbacks;
}

enum TextBacking {
  none('Plain'),
  solid('Filled'),
  outline('Outline');

  const TextBacking(this.label);

  final String label;
}

class TextOverlay extends StudioOverlay {
  const TextOverlay({
    required super.id,
    required this.text,
    this.face = TextFace.marz,
    this.colour = const Color(0xFFFFFFFF),
    this.align = TextAlign.center,
    this.backing = TextBacking.none,
    super.at,
    super.scale,
    super.angle,
  });

  final String text;
  final TextFace face;
  final Color colour;
  final TextAlign align;
  final TextBacking backing;

  TextOverlay copyWith({
    String? text,
    TextFace? face,
    Color? colour,
    TextAlign? align,
    TextBacking? backing,
    Offset? at,
    double? scale,
    double? angle,
  }) =>
      TextOverlay(
        id: id,
        text: text ?? this.text,
        face: face ?? this.face,
        colour: colour ?? this.colour,
        align: align ?? this.align,
        backing: backing ?? this.backing,
        at: at ?? this.at,
        scale: scale ?? this.scale,
        angle: angle ?? this.angle,
      );

  @override
  TextOverlay placed({Offset? at, double? scale, double? angle}) =>
      copyWith(at: at, scale: scale, angle: angle);
}

class StickerOverlay extends StudioOverlay {
  /// One of [emoji] and [icon], or neither for the MarzNet planet.
  const StickerOverlay({
    required super.id,
    this.emoji,
    this.icon,
    super.at,
    super.scale,
    super.angle,
  });

  final String? emoji;
  final MarzIcons? icon;

  @override
  StickerOverlay placed({Offset? at, double? scale, double? angle}) => StickerOverlay(
        id: id,
        emoji: emoji,
        icon: icon,
        at: at ?? this.at,
        scale: scale ?? this.scale,
        angle: angle ?? this.angle,
      );
}
