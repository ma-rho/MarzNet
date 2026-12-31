import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/post_page.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_service.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/widgets/feed_video.dart';
import 'package:myapp/widgets/music_player.dart';
import 'package:myapp/widgets/photo_carousel.dart';
import 'package:v_video_compressor/v_video_compressor.dart';
import 'package:v_video_compressor/v_video_compressor_platform_interface.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_player.dart';

/// Stands in for the phone's video tools. [lengths] is how long each result
/// turns out, in seconds.
class _FakeCompressor extends VVideoCompressorPlatform {
  _FakeCompressor(this.folder, {required this.seconds, required this.results});

  final Directory folder;
  final int seconds;
  final List<({int seconds, int bytes})> results;
  final asked = <VVideoCompressionConfig>[];
  bool cleaned = false;

  VVideoInfo _info(String path, int seconds, int bytes) => VVideoInfo(
        path: path,
        name: 'clip',
        fileSizeBytes: bytes,
        durationMillis: seconds * 1000,
        width: 1080,
        height: 1920,
      );

  @override
  Future<VVideoInfo?> getVideoInfo(String videoPath) async {
    final result = RegExp(r'result(\d+)').firstMatch(videoPath);
    if (result == null) return _info(videoPath, seconds, 90 * 1024 * 1024);
    final done = results[int.parse(result[1]!)];
    return _info(videoPath, done.seconds, done.bytes);
  }

  @override
  Future<VVideoCompressionResult?> compressVideo(
    String videoPath,
    VVideoCompressionConfig config, {
    void Function(double progress)? onProgress,
  }) async {
    final file = File('${folder.path}/result${asked.length}.mp4')..writeAsBytesSync([1, 2]);
    asked.add(config);
    onProgress?.call(1);
    return VVideoCompressionResult(
      originalVideo: _info(videoPath, seconds, 1),
      compressedFilePath: file.path,
      originalSizeBytes: 1,
      compressedSizeBytes: 1,
      compressionRatio: 1,
      timeTaken: 1,
      quality: config.quality,
      originalResolution: '',
      compressedResolution: '',
      spaceSaved: 0,
    );
  }

  @override
  Future<VVideoThumbnailResult?> getVideoThumbnail(
    String videoPath,
    VVideoThumbnailConfig config,
  ) async {
    final file = File('${folder.path}/still.jpg')..writeAsBytesSync([3]);
    return VVideoThumbnailResult(
      thumbnailPath: file.path,
      width: 1080,
      height: 1920,
      fileSizeBytes: 1,
      format: config.format,
      timeMs: config.timeMs,
    );
  }

  @override
  Future<void> cleanupFiles({
    bool deleteThumbnails = true,
    bool deleteCompressedVideos = false,
    bool clearCache = true,
  }) async =>
      cleaned = true;
}

const _video = PostMedia(url: 'https://x.test/v.mp4', isVideo: true, width: 1080, height: 1080);

void main() {
  late FakePlayer player;

  setUp(() {
    VideoPlayerPlatform.instance = player = FakePlayer();
    Playback.muted.value = true;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('posts read new media lists and older single photos', () {
    final media = PostMedia.of({'media': [_video.toMap(), 'broken', <String, Object>{}]});
    expect(media.single.isVideo, isTrue);
    expect(media.single.shape, 1);
    expect(PostMedia.of({'type': 'main_post', 'mediaUrl': 'old'}).single.url, 'old');
    expect(PostMedia.of({'type': 'product', 'productImageUrl': 'item'}).single.url, 'item');
    expect(PostMedia.of({'type': 'music', 'musicUrl': 'song'}), isEmpty);
  });

  test('deleting a post finds every file it has', () {
    expect(
      PostMedia.filesOf({
        'mediaUrl': 'poster',
        'media': [
          {'kind': 'video', 'url': 'clip', 'poster': 'poster', 'thumb': 'small'},
        ],
      }),
      {'poster', 'clip', 'small'},
    );
  });

  test('videos of any shape are shown, and none loses much of its picture', () {
    const phone = Size(390, 760);
    expect(videoFit(9 / 16, phone), BoxFit.cover);
    for (final shape in [2 / 3, 4 / 5, 1.0, 16 / 9, 21 / 9, 0.3]) {
      expect(videoFit(shape, phone), BoxFit.contain, reason: '$shape');
    }
    // A tall video on a tablet or a phone on its side.
    expect(videoFit(9 / 16, const Size(1024, 700)), BoxFit.contain);
    expect(videoFit(16 / 9, const Size(844, 390)), BoxFit.cover);
    expect(videoFit(null, phone), BoxFit.contain);
  });

  group('preparing a video', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('marznet'));
    tearDown(() => folder.deleteSync(recursive: true));

    _FakeCompressor use({int seconds = 30, List<({int seconds, int bytes})>? results}) {
      final fake = _FakeCompressor(
        folder,
        seconds: seconds,
        results: results ?? [(seconds: seconds, bytes: 15 << 20)],
      );
      VVideoCompressorPlatform.instance = fake;
      return fake;
    }

    test('keeps up to 1080p at a set rate, always as a new file', () async {
      final fake = use();
      final ready = await VideoPrep().prepare(XFile('clip.mov'));
      expect(fake.asked.single.quality, VVideoCompressQuality.high);
      expect(fake.asked.single.advanced?.videoBitrate, 4000000);
      expect(fake.asked.single.fallbackToOriginalIfNotSmaller, isFalse);
      expect(ready.bytes, [1, 2]);
      expect(ready.poster, [3]);
      expect(fake.cleaned, isTrue);
    });

    test('tries again at 720p if the end was cut off', () async {
      final fake = use(results: [(seconds: 12, bytes: 1 << 20), (seconds: 30, bytes: 9 << 20)]);
      final ready = await VideoPrep().prepare(XFile('clip.mov'));
      expect(fake.asked.map((c) => c.quality), [
        VVideoCompressQuality.high,
        VVideoCompressQuality.medium,
      ]);
      expect(ready.details.length, const Duration(seconds: 30));
    });

    test('never shares one that stays too large', () async {
      use(results: [(seconds: 30, bytes: 60 << 20), (seconds: 30, bytes: 55 << 20)]);
      expect(VideoPrep().prepare(XFile('clip.mov')), throwsA(isA<VideoException>()));
    });

    test('refuses videos over a minute, with a small allowance', () async {
      use(seconds: 75);
      expect(VideoPrep().check(XFile('clip.mov')), throwsA(isA<VideoException>()));
      use(seconds: 61);
      expect((await VideoPrep().check(XFile('clip.mov'))).length.inSeconds, 61);
    });
  });

  testWidgets('a video plays in view, silently, and stops when scrolled away', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: scroll,
            // Keeps it built, so this tests stopping and not just closing.
            cacheExtent: 5000,
            children: [
              FeedVideo(media: _video, onOpen: () {}),
              const SizedBox(height: 3000),
            ],
          ),
        ),
      ),
    );
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);
    expect(player.volume.values.last, 0);
    scroll.jumpTo(1500);
    await settle(tester);
    expect(player.isPlaying(_video.url), isFalse);
    scroll.jumpTo(0);
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);
  });

  testWidgets('a video stops for another tab, a page on top and leaving the app', (tester) async {
    final tab = ValueNotifier(true);
    addTearDown(tab.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: tab,
          builder: (context, shown, child) => TickerMode(enabled: shown, child: child!),
          child: Scaffold(body: FeedVideo(media: _video, onOpen: () {})),
        ),
      ),
    );
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);

    tab.value = false;
    await settle(tester);
    expect(player.isPlaying(_video.url), isFalse);
    tab.value = true;
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await tester.pumpAndSettle();
    expect(player.isPlaying(_video.url), isFalse);
    navigator.pop();
    await tester.pump();
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(player.isPlaying(_video.url), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(player.disposed, hasLength(player.urls.length));
  });

  testWidgets('a video stops after three plays until it is tapped', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: FeedVideo(media: _video, onOpen: () => opened++))),
    );
    await settle(tester);
    for (var i = 0; i < 3; i++) {
      expect(player.isPlaying(_video.url), isTrue, reason: 'play ${i + 1}');
      player.moveTo(_video.url, 9);
      await settle(tester);
      player.moveTo(_video.url, 0);
      await settle(tester);
    }
    expect(player.isPlaying(_video.url), isFalse);
    await tester.tap(find.byIcon(Icons.replay), warnIfMissed: false);
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);
    expect(opened, 0);
  });

  testWidgets('a broken video says so and can be tried again', (tester) async {
    player.broken = true;
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: FeedVideo(media: _video, onOpen: () {}))),
    );
    await settle(tester);
    expect(find.text('This video did not load. Tap to try again.'), findsOneWidget);
    player.broken = false;
    await tester.tapAt(tester.getCenter(find.byType(FeedVideo)));
    await settle(tester);
    expect(player.isPlaying(_video.url), isTrue);
  });

  testWidgets('music waits to be asked, and only one thing is heard at a time', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                MusicPlayer(url: 'https://x.test/1.mp3', title: 'One', artist: 'Ann'),
                MusicPlayer(url: 'https://x.test/2.mp3', title: 'Two', artist: ''),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    expect(player.urls, isEmpty);

    await tester.tap(find.byTooltip('Play One'));
    await settle(tester);
    expect(player.isPlaying('https://x.test/1.mp3'), isTrue);
    expect(find.text('0:10'), findsOneWidget);
    await tester.tap(find.byTooltip('Play Two'));
    await settle(tester);
    expect(player.isPlaying('https://x.test/1.mp3'), isFalse);
    expect(player.isPlaying('https://x.test/2.mp3'), isTrue);
    await tester.tap(find.byTooltip('Pause Two'));
    await settle(tester);
    expect(player.playing, isEmpty);
  });

  testWidgets('several photos can be swiped and counted', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              PhotoCarousel(
                photos: [
                  for (var i = 0; i < 3; i++)
                    PostMedia(url: 'https://x.test/$i.jpg', width: 1440, height: 1800),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('1/3'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('2/3'), findsOneWidget);
    tester.takeException();
  });

  testWidgets('Create explains what is missing for each kind, on a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildAppTheme(), home: const PostPage()));
    expect(tester.takeException(), isNull);
    for (final kind in PostKind.values) {
      await tester.tap(find.text(kind.label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: kind.label);
    }
    expect(find.text('List item'), findsOneWidget);
  });

  testWidgets('a track can go in Sounds too, once its rights are clear', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: buildAppTheme(), home: const PostPage()));
    await tester.tap(find.text('Music'));
    await tester.pumpAndSettle();
    final choice = find.widgetWithText(SwitchListTile, 'Add it to Sounds too');
    await tester.ensureVisible(choice);
    expect(tester.widget<SwitchListTile>(choice).value, isFalse);
    expect(find.text('Not sure'), findsNothing);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Not sure'));
    await tester.tap(find.text('Not sure'));
    await tester.pumpAndSettle();
    expect(find.textContaining('nobody else can use it in posts'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsOneWidget);
    // The server did not say that this phone may go to the website.
    expect(find.text('Sell this song, beat or sound'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chosen photos can be taken out again', (tester) async {
    final removed = <int>[];
    final pixel = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: PhotoStrip(
            photos: [pixel, pixel],
            limit: 10,
            onCamera: () {},
            onGallery: () {},
            onRemove: removed.add,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Remove photo 2'));
    expect(removed, [1]);
    expect(find.text('Add photos'), findsOneWidget);
  });

  testWidgets('Orbit has its own sound and says when it is empty', (tester) async {
    final open = ValueNotifier(false);
    addTearDown(open.dispose);
    final feed = FeedController(() async => MergedPager([(_, __) async => []]));
    addTearDown(feed.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: open,
          builder: (_, shown, child) => TickerMode(enabled: shown, child: child!),
          child: VideoFeedPage.tab(more: feed),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Nothing in Orbit yet'), findsOneWidget);
    expect(find.byTooltip('Close Orbit'), findsNothing);
    expect(Playback.muted.value, isTrue);
    open.value = true;
    await settle(tester);
    expect(Playback.muted.value, isFalse);
    open.value = false;
    await settle(tester);
    expect(Playback.muted.value, isTrue);
  });

  testWidgets('leaving Create asks first when something would be lost', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const PostPage())),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    }

    await open();
    await close();
    expect(find.byType(PostPage), findsNothing);
    await open();
    await tester.enterText(find.byType(TextField), 'hello');
    await close();
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
    await close();
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.byType(PostPage), findsNothing);
  });
}
