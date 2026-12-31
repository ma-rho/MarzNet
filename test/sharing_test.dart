import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/message_service.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/share_sheet.dart';
import 'package:myapp/widgets/shared_card.dart';

class _Messages extends MessageService {
  _Messages({this.people = const ['ann', 'ben', 'cat'], this.refuses = const {}});

  final List<String> people;
  Set<String> refuses;
  final sent = <(String, String, String, String)>[];
  int _ids = 0;

  @override
  String newId() => 'm${_ids++}';

  @override
  Future<List<String>> suggestions() async => people;

  @override
  Future<void> send({
    required String to,
    required String id,
    String text = '',
    SharedThing? shared,
    String? about,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (refuses.contains(to)) throw StateError('no');
    sent.add((to, id, text, shared!.id));
  }
}

Future<void> _pump(WidgetTester tester, Widget home, {double textScale = 1}) async {
  tester.view.physicalSize = const Size(320, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final now = DateTime(2026, 12, 30);

  test('people written to often or lately come first, then people followed', () {
    DateTime ago(int days) => now.subtract(Duration(days: days));
    final people = suggestPeople(
      recent: [(uid: 'today', at: now), (uid: 'often', at: ago(10)), (uid: 'old', at: ago(200))],
      written: const {'today': 2, 'often': 50, 'old': 1},
      following: const {'followed', 'old', 'shut'},
      blocked: const {'shut'},
      now: now,
    );
    expect(people, ['often', 'today', 'old', 'followed']);
  });

  Widget sheet(_Messages messages, {VoidCallback? outside}) => Scaffold(
        body: ShareSheet(
          thing: const SharedThing.post('p1'),
          me: 'me',
          messages: messages,
          outside: outside,
          loadPerson: (uid) async => (name: uid, imageUrl: null),
          find: (_) async => {'dee': (name: 'dee', imageUrl: null)},
        ),
      );

  testWidgets('a post goes to several people at once, with a message', (tester) async {
    final messages = _Messages();
    await _pump(tester, sheet(messages, outside: () {}), textScale: 1.6);
    expect(find.text('Share outside MarzNet'), findsOneWidget);
    await tester.tap(find.text('ann'));
    await tester.tap(find.text('ben'));
    await tester.pumpAndSettle();
    // A second tap takes someone off.
    await tester.tap(find.text('ben'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'de');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('dee'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, ' Look at this ');
    await tester.tap(find.text('Send to 2 people'));
    await tester.pump();
    // Pressing again while it sends does nothing.
    await tester.tap(find.byType(FilledButton), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 100));
    expect(messages.sent, [('ann', 'm0', 'Look at this', 'p1'), ('dee', 'm2', 'Look at this', 'p1')]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('someone who cannot be reached stays chosen, and nobody gets it twice', (tester) async {
    final messages = _Messages(refuses: {'ben'});
    await _pump(tester, sheet(messages));
    await tester.tap(find.text('ann'));
    await tester.tap(find.text('ben'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send to 2 people'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sent to 1'), findsOneWidget);
    messages.refuses = {};
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    // With the same ID as the first try.
    expect(messages.sent, [('ann', 'm0', '', 'p1'), ('ben', 'm1', '', 'p1')]);
  });

  testWidgets('a card opens the post, and says when it is gone', (tester) async {
    final opened = <String>[];
    Future<void> show(Future<SharedView?> Function() load) => _pump(
          tester,
          Scaffold(
            body: SharedCard(
              key: UniqueKey(),
              thing: const SharedThing.post('p1'),
              load: (_) => load(),
            ),
          ),
          textScale: 1.6,
        );
    await show(() async => (
          title: 'Green work jacket',
          by: 'ann',
          note: '£21.49',
          picture: null,
          icon: MarzIcons.bag,
          open: (BuildContext _) async => opened.add('p1'),
        ));
    expect(find.text('£21.49'), findsOneWidget);
    await tester.tap(find.text('Green work jacket'));
    expect(opened, ['p1']);
    await show(() async => null);
    expect(find.text('This is no longer available.'), findsOneWidget);
  });

  test('a card says what kind of post it is', () {
    FeedPost post(Map<String, dynamic> data) => FeedPost(
          id: 'p',
          data: {'authorId': 'ann', 'timestamp': Timestamp.fromDate(now), ...data},
        );
    SharedView view(Map<String, dynamic> data) => viewOfPost(post(data), 'ann');
    final item = view(const {
      'type': 'product', 'productName': 'Jacket', 'price': 45, 'currency': 'GBP', 'status': 'sold',
    });
    expect((item.title, item.note, item.icon), ('Jacket', 'Sold', MarzIcons.bag));
    expect(view(const {'type': 'video', 'caption': ''}).title, 'Video');
    final song = view(const {'type': 'music', 'title': 'Night drive', 'artist': 'Lo Waves'});
    expect((song.title, song.note), ('Night drive', 'Lo Waves'));
    expect(SharedThing.of(const {'shared': {'kind': 'post', 'id': 'x'}})?.id, 'x');
    expect(SharedThing.of(const {'shared': {'kind': 'order', 'id': 'x'}}), isNull);
    expect(SharedThing.of(const {'text': 'x'}), isNull);
  });
}
