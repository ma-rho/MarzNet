import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/pages/photo_viewer_page.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/widgets/photo_carousel.dart';
import 'package:myapp/widgets/pinch_zoom.dart';

const _photos = [
  PostMedia(url: 'https://x.test/1.jpg', width: 1440, height: 1800),
  PostMedia(url: 'https://x.test/2.jpg', width: 1440, height: 1800),
  PostMedia(url: 'https://x.test/3.jpg', width: 1440, height: 1800),
];

/// Puts two fingers down around [centre] and spreads them.
Future<(TestGesture, TestGesture)> _spread(WidgetTester tester, Offset centre) async {
  final one = await tester.startGesture(centre - const Offset(0, 30), pointer: 7);
  final two = await tester.startGesture(centre + const Offset(0, 30), pointer: 8);
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await one.moveBy(const Offset(0, -10));
    await two.moveBy(const Offset(0, 10));
    await tester.pump();
  }
  return (one, two);
}

double _scaleOf(WidgetTester tester, Finder within) => tester
    .widgetList<Transform>(find.descendant(of: within, matching: find.byType(Transform)))
    .map((t) => t.transform.getMaxScaleOnAxis())
    .fold(1, (a, b) => a > b ? a : b);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('pinching in a list zooms, springs back and does not scroll', (tester) async {
    phone(tester);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final zooming = <bool>[];
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: [
              GestureDetector(
                onTap: () => taps++,
                child: PinchZoom(
                  lift: true,
                  onZooming: zooming.add,
                  child: const ColoredBox(color: Colors.teal, child: SizedBox(height: 400)),
                ),
              ),
              const SizedBox(height: 3000),
            ],
          ),
        ),
      ),
    );
    final (one, two) = await _spread(tester, const Offset(195, 200));
    expect(zooming, [true]);
    expect(_scaleOf(tester, find.byType(Overlay)), closeTo(3, 0.2));
    expect(scroll.offset, 0);
    await one.up();
    await two.up();
    await _settle(tester);
    expect(zooming, [true, false]);
    expect(_scaleOf(tester, find.byType(Overlay)), 1);
    expect(taps, 0);

    // One finger still taps and scrolls.
    await tester.tapAt(const Offset(195, 200));
    await tester.pump();
    expect(taps, 1);
    await tester.dragFrom(const Offset(195, 300), const Offset(0, -200));
    await _settle(tester);
    expect(scroll.offset, greaterThan(100));
    expect(zooming, hasLength(2));
  });

  testWidgets('a post photo opens full screen and comes back to the last one', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ListView(children: const [PhotoCarousel(photos: _photos)])),
      ),
    );
    await tester.tap(find.byType(PhotoCarousel));
    await _settle(tester);
    expect(find.byType(PhotoViewerPage), findsOneWidget);
    await tester.fling(find.byType(InteractiveViewer).first, const Offset(-300, 0), 1200);
    await _settle(tester);
    expect(find.text('2/3'), findsOneWidget);
    await tester.fling(find.byType(InteractiveViewer).first, const Offset(0, 300), 1200);
    await _settle(tester);
    expect(find.byType(PhotoViewerPage), findsNothing);
    expect(find.text('2/3'), findsOneWidget);
    tester.takeException();
  });

  testWidgets('full screen zooms with a double tap or a pinch, and pans', (tester) async {
    phone(tester);
    await tester.pumpWidget(const MaterialApp(home: PhotoViewerPage(photos: _photos)));
    await _settle(tester);
    const spot = Offset(195, 422);
    Matrix4 place() => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer).first)
        .transformationController!
        .value;
    Future<void> doubleTap() async {
      await tester.tapAt(spot);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(spot);
      await _settle(tester);
    }

    await doubleTap();
    expect(place().getMaxScaleOnAxis(), closeTo(2.5, 0.01));
    // Dragging looks around instead of turning the page or closing.
    final before = place().getTranslation().x;
    await tester.dragFrom(spot, const Offset(-120, 0));
    await _settle(tester);
    expect(place().getTranslation().x, lessThan(before - 50));
    expect(find.text('1/3'), findsOneWidget);
    await tester.dragFrom(spot, const Offset(0, 120));
    await _settle(tester);
    expect(find.byType(PhotoViewerPage), findsOneWidget);

    await doubleTap();
    expect(place().getMaxScaleOnAxis(), closeTo(1, 0.01));
    final (one, two) = await _spread(tester, spot);
    await one.up();
    await two.up();
    await _settle(tester);
    expect(place().getMaxScaleOnAxis(), greaterThan(1.5));
    expect(find.text('1/3'), findsOneWidget);
    tester.takeException();
  });
}
