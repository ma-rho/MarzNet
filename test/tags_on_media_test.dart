import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/studio/tag_studio_page.dart';
import 'package:myapp/widgets/photo_carousel.dart';
import 'package:myapp/widgets/tag_layer.dart';

final _dot = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Person _person(String name) => (name: name, imageUrl: null);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  test('a place is kept as a share of the picture, and only while its tag is', () {
    const spot = TagSpot(
      id: 'ann',
      isPerson: true,
      x: 0.12345,
      y: 0.9,
      from: Duration(seconds: 1),
    );
    expect(spot.toMap(), {
      'kind': 'person',
      'id': 'ann',
      'media': 0,
      'x': 0.123,
      'y': 0.9,
      'from': 1000,
    });
    final post = {
      'taggedPeople': ['ann'],
      'productId': 'jacket',
      'spots': [
        spot.toMap(),
        {'kind': 'item', 'id': 'jacket', 'media': 0, 'x': 1, 'y': 0},
        {'kind': 'person', 'id': 'gone', 'media': 0, 'x': 0.1, 'y': 0.1},
        {'kind': 'person', 'id': 'ann', 'media': 0, 'x': 4, 'y': 0.1},
        'nonsense',
      ],
    };
    final spots = tagSpots(post);
    expect([for (final one in spots) one.id], ['ann', 'jacket']);
    expect(spots.first.isShown(Duration.zero), isFalse);
    expect(spots.first.isShown(const Duration(seconds: 2)), isTrue);
    expect(tagSpots(const {'taggedPeople': ['ann']}), isEmpty);
    expect(spot.moved(x: 1.4, y: -2).toMap(), containsPair('x', 1.0));
  });

  test('places follow the right part of a picture that is cut or has edges', () {
    // A tall video on a square card loses its top and bottom.
    const square = Size(400, 400);
    final tall = pictureIn(0.5, square, BoxFit.cover);
    expect(tall, const Rect.fromLTWH(0, -200, 400, 800));
    const middle = TagSpot(id: 'a', isPerson: true, x: 0.25);
    expect(spotIn(middle, tall, square), const Offset(100, 200));
    // What was cut off waits at the edge.
    expect(spotIn(middle.moved(y: 0), tall, square), const Offset(100, 22));
    // The same video whole, on a wide screen.
    final whole = pictureIn(0.5, const Size(800, 400), BoxFit.contain);
    expect(whole, const Rect.fromLTWH(300, 0, 200, 400));
    expect(spotIn(middle, whole, const Size(800, 400)), const Offset(350, 200));
  });

  test('taking a photo out moves the places after it', () {
    final tags = PostTags(
      people: {'ann': _person('Ann'), 'ben': _person('Ben')},
      spots: const [
        TagSpot(id: 'ann', isPerson: true),
        TagSpot(id: 'ben', isPerson: true, media: 2),
      ],
    ).withoutPhoto(0);
    expect(tags.spots.single.media, 1);
    expect(tags.spotsOn(1), isEmpty);
    expect(tags.copyWith(people: {}).toMap('me'), isEmpty);
  });

  testWidgets('tags on a photo show on their own photo', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const photos = [
      PostMedia(url: 'https://x.test/a.png', width: 800, height: 800),
      PostMedia(url: 'https://x.test/b.png', width: 800, height: 800),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: const [
              PhotoCarousel(
                photos: photos,
                spots: [
                  TagSpot(id: 'ann', isPerson: true, x: 0.25, y: 0.75),
                  TagSpot(id: 'ben', isPerson: true, media: 1),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.byType(TagMark), findsOneWidget);
    expect(tester.getCenter(find.byType(TagMark)), const Offset(100, 300));
    expect(tester.getSize(find.byType(TagMark)), const Size(44, 44));
    tester.takeException();
  });

  testWidgets('people are found, dragged into place, timed and previewed', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    PostTags? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await Navigator.of(context).push<PostTags>(
              MaterialPageRoute(
                builder: (_) => TagStudioPage(
                  tags: const PostTags(),
                  canvases: [
                    TagCanvas(still: _dot, length: const Duration(seconds: 10), video: '/none.mp4'),
                  ],
                  find: (_) async => {'ann': _person('Ann'), 'ben': _person('Ben')},
                  canTag: (people) async => {...people},
                  findItems: (_) async => const <FeedPost>[],
                ),
              ),
            ),
            child: const Text('Start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await _settle(tester);
    await tester.tap(find.text('People'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField), 'a');
    await _settle(tester);
    await tester.tap(find.text('Ann').first);
    await _settle(tester);
    await tester.tap(find.text('Tag 1'));
    await _settle(tester);
    expect(find.byType(TagMark), findsOneWidget);
    expect(find.text('Shows for the whole video'), findsOneWidget);

    final before = tester.getCenter(find.byType(TagMark));
    await tester.drag(find.byType(TagMark), const Offset(-60, 40));
    await _settle(tester);
    final after = tester.getCenter(find.byType(TagMark));
    expect(after.dx, lessThan(before.dx - 20));
    expect(after.dy, greaterThan(before.dy + 10));

    // It leaves before the end.
    final slider = tester.getRect(find.byType(RangeSlider));
    await tester.dragFrom(slider.centerRight - const Offset(24, 0), Offset(-slider.width / 2, 0));
    await _settle(tester);
    expect(find.textContaining('Shows from 0:00 to'), findsOneWidget);

    await tester.tap(find.byTooltip('Preview'));
    await _settle(tester);
    expect(find.text('Ann'), findsNothing);
    expect(find.byType(TagMark), findsOneWidget);
    await tester.tap(find.text('Done'));
    await _settle(tester);
    final spot = result!.spots.single;
    expect((spot.id, spot.isPerson, spot.from), ('ann', true, null));
    expect(spot.to, isNotNull);
    expect(spot.x, lessThan(0.5));
  });
}
