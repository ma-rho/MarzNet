import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:integration_test/integration_test.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_painter.dart';
import 'package:myapp/studio/video_edit.dart';
import 'package:myapp/studio/video_maker.dart';
import 'package:pro_video_editor/pro_video_editor.dart' as pro;

import 'clip.dart';

/// One frame of [video], [size] large.
Future<ui.Image> _frame(XFile video, Duration at, Size size) async {
  final frames = await pro.ProVideoEditor.instance.getThumbnails(
    pro.ThumbnailConfigs(
      video: pro.EditorVideo.file(File(video.path)),
      timestamps: [at],
      outputSize: size,
    ),
  );
  return readPhoto(frames.single, longest: 4000);
}

/// How much of the two pictures differs, looking at 20 by 20 places.
Future<double> _difference(ui.Image a, ui.Image b) async {
  final first = (await a.toByteData())!, second = (await b.toByteData())!;
  int at(ui.Image image, ByteData data, int x, int y, int channel) {
    final px = ((x + 0.5) / 20 * image.width).floor(), py = ((y + 0.5) / 20 * image.height).floor();
    return data.getUint8((py * image.width + px) * 4 + channel);
  }

  var different = 0;
  for (var x = 0; x < 20; x++) {
    for (var y = 0; y < 20; y++) {
      final far = [0, 1, 2].any(
        (c) => (at(a, first, x, y, c) - at(b, second, x, y, c)).abs() > 60,
      );
      if (far) different++;
    }
  }
  return different / 400;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const size = Size(320, 180);
  late XFile video;
  late VideoDetails details;

  setUpAll(() async {
    final file = File('${Directory.systemTemp.path}/studio_clip.mp4');
    await file.writeAsBytes(base64Decode(clip));
    video = XFile(file.path);
    details = await VideoPrep().check(video);
  });

  // The phone's own tools make the video, so this checks that what they make
  // is what the editor showed.
  for (final (name, picture) in [
    ('left alone', const PhotoEdit()),
    ('cropped to one side', PhotoEdit(crop: const PhotoCrop(shape: CropShape.square, centre: Offset(0.3, 0.5)).settled(size))),
    ('turned', const PhotoEdit(crop: PhotoCrop(quarterTurns: 1))),
    ('turned, mirrored and zoomed', PhotoEdit(crop: const PhotoCrop(shape: CropShape.portrait, quarterTurns: 3, flipped: true, zoom: 1.3, centre: Offset(0.4, 0.45)).settled(size))),
    ('coloured and written on', const PhotoEdit(
      look: PhotoLook(filter: PhotoFilter.phobos),
      overlays: [
        TextOverlay(id: 1, text: 'Hello', backing: TextBacking.solid, colour: Color(0xFFFC5343), at: Offset(0.3, 0.3), scale: 2),
      ],
      strokes: [Stroke(brush: Brush.pen, colour: Color(0xFFFFFFFF), width: 0.08, points: [Offset(0.1, 0.8), Offset(0.9, 0.8)])],
    )),
  ]) {
    testWidgets('makes a video that is $name', (tester) async {
      final edit = VideoEdit(
        start: const Duration(seconds: 1),
        end: const Duration(milliseconds: 2400),
        muted: true,
        picture: picture,
      );
      final made = await VideoMaker().make(video, edit, size: size, details: details);
      final length = (await VideoPrep().check(made!)).length;
      expect(length.inMilliseconds, closeTo(1400, 150));

      final painter = await PhotoPainter.load();
      final source = await _frame(video, const Duration(milliseconds: 1500), size);
      final kept = picture.crop.pixels(size);
      final recorder = ui.PictureRecorder();
      painter.paint(ui.Canvas(recorder), kept, source, picture);
      final shown =
          await recorder.endRecording().toImage(kept.width.round(), kept.height.round());
      final result = await _frame(made, const Duration(milliseconds: 500), kept);
      expect(result.width / result.height, closeTo(kept.width / kept.height, 0.03));
      expect(await _difference(shown, result), lessThan(0.08));
      await VideoMaker.discard(made);
    });
  }

  testWidgets('a made video can be shared', (tester) async {
    const edit = VideoEdit(end: Duration(seconds: 2));
    final made = await VideoMaker().make(video, edit, size: size, details: details);
    final ready = await VideoPrep().prepare(made!, cover: const Duration(seconds: 1));
    expect(ready.details.length.inMilliseconds, closeTo(2000, 150));
    expect(ready.poster, isNotEmpty);
  });
}
