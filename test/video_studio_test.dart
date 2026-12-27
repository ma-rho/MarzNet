import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/post_page.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/studio_panels.dart';
import 'package:myapp/studio/video_edit.dart';
import 'package:myapp/studio/video_maker.dart';
import 'package:myapp/studio/video_studio_page.dart';
import 'package:myapp/studio/video_timeline.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_player.dart';

const _seconds = Duration(seconds: 1);

VideoDetails _details(int seconds) =>
    (width: 1080, height: 1920, length: _seconds * seconds, bytes: 9 << 20);

/// Stands in for the phone's video tools.
class _FakeMaker extends VideoMaker {
  final made = <VideoEdit>[];
  bool broken = false;

  @override
  Future<List<Uint8List>> frames(XFile video, List<Duration> times) async => const [];

  @override
  Future<XFile?> make(
    XFile video,
    VideoEdit edit, {
    required ui.Size size,
    required VideoDetails details,
    ValueChanged<double>? onProgress,
  }) async {
    onProgress?.call(0.5);
    if (broken) throw Exception('no');
    made.add(edit);
    return XFile('/tmp/made${made.length}.mp4');
  }
}

void main() {
  group('trimming', () {
    final short = _details(20), long = _details(200);

    test('a long video opens with its first minute, a short one whole', () {
      expect(VideoEdit.of(short).length, _seconds * 20);
      expect(VideoEdit.of(short).changes(short), isFalse);
      expect(VideoEdit.of(long).length, _seconds * 60);
      expect(VideoEdit.of(long).changes(long), isTrue);
    });

    test('never keeps under a second or over a minute', () {
      final edit = VideoEdit.of(short).startingAt(_seconds * 30, short);
      expect((edit.start, edit.end), (_seconds * 19, _seconds * 20));
      final other = VideoEdit.of(short).endingAt(Duration.zero, short);
      expect((other.start, other.end), (Duration.zero, _seconds));

      final later = VideoEdit.of(long).endingAt(_seconds * 90, long);
      expect((later.start, later.end), (_seconds * 30, _seconds * 90));
      final earlier = later.startingAt(_seconds * 10, long);
      expect((earlier.start, earlier.end), (_seconds * 10, _seconds * 70));
      expect(earlier.endingAt(_seconds * 500, long).end, _seconds * 200);
    });

    test('the cover stays inside what is kept', () {
      final edit = VideoEdit.of(short).copyWith(cover: _seconds * 3);
      expect(edit.changes(short), isFalse);
      final trimmed = edit.startingAt(_seconds * 8, short);
      expect((trimmed.cover, trimmed.coverInClip), (_seconds * 8, Duration.zero));
      expect(edit.startingAt(_seconds * 2, short).coverInClip, _seconds);
    });
  });

  group('the frame', () {
    const size = Size(1080, 1920);

    test('keeps all of an uncropped video', () {
      final frame = frameOf(const PhotoCrop(), size);
      expect((frame.x, frame.y, frame.width, frame.height), (0, 0, 1080, 1920));
      expect((frame.outWidth, frame.outHeight), (1080, 1920));
    });

    test('is always even, inside the video and no larger than is shared', () {
      for (final whole in const [Size(1080, 1920), Size(3840, 2160), Size(853, 480)]) {
        for (final shape in CropShape.values) {
          for (var turns = 0; turns < 4; turns++) {
            for (final centre in const [Offset(0, 0), Offset(0.5, 0.5), Offset(1, 1)]) {
              final crop = PhotoCrop(shape: shape, quarterTurns: turns, zoom: 1.37, centre: centre)
                  .settled(whole);
              final frame = frameOf(crop, whole);
              final reason = '$whole $shape $turns $centre $frame';
              for (final side in [frame.width, frame.height, frame.outWidth, frame.outHeight]) {
                expect(side.isEven && side > 0, isTrue, reason: reason);
              }
              expect(frame.x >= 0 && frame.x + frame.width <= whole.width, isTrue, reason: reason);
              expect(frame.y >= 0 && frame.y + frame.height <= whole.height, isTrue, reason: reason);
              expect(
                frame.outWidth / frame.outHeight,
                closeTo(crop.aspect(whole), 0.03),
                reason: reason,
              );
              expect(frame.outWidth < frame.outHeight ? frame.outWidth : frame.outHeight,
                  lessThanOrEqualTo(1080), reason: reason);
            }
          }
        }
      }
    });
  });

  group('the editor', () {
    late FakePlayer player;
    late _FakeMaker maker;
    StudioVideo? result;
    const url = 'file:///clip.mp4';

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    Future<void> open(
      WidgetTester tester, {
      int seconds = 10,
      Size size = const Size(390, 844),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      VideoPlayerPlatform.instance = player = FakePlayer();
      maker = _FakeMaker();
      result = null;
      final details = _details(seconds);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.of(context).push(
                MaterialPageRoute<StudioVideo>(
                  builder: (_) => VideoStudioPage(
                    maker: maker,
                    video: StudioVideo(
                      original: XFile('/clip.mp4'),
                      details: details,
                      edit: VideoEdit.of(details),
                    ),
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
      await settle(tester);
    }

    Future<void> close(WidgetTester tester) async {
      // Lets the player's timer stop.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    Finder tool(String label) => find.text(label);

    Future<void> use(WidgetTester tester, String label) async {
      await tester.ensureVisible(tool(label));
      await settle(tester);
      await tester.tap(tool(label));
      await settle(tester);
    }

    testWidgets('plays, trims from both ends, and mutes', (tester) async {
      await open(tester);
      expect(player.isPlaying(url), isTrue);
      final strip = tester.getRect(
        find.descendant(of: find.byType(VideoTimeline), matching: find.byType(Stack)),
      );
      await tester.dragFrom(strip.centerLeft + const Offset(7, 0), Offset(strip.width * 0.3, 0));
      await settle(tester);
      await tester.dragFrom(strip.centerRight - const Offset(7, 0), Offset(-strip.width * 0.2, 0));
      await settle(tester);
      expect(find.textContaining('Keeping'), findsOneWidget);
      await use(tester, 'Sound');
      expect(player.volume[player.idOf(url)], 0);
      expect(find.text('Muted'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await settle(tester);
      await settle(tester);
      final edit = maker.made.single;
      expect(edit.start.inMilliseconds, inInclusiveRange(2000, 4000));
      expect(edit.end.inMilliseconds, inInclusiveRange(7000, 9000));
      expect(edit.muted, isTrue);
      expect(result!.file.path, '/tmp/made1.mp4');
      expect(result!.original.path, '/clip.mp4');
      await close(tester);
    });

    testWidgets('has the photo tools that work on video, and undoes them', (tester) async {
      await open(tester, size: const Size(320, 568));
      await use(tester, 'Crop');
      expect(find.text('Straighten'), findsNothing);
      await tester.tap(find.text('1:1'));
      await settle(tester);
      await use(tester, 'Adjust');
      expect(find.text('Sharpness'), findsNothing);
      await use(tester, 'Filters');
      await tester.tap(find.text('Dust'));
      await settle(tester);
      await use(tester, 'Stickers');
      await tester.tap(find.text('😀'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Undo'));
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      await settle(tester);
      final picture = maker.made.single.picture;
      expect(picture.crop.shape, CropShape.square);
      expect(picture.look.filter, PhotoFilter.dust);
      expect(picture.overlays, isEmpty);
      await close(tester);
    });

    testWidgets('choosing only a cover makes no new file', (tester) async {
      await open(tester);
      await use(tester, 'Cover');
      expect(player.isPlaying(url), isFalse);
      await tester.tap(find.byType(StudioSlider));
      await settle(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      await settle(tester);
      expect(maker.made, isEmpty);
      expect(result!.finished, isNull);
      expect(result!.edit.coverInClip!.inSeconds, inInclusiveRange(3, 6));
      await close(tester);
    });

    testWidgets('an untouched video is shared as it came, and closing asks only after edits',
        (tester) async {
      await open(tester);
      await tester.tap(find.text('Done'));
      await settle(tester);
      await settle(tester);
      expect(maker.made, isEmpty);
      expect(result!.file.path, '/clip.mp4');

      await tester.tap(find.text('open'));
      await settle(tester);
      await settle(tester);
      await use(tester, 'Sound');
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      await tester.tap(find.text('Leave'));
      await settle(tester);
      await settle(tester);
      expect(find.byType(VideoStudioPage), findsNothing);
      expect(result, isNull);
      await close(tester);
    });

    testWidgets('a long video is cut to a minute even when nothing is touched', (tester) async {
      await open(tester, seconds: 120);
      await tester.tap(find.text('Done'));
      await settle(tester);
      await settle(tester);
      expect(maker.made.single.length, _seconds * 60);
      await close(tester);
    });

    testWidgets('stays open and says so when it cannot be made', (tester) async {
      await open(tester);
      maker.broken = true;
      await use(tester, 'Sound');
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(find.textContaining('could not be made'), findsOneWidget);
      expect(find.byType(VideoStudioPage), findsOneWidget);
      await close(tester);
    });
  });

  testWidgets('the chosen video can be edited again or removed', (tester) async {
    var edits = 0, removed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: VideoCard(
            still: Uint8List(0),
            shape: 9 / 16,
            length: _seconds * 72,
            onEdit: () => edits++,
            onRemove: () => removed++,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1:12'), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.byType(VideoCard)));
    await tester.tap(find.byTooltip('Remove the video'));
    expect((edits, removed), (1, 1));
  });
}
