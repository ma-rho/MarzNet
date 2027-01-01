import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/app/web_address.dart';
import 'package:myapp/main.dart';
import 'package:myapp/music/music.dart';
import 'package:myapp/music/music_item_page.dart';
import 'package:myapp/music/music_shop.dart';
import 'package:myapp/music/purchases_page.dart';
import 'package:myapp/music/sell_music_page.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/paid_page.dart';
import 'package:myapp/studio/video_maker.dart';
import 'package:myapp/web/wave_file.dart';
import 'package:myapp/web/web_video.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_player.dart';

const _site = 'https://marz.test';

Map<String, Object?> _licence(String id, String name, int pence) => {
      'id': id,
      'name': name,
      'short': 'For one song',
      'may': ['Sell up to 5,000 copies'],
      'mayNot': ['Sell the beat itself'],
      'pricePence': pence,
      'feePence': 148,
      'totalPence': pence + 148,
    };

Map<String, Object?> _beat([Map<String, Object?> more = const {}]) => {
      'id': 'abc',
      'title': 'Night Bus',
      'by': 'Marz',
      'kind': 'beat',
      'genre': 'drill',
      'bpm': 140,
      'key': 'F minor',
      'coverUrl': '',
      'previewUrl': 'https://x.test/p.m4a',
      'waveform': [10, 50, 100],
      'licences': [_licence('basic', 'Basic lease', 2000), _licence('exclusive', 'Exclusive', 30000)],
      ...more,
    };

/// Answers like the server, and remembers what it was asked.
class _Server {
  _Server(this.answers);

  final Map<String, Object? Function(Map<String, dynamic> input)> answers;
  final asked = <(String, Map<String, dynamic>)>[];

  Future<Map<String, dynamic>> ask(
    String endpoint,
    Map<String, dynamic> input, {
    Duration wait = Duration.zero,
  }) async {
    asked.add((endpoint, input));
    final answer = answers[endpoint]?.call(input) ?? const <String, Object?>{};
    if (answer is Exception) throw answer;
    return Map<String, dynamic>.from(answer as Map);
  }

  List<String> get names => [for (final (name, _) in asked) name];
}

Future<void> _pump(WidgetTester tester, Widget page, {Size size = const Size(420, 900)}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAppTheme(), home: page));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pump();
  await tester.tap(what);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() => VideoPlayerPlatform.instance = FakePlayer());

  testWidgets('the app opens on its first page, and pages open above it', (tester) async {
    await tester.pumpWidget(const MainApp(home: Scaffold(body: Text('First page'))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('First page'), findsOneWidget);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    expect(navigator.canPop(), isFalse);
    navigator.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/music'),
        builder: (_) => const Scaffold(body: Text('Second page')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Second page'), findsOneWidget);
  });

  group('addresses', () {
    test('are read without what comes before them', () {
      Uri? page(String address) => WebAddress.pageOf(Uri.parse(address));
      expect(page('$_site/app'), isNull);
      expect(page('$_site/app/'), isNull);
      expect('${page('$_site/app/music/item?id=abc')}', '/music/item?id=abc');
      expect('${page('http://localhost:8787/music/sell')}', '/music/sell');
    });

    test('open the right page, and nothing that a link made up', () {
      Widget? page(String address) => WebAddress.pageFor(Uri.parse(address));
      expect(page('/music'), isA<MusicShopPage>());
      expect((page('/music/item?id=abc')! as MusicItemPage).id, 'abc');
      expect((page('/music/purchases?paid=c1')! as PurchasesPage).paid, 'c1');
      expect((page('/paid?checkout=c1')! as PaidPage).checkoutId, 'c1');
      expect(page('/cart?stopped=c1'), isA<StoppedPayment>());
      expect(page('/orders'), isA<OrdersPage>());
      expect(page('/anything'), isNull);
      // Only what an ID can look like gets any further.
      expect(page('/music/item?id=../users/me'), isA<MusicShopPage>());
      expect(page('/paid?checkout=%3Cscript%3E'), isA<OrdersPage>());
    });

    test('that need an account wait for one', () {
      WebAddress.want(Uri.parse('/music/purchases'));
      expect(WebAddress.take(signedIn: false), isNull);
      expect(WebAddress.take(signedIn: true)?.$2, isA<PurchasesPage>());
      expect(WebAddress.take(signedIn: true), isNull, reason: 'it opens once');
    });
  });

  test('an item is read from the server, whatever is missing', () {
    final item = MusicItem.read(_beat())!;
    expect((item.kind, item.facts, item.price), (MusicKind.beat, 'Drill, 140 BPM, F minor', 'From £21.48'));
    expect(MusicItem.read(_beat({'licences': <Object>[]})), isNull);
    expect(MusicItem.read('x'), isNull);
    expect(MusicItem.read(null), isNull);
    expect('${MusicShop.inWebApp(Uri.parse(_site), '/music/sell')}', '$_site/app/music/sell');
  });

  testWidgets('the music shop narrows down, and loads more', (tester) async {
    final asked = <(String, MusicKind?, String?)>[];
    await _pump(
      tester,
      Scaffold(
        body: MusicBrowser(
          load: ({search = '', kind, genre, after, onlySite = false}) async {
            asked.add((search, kind, after));
            return (
              site: Uri.parse(_site),
              items: [
                for (var i = 0; i < 3; i++)
                  MusicItem.read(_beat({'id': '$after$i', 'title': 'Beat ${after ?? ''}$i'}))!,
              ],
              next: after == null ? 'p2' : null,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Beat 0'), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(asked.last, ('', null, 'p2'));
    expect(find.text('Beat p22', skipOffstage: false), findsOneWidget);
    await _tap(tester, find.text('Sample packs'));
    await tester.pumpAndSettle();
    expect(asked.any((one) => one.$2 == MusicKind.samples && one.$3 == null), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('someone chooses a licence, and pays at Stripe', (tester) async {
    final server = _Server({
      'digitalItem': (_) => _beat(),
      'buyDigital': (_) => {'url': 'https://checkout.stripe.com/c/1', 'checkoutId': 'c1'},
    });
    final opened = <Uri>[];
    await _pump(
      tester,
      MusicItemPage(
        id: 'abc',
        stopped: 'old1',
        ask: server.ask,
        goTo: opened.add,
        signedIn: () => true,
      ),
    );
    await tester.pumpAndSettle();
    expect(server.names, contains('cancelCheckout'), reason: 'what was held is free again');
    await _tap(tester, find.text('Exclusive').first);
    expect(find.text('Pay £301.48'), findsOneWidget);
    await _tap(tester, find.text('Pay £301.48'));
    expect(find.textContaining('full name'), findsWidgets);
    expect(opened, isEmpty);
    await tester.enterText(find.byType(TextField), 'Ann Adeyemi');
    await _tap(tester, find.text('Pay £301.48'));
    expect(server.asked.last.$2, {
      'id': 'abc',
      'licence': 'exclusive',
      'name': 'Ann Adeyemi',
      'totalPence': 30148,
    });
    expect(opened.single.host, 'checkout.stripe.com');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a visitor and the seller cannot pay', (tester) async {
    final server = _Server({'digitalItem': (_) => _beat()});
    await _pump(tester, MusicItemPage(id: 'abc', ask: server.ask, signedIn: () => false));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to buy it'), findsOneWidget);
    final own = _Server({'digitalItem': (_) => _beat({'mine': true})});
    await _pump(
      tester,
      MusicItemPage(key: UniqueKey(), id: 'abc', ask: own.ask, signedIn: () => true),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('your own item'), findsOneWidget);
    expect(find.textContaining('Pay £'), findsNothing);
  });

  testWidgets('files come after agreeing, and then each has a button', (tester) async {
    var opened = false;
    final saved = <Uri>[], pdfs = <String>[];
    final server = _Server({
      'openPurchase': (_) {
        opened = true;
        return null;
      },
      'getPurchase': (input) => input['file'] == 'licence'
          ? {'pdf': 'JVBERg==', 'name': 'licence.pdf'}
          : {'url': 'https://files.test/${input['file']}'},
    });
    MusicPurchase bought() => MusicPurchase.read({
          'orderId': 'o1',
          'number': 'ABC-1',
          'title': 'Night Bus',
          'kind': 'beat',
          'seller': 'Marz',
          'licence': 'Basic lease',
          'may': ['Sell up to 5,000 copies'],
          'mayNot': <String>[],
          'totalPence': 2148,
          'at': '2026-12-31T10:00:00.000Z',
          'until': '2027-01-14T10:00:00.000Z',
          'state': 'yours',
          'opened': opened,
          'files': ['mp3', 'wav'],
          'canCancel': !opened,
          'canReport': true,
        });
    await _pump(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, again) => PurchaseCard(
              purchase: bought(),
              consent: 'I want the files now.',
              ask: server.ask,
              onChanged: () async => again(() {}),
              save: saved.add,
              savePdf: (made) => pdfs.add(made['name'] as String),
            ),
          ),
        ),
      ),
    );
    expect(find.text('MP3'), findsNothing);
    await _tap(tester, find.text('Get my files'));
    expect(server.asked, isEmpty, reason: 'they have to agree first');
    await _tap(tester, find.text('I want the files now.'));
    await _tap(tester, find.text('Get my files'));
    expect(find.text('Cancel and get my money back'), findsNothing);
    await _tap(tester, find.text('WAV'));
    await _tap(tester, find.text('Licence (PDF)'));
    expect((saved.single.path, pdfs.single), ('/wav', 'licence.pdf'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a seller sees their items, and changes one', (tester) async {
    final server = _Server({
      'myDigital': (_) => {
            'open': true,
            'plus': true,
            'problem': null,
            'added': 2,
            'eachMonth': 20,
            'strikes': <Object>[],
            'strikesAllowed': 3,
            'licences': {
              for (final kind in ['beat', 'samples', 'presets'])
                kind: [_licence('basic', 'Basic lease', 0)],
            },
            'items': [
              {
                'id': 'abc',
                'title': 'Night Bus',
                'kind': 'beat',
                'status': 'live',
                'prices': {'basic': 2000},
                'sold': 1,
                'coverUrl': '',
                'matched': false,
              },
            ],
          },
      'changeDigital': (input) => input['prices'] == null
          ? null
          : const ServerException('Someone is buying this right now. Try again in half an hour.'),
    });
    await _pump(tester, SellMusicPage(ask: server.ask));
    await tester.pumpAndSettle();
    expect(find.text('For sale. Beat, 1 sale'), findsOneWidget);
    await _tap(tester, find.text('Pause'));
    expect(server.asked.any((one) => one.$2['status'] == 'paused'), isTrue);
    await _tap(tester, find.text('Change prices'));
    await tester.enterText(find.byType(TextField), '25.50');
    await _tap(tester, find.text('Save prices'));
    await tester.pumpAndSettle();
    expect(server.asked.last.$2['prices'], {'basic': 2550});
    expect(find.textContaining('Someone is buying this'), findsOneWidget);

    await _tap(tester, find.text('Add something new'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Add to the shop'));
    expect(find.text('Give it a title.'), findsOneWidget);
    await _tap(tester, find.text('Presets'));
    expect(find.text('Genre'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('prices are read as people type them', () {
    expect([for (final words in ['20', '£1,250.50', '0', 'abc', '']) penceIn(words)], [
      2000,
      125050,
      null,
      null,
      null,
    ]);
  });

  testWidgets('coming back from Stripe waits for the money, then empties the cart', (tester) async {
    var tries = 0;
    final server = _Server({
      'checkPayment': (_) => {'status': ++tries < 3 ? 'paying' : 'paid', 'items': ['a', 'b']},
    });
    final emptied = <List<String>>[];
    await _pump(
      tester,
      PaidPage(
        checkoutId: 'c1',
        ask: server.ask,
        pause: const Duration(milliseconds: 10),
        onBought: (items) async => emptied.add(items),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(emptied, [
      ['a', 'b'],
    ]);
    expect(find.text('Order confirmed'), findsOneWidget);
  });

  testWidgets('a payment that is not there yet is never called paid', (tester) async {
    final server = _Server({'checkPayment': (_) => {'status': 'paying'}});
    await _pump(
      tester,
      PaidPage(checkoutId: 'c1', ask: server.ask, pause: const Duration(milliseconds: 10)),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Order confirmed'), findsNothing);
    expect(find.textContaining('could not check your payment'), findsOneWidget);
  });

  test('part of a sound becomes a WAV file', () {
    final left = Float32List.fromList([for (var i = 0; i < 1000; i++) i < 500 ? 0.1 : -1.0]);
    final sound = SoundSamples(sides: [left, left], rate: 1000);
    expect(sound.length, const Duration(seconds: 1));
    expect((sound.shape(2).first, sound.shape(2).last), (10, 100));
    final file = sound.toWav(const Duration(milliseconds: 400), const Duration(milliseconds: 600));
    final data = ByteData.sublistView(file);
    expect(String.fromCharCodes(file.sublist(0, 4)), 'RIFF');
    expect((data.getUint16(22, Endian.little), data.getUint32(24, Endian.little)), (2, 1000));
    expect((file.length, data.getUint32(40, Endian.little)), (44 + 800, 800));
    expect(data.getInt16(44, Endian.little), closeTo(3277, 1));
    expect(data.getInt16(file.length - 2, Endian.little), -32767);
  });

  test('the server is told what the editor did, and nothing it did not', () {
    const VideoFrame frame = (x: 10, y: 0, width: 600, height: 800, outWidth: 600, outHeight: 800);
    Map<String, Object?> edit(Size size) => WebVideo.editOf(
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 4),
          muted: true,
          frame: frame,
          size: size,
          turns: 1,
          flipped: false,
          colours: null,
          cover: Duration.zero,
        );
    expect(edit(const Size(1000, 800))['crop'], {'x': 10, 'y': 0, 'width': 600, 'height': 800});
    final whole = edit(const Size(600, 800));
    expect(whole.containsKey('crop') || whole.containsKey('colours'), isFalse);
    expect((whole['startMs'], whole['endMs'], whole['turns']), (1000, 4000, 1));
  });
}
