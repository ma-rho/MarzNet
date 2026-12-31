import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/pages/photo_viewer_page.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/widgets/feed_video.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_player.dart';

String _url(String id) => 'https://x.test/$id.mp4';

FeedPost _video(String id) => FeedPost(
      id: id,
      data: {
        'type': 'video',
        'caption': 'Video $id',
        'media': [
          {'kind': 'video', 'url': _url(id), 'width': 1080, 'height': 1920},
        ],
      },
    );

FeedController _feed(List<String> ids) => FeedController(
      () async => MergedPager([
        (after, _) async => after == null ? [for (final id in ids) _video(id)] : [],
      ], pageSize: 8),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late FakePlayer player;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  setUp(() {
    VideoPlayerPlatform.instance = player = FakePlayer();
    Playback.muted.value = true;
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> play(WidgetTester tester, String id, {int times = 1}) async {
    for (var i = 0; i < times; i++) {
      expect(player.isPlaying(_url(id)), isTrue, reason: '$id, play ${i + 1}');
      player.moveTo(_url(id), 9);
      await _settle(tester);
      player.moveTo(_url(id), 0);
      await _settle(tester);
    }
    await _settle(tester);
  }

  Future<void> orbit(WidgetTester tester, {List<String> theirs = const ['x', 'y']}) async {
    phone(tester);
    final forYou = _feed(['a', 'b', 'c']), following = _feed(theirs);
    addTearDown(forYou.dispose);
    addTearDown(following.dispose);
    await tester.pumpWidget(
      MaterialApp(home: VideoFeedPage.tab(more: forYou, following: following)),
    );
    await _settle(tester);
  }

  double shown(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(of: find.text('Following'), matching: find.byType(AnimatedOpacity)).first,
      )
      .opacity;

  testWidgets('Orbit moves on after three plays, one video at a time', (tester) async {
    await orbit(tester);
    await play(tester, 'a', times: 2);
    expect(player.isPlaying(_url('a')), isTrue);
    await play(tester, 'a');
    expect(player.isPlaying(_url('a')), isFalse);
    expect(player.isPlaying(_url('b')), isTrue);
    expect(player.playing, hasLength(1));
  });

  testWidgets('touching a video starts its three plays again', (tester) async {
    await orbit(tester);
    await play(tester, 'a', times: 2);
    // Pause, then go on.
    await tester.tapAt(const Offset(150, 300));
    await tester.pump(const Duration(milliseconds: 400));
    expect(player.isPlaying(_url('a')), isFalse);
    await tester.tapAt(const Offset(150, 300));
    await _settle(tester);
    await play(tester, 'a', times: 2);
    expect(player.isPlaying(_url('a')), isTrue);
    await play(tester, 'a');
    expect(player.isPlaying(_url('b')), isTrue);
  });

  testWidgets('a paused video, or one under something else, is never left', (tester) async {
    await orbit(tester);
    await play(tester, 'a', times: 2);
    final context = tester.element(find.byType(VideoFeedPage));
    showModalBottomSheet<void>(context: context, builder: (_) => const SizedBox(height: 200)).ignore();
    await _settle(tester);
    await play(tester, 'a');
    expect(player.isPlaying(_url('b')), isFalse);
    expect(find.text('Video a', findRichText: true), findsWidgets);
  });

  testWidgets('the feeds and the sound make way while a video plays', (tester) async {
    await orbit(tester);
    expect(shown(tester), 0);
    await tester.tap(find.text('Following'), warnIfMissed: false);
    await _settle(tester);
    // That tap reached the video instead, and paused it.
    expect(player.isPlaying(_url('a')), isFalse);
    expect(shown(tester), 1);
    expect(find.byType(Slider), findsOneWidget);
    await tester.tap(find.byType(MuteButton));
    await _settle(tester);
    expect(Playback.muted.value, isTrue, reason: 'Orbit starts with its sound on');

    await tester.tap(find.text('Following'));
    await _settle(tester);
    expect(player.isPlaying(_url('x')), isTrue);
    expect(player.playing, hasLength(1));
    expect(shown(tester), 0);
    await play(tester, 'x', times: 3);
    // It stays with the feed that was chosen.
    expect(player.isPlaying(_url('y')), isTrue);
  });

  testWidgets('following nobody with a video says so, with a way back', (tester) async {
    await orbit(tester, theirs: const []);
    await tester.tapAt(const Offset(150, 300));
    await _settle(tester);
    await tester.tap(find.text('Following'));
    await _settle(tester);
    expect(find.text('Nothing from people you follow'), findsOneWidget);
    await tester.tap(find.text('Go to For you'));
    await _settle(tester);
    expect(find.text('Nothing from people you follow'), findsNothing);
  });

  testWidgets('a screen reader always has the controls, and keeps its place', (tester) async {
    phone(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await orbit(tester);
    expect(player.isPlaying(_url('a')), isTrue);
    expect(shown(tester), 1);
    await play(tester, 'a', times: 3);
    expect(player.isPlaying(_url('b')), isFalse);
  });

  testWidgets('a video opened from Home closes with a swipe to the left', (tester) async {
    phone(tester);
    final more = _feed(['b']);
    addTearDown(more.dispose);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
    Future<void> open() async {
      Navigator.of(tester.element(find.text('Home', skipOffstage: false)))
          .push(MaterialPageRoute<void>(builder: (_) => VideoFeedPage(first: _video('a'), more: more)))
          .ignore();
      await _settle(tester);
    }

    await open();
    // A short pull springs back, and up still goes to the next.
    await tester.dragFrom(const Offset(300, 400), const Offset(-60, 0));
    await _settle(tester);
    expect(find.byType(VideoFeedPage), findsOneWidget);
    await tester.flingFrom(const Offset(200, 600), const Offset(0, -400), 1500);
    await _settle(tester);
    await _settle(tester);
    expect(player.isPlaying(_url('b')), isTrue);
    await tester.flingFrom(const Offset(350, 400), const Offset(-250, 0), 1200);
    await _settle(tester);
    expect(find.byType(VideoFeedPage), findsNothing);
    expect(player.playing, isEmpty);
  });

  testWidgets('one photo closes with a swipe to the left', (tester) async {
    phone(tester);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Home'))));
    openPhotos(tester.element(find.text('Home')), const [
      PostMedia(url: 'https://x.test/a.png', width: 800, height: 800),
    ]).ignore();
    await _settle(tester);
    expect(find.byType(PhotoViewerPage), findsOneWidget);
    await tester.flingFrom(const Offset(350, 422), const Offset(-300, 0), 1200);
    await _settle(tester);
    expect(find.byType(PhotoViewerPage), findsNothing);
    tester.takeException();
  });
}
