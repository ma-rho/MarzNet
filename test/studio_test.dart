import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_painter.dart';
import 'package:myapp/studio/photo_studio_page.dart';
import 'package:myapp/studio/studio_canvas.dart';
import 'package:myapp/studio/studio_history.dart';
import 'package:myapp/studio/studio_panels.dart';

/// Left half red, right half blue, as a PNG.
Future<Uint8List> _halves(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(const Color(0xFFFF0000), BlendMode.src)
    ..drawRect(
      Rect.fromLTWH(width / 2, 0, width / 2, height.toDouble()),
      Paint()..color = const Color(0xFF0000FF),
    );
  return _png(await recorder.endRecording().toImage(width, height));
}

Future<Uint8List> _plain(Color colour) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(colour, BlendMode.src);
  return _png(await recorder.endRecording().toImage(400, 400));
}

Future<Uint8List> _png(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();

/// The finished picture, with a way to read its colours.
Future<({int width, int height, Color Function(double x, double y) at})> _finished(
  Uint8List photo,
  PhotoEdit edit,
) async {
  final image = await readPhoto(await finishPhoto(photo, edit), longest: 9000);
  final data = (await image.toByteData())!;
  return (
    width: image.width,
    height: image.height,
    at: (double x, double y) {
      final i = ((y * (image.height - 1)).round() * image.width + (x * (image.width - 1)).round()) * 4;
      return Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    },
  );
}

Matcher _near(Color colour, [double by = 0.04]) => predicate<Color>(
      (found) =>
          (found.r - colour.r).abs() < by &&
          (found.g - colour.g).abs() < by &&
          (found.b - colour.b).abs() < by,
      'close to $colour',
    );

const _red = Color(0xFFFF0000), _blue = Color(0xFF0000FF);

void main() {
  group('history', () {
    test('a whole movement is one step, and a new step clears redo', () {
      final history = StudioHistory(0);
      history
        ..preview(1)
        ..preview(2)
        ..commit()
        ..change(5);
      expect(history.value, 5);
      history.undo();
      expect(history.value, 2);
      history.undo();
      expect((history.value, history.canUndo), (0, false));
      history.redo();
      expect(history.value, 2);
      history.change(9);
      expect(history.canRedo, isFalse);
    });
  });

  group('cropping', () {
    const photo = Size(4000, 3000);

    /// Every corner of the frame, in the photo's own pixels.
    List<Offset> corners(PhotoCrop crop) {
      const height = 1000.0;
      final frame = Size(height * crop.aspect(photo), height);
      final place = crop.place(photo, frame);
      return [
        for (final x in [-0.5, 0.5])
          for (final y in [-0.5, 0.5])
            () {
              final seen = Offset(x * frame.width * (crop.flipped ? -1 : 1), y * height);
              final c = math.cos(-place.angle), s = math.sin(-place.angle);
              return place.centre +
                  Offset(seen.dx * c - seen.dy * s, seen.dx * s + seen.dy * c) / place.scale;
            }(),
      ];
    }

    test('never shows an empty corner, however it is turned and moved', () {
      for (final shape in CropShape.values) {
        for (final turns in [0, 1, 2, 3]) {
          for (final straighten in [-0.5, 0.0, 0.2]) {
            for (final flipped in [false, true]) {
              final crop = PhotoCrop(
                shape: shape,
                quarterTurns: turns,
                straighten: straighten,
                flipped: flipped,
              ).moved(const Offset(900, -700), 1.7, photo, const Size(500, 500));
              for (final corner in corners(crop)) {
                expect(corner.dx, inInclusiveRange(-0.5, 4000.5), reason: '$shape $turns');
                expect(corner.dy, inInclusiveRange(-0.5, 3000.5), reason: '$shape $turns');
              }
            }
          }
        }
      }
    });

    test('shapes and sizes come out as asked', () {
      expect(const PhotoCrop().pixels(photo), photo);
      expect(const PhotoCrop(shape: CropShape.square).pixels(photo), const Size(3000, 3000));
      expect(const PhotoCrop(quarterTurns: 1).aspect(photo), 0.75);
      final tall = const PhotoCrop(shape: CropShape.tall).pixels(photo);
      expect(tall.width / tall.height, closeTo(9 / 16, 0.001));
    });

    test('the photo follows the finger, mirrored or not', () {
      const frame = Size(400, 300);
      final right = const PhotoCrop(zoom: 2).moved(const Offset(40, 0), 1, photo, frame);
      expect(right.centre.dx, lessThan(0.5));
      final mirrored =
          const PhotoCrop(zoom: 2, flipped: true).moved(const Offset(40, 0), 1, photo, frame);
      expect(mirrored.centre.dx, greaterThan(0.5));
    });
  });

  test('colour changes add up, and none is no change', () {
    expect(const PhotoLook().isUntouched, isTrue);
    expect(const PhotoLook().mix.rows, ColourMix.none.rows);
    final grey = const PhotoLook().adjusted(Adjustment.saturation, -1).mix.rows;
    expect(grey.sublist(0, 3), grey.sublist(4, 7));
    expect(const PhotoLook().adjusted(Adjustment.fade, -3).of(Adjustment.fade), 0);
    final half = const PhotoLook().filtered(PhotoFilter.phobos, intensity: 0);
    expect(half.isUntouched, isTrue);
  });

  test('an unedited photo is shared exactly as it came', () {
    final photo = StudioPhoto(name: 'a.heic', original: Uint8List.fromList([1, 2]));
    expect(photo.file, (name: 'a.heic', bytes: photo.original));
    final done = StudioPhoto(
      name: 'a.b.heic',
      original: photo.original,
      finished: Uint8List.fromList([3]),
    );
    expect(done.file.name, 'a.b.jpg');
    expect(done.original, [1, 2]);
    expect(StudioPhoto(name: 'x.GIF', original: Uint8List(0)).canEdit, isFalse);
  });

  group('the finished picture', () {
    testWidgets('is cropped, turned and mirrored', (tester) async {
      await tester.runAsync(() async {
        final photo = await _halves(400, 200);
        final square = await _finished(
          photo,
          const PhotoEdit(crop: PhotoCrop(shape: CropShape.square)),
        );
        expect((square.width, square.height), (200, 200));
        expect(square.at(0.1, 0.5), _near(_red));
        expect(square.at(0.9, 0.5), _near(_blue));

        final turned = await _finished(photo, const PhotoEdit(crop: PhotoCrop(quarterTurns: 1)));
        expect((turned.width, turned.height), (200, 400));
        expect(turned.at(0.5, 0.1), _near(_red));
        expect(turned.at(0.5, 0.9), _near(_blue));

        final mirrored = await _finished(photo, const PhotoEdit(crop: PhotoCrop(flipped: true)));
        expect(mirrored.at(0.1, 0.5), _near(_blue));
      });
    });

    testWidgets('is shrunk once to the shared size, and never enlarged', (tester) async {
      await tester.runAsync(() async {
        final large = await _finished(
          await _halves(3200, 2400),
          const PhotoEdit(crop: PhotoCrop(quarterTurns: 2)),
        );
        expect((large.width, large.height), (1920, 1440));
        final zoomed = await _finished(
          await _halves(400, 400),
          const PhotoEdit(crop: PhotoCrop(zoom: 2)),
        );
        expect((zoomed.width, zoomed.height), (200, 200));
      });
    });

    testWidgets('has the colours that were chosen', (tester) async {
      await tester.runAsync(() async {
        const colour = Color(0xFF996633);
        final photo = await _plain(colour);
        Future<Color> after(PhotoLook look) async =>
            (await _finished(photo, PhotoEdit(look: look))).at(0.5, 0.5);

        final unchanged = await after(const PhotoLook().adjusted(Adjustment.sharpness, 1));
        expect(unchanged, _near(colour));
        final grey = await after(const PhotoLook().filtered(PhotoFilter.phobos));
        expect((grey.r - grey.g).abs() + (grey.g - grey.b).abs(), lessThan(0.02));
        final bright = await after(const PhotoLook().adjusted(Adjustment.brightness, 1));
        expect(bright.computeLuminance(), greaterThan(colour.computeLuminance()));
        final warm = await after(const PhotoLook().adjusted(Adjustment.warmth, 1));
        expect(warm.b, lessThan(colour.b));
        final lifted = await after(const PhotoLook().adjusted(Adjustment.shadows, 1));
        expect(lifted.computeLuminance(), greaterThan(colour.computeLuminance()));

        final edged = await _finished(
          photo,
          PhotoEdit(look: const PhotoLook().adjusted(Adjustment.vignette, 1)),
        );
        expect(edged.at(0.5, 0.5), _near(colour));
        expect(edged.at(0, 0).computeLuminance(), lessThan(colour.computeLuminance() / 2));
      });
    });

    testWidgets('has the drawing and stickers, and the eraser only rubs out drawing',
        (tester) async {
      await tester.runAsync(() async {
        final photo = await _plain(_blue);
        Stroke line(Brush brush, double y) => Stroke(
              brush: brush,
              colour: _red,
              width: 0.1,
              points: [Offset(0, y), Offset(1, y)],
            );
        final drawn = await _finished(
          photo,
          PhotoEdit(
            strokes: [line(Brush.pen, 0.2), line(Brush.pen, 0.6), line(Brush.eraser, 0.6)],
            overlays: const [StickerOverlay(id: 1, at: Offset(0.5, 0.9))],
          ),
        );
        expect(drawn.at(0.5, 0.2), _near(_red));
        expect(drawn.at(0.2, 0.6), _near(_blue));
        // Between the planet's craters.
        expect(drawn.at(0.5, 0.9), _near(AppColors.coral, 0.08));
      });
    });
  });

  test('stickers are found where they are, turned and all, front first', () {
    const frame = Size(400, 400);
    const back = StickerOverlay(id: 1, at: Offset(0.5, 0.5), scale: 2);
    const front = StickerOverlay(id: 2, at: Offset(0.55, 0.5), angle: 0.8);
    int? at(double x, double y) =>
        PhotoPainter.overlayAt(Offset(x, y), const [back, front], frame)?.id;
    expect(at(220, 200), 2);
    expect(at(140, 200), 1);
    expect(at(20, 20), isNull);
  });

  group('the editor', () {
    late Uint8List wide, tall;
    final made = <PhotoEdit>[];
    List<StudioPhoto>? result;

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open(
      WidgetTester tester, {
      PhotoPurpose purpose = PhotoPurpose.post,
      Size size = const Size(390, 844),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      made.clear();
      result = null;
      await tester.runAsync(() async {
        wide = await _halves(400, 200);
        tall = await _halves(200, 400);
      });
      final photos = [
        StudioPhoto(name: 'wide.png', original: wide),
        StudioPhoto(name: 'tall.png', original: tall),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.of(context).push(
                MaterialPageRoute<List<StudioPhoto>>(
                  builder: (_) => PhotoStudioPage(
                    photos: photos,
                    purpose: purpose,
                    finish: (_, edit) async {
                      made.add(edit);
                      return Uint8List.fromList([made.length]);
                    },
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await settle(tester);
    }

    testWidgets('edits one photo, leaves the other, and keeps the original', (tester) async {
      await open(tester);
      await tester.tap(find.text('Crop'));
      await settle(tester);
      await tester.tap(find.text('1:1'));
      await settle(tester);
      await tester.tap(find.text('Filters'));
      await settle(tester);
      await tester.tap(find.text('Dust'));
      await settle(tester);
      await tester.tap(find.byTooltip('Undo'));
      await settle(tester);
      await tester.tap(find.byTooltip('Redo'));
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(made.single.crop.shape, CropShape.square);
      expect(made.single.look.filter, PhotoFilter.dust);
      expect([for (final photo in result!) photo.finished], [
        [1],
        null,
      ]);
      expect(result!.first.original, wide);
    });

    testWidgets('writes, moves and removes text', (tester) async {
      await open(tester);
      await tester.tap(find.text('Text'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.tap(find.text('Use'));
      await settle(tester);
      expect(find.byTooltip('Remove text'), findsOneWidget);
      final photo = find.byType(GestureDetector).evaluate().isNotEmpty
          ? tester.getCenter(find.bySemanticsLabel(RegExp('^Your photo')))
          : Offset.zero;
      await tester.dragFrom(photo, const Offset(60, 40));
      await settle(tester);
      await tester.tap(find.text('Classic'));
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      final text = made.single.overlays.single as TextOverlay;
      expect((text.text, text.face), ('Hello', TextFace.classic));
      expect(text.at.dx, greaterThan(0.55));
    });

    testWidgets('draws from the first touch, one step a stroke', (tester) async {
      await open(tester);
      await tester.tap(find.text('Draw'));
      await settle(tester);
      final photo = tester.getCenter(find.bySemanticsLabel(RegExp('^Your photo')));
      await tester.tapAt(photo);
      await tester.pump();
      await tester.dragFrom(photo, const Offset(50, 10));
      await tester.pump();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(made.single.strokes, hasLength(1));
      expect(made.single.strokes.single.points, hasLength(1));
    });

    testWidgets('asks before losing edits, and only then', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      await settle(tester);
      expect(find.byType(PhotoStudioPage), findsNothing);
      await tester.tap(find.text('open'));
      await settle(tester);
      await settle(tester);
      // The tools scroll when they do not all fit.
      await tester.ensureVisible(find.text('Stickers'));
      await settle(tester);
      await tester.tap(find.text('Stickers'));
      await settle(tester);
      await tester.tap(find.text('😀'));
      await settle(tester);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      await tester.tap(find.text('Keep editing'));
      await settle(tester);
      expect(find.byType(PhotoStudioPage), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      await tester.tap(find.text('Leave'));
      await settle(tester);
      await settle(tester);
      expect(find.byType(PhotoStudioPage), findsNothing);
      expect(result, isNull);
    });

    testWidgets('listings show the item as it is, and every tool fits a small phone',
        (tester) async {
      await open(tester, purpose: PhotoPurpose.listing, size: const Size(320, 568));
      expect(find.text('Filters'), findsNothing);
      expect(find.text('Stickers'), findsNothing);
      for (final tool in PhotoPurpose.listing.tools) {
        if (tool == StudioTool.text) continue;
        await tester.tap(find.text(tool.label));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: tool.label);
      }
      await tester.tap(find.text('Adjust'));
      await settle(tester);
      expect(find.byType(StudioSlider), findsOneWidget);
    });
  });
}
