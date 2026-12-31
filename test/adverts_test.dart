import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/ads/adverts.dart';
import 'package:myapp/services/feed.dart';

FeedPost _post(String id, {bool promoted = false}) =>
    FeedPost(id: id, data: {'type': 'main_post', if (promoted) '_boost': 'b'});

String _shape(List<FeedPost> posts) => [
      for (final post in posts)
        post.type == advertPlace ? 'A' : post.data.containsKey('_boost') ? 'P' : '.',
    ].join();

class _Source implements AdvertSource {
  _Source({this.has = true});

  final bool has;
  int asked = 0;
  int gone = 0;

  @override
  Future<LoadedAdvert?> load({required bool dark}) async {
    asked++;
    return has
        ? LoadedAdvert(view: const Text('Buy socks'), height: 200, dispose: () => gone++)
        : null;
  }

  @override
  Future<bool> get hasChoices async => false;
  @override
  Future<void> openChoices() async {}
}

void main() {
  test('adverts keep their distance from each other and from promoted posts', () {
    final page = [for (var i = 0; i < 24; i++) _post('$i')];
    expect(_shape(withAdverts(page, every: 12)), '......A............A......');
    // The place moves on when something promoted is there.
    final busy = [for (var i = 0; i < 12; i++) _post('$i', promoted: i == 5 || i == 6)];
    expect(_shape(withAdverts(busy, every: 12)), '.....PP.A....');
    expect(_shape(withAdverts(page.sublist(0, 4), every: 12, before: 4)), '..A..');
    expect(withAdverts(const [], every: 12), isEmpty);
  });

  testWidgets('an advert says what it is, and is let go of', (tester) async {
    final source = _Source();
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: AdvertSlot(source: source, allowed: true))),
    );
    await tester.pumpAndSettle();
    expect(find.text('Advert from another company'), findsOneWidget);
    expect(find.text('Buy socks'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect((source.asked, source.gone), (1, 1));
  });

  testWidgets('no advert leaves no gap', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Column(children: [AdvertSlot(source: _Source(has: false), allowed: true)])),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(AdvertSlot)), Size.zero);
  });

  testWidgets('nothing is asked for while they are off', (tester) async {
    final source = _Source();
    await tester.pumpWidget(MaterialApp(home: AdvertSlot(source: source)));
    await tester.pumpAndSettle();
    expect(source.asked, 0);
    expect(Adverts.allowed, isFalse);
  });
}
