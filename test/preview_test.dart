import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/shop/shop_view.dart';
import 'package:myapp/sounds/sound.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/checkout_page.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/delivery_settings_page.dart';
import 'package:myapp/sounds/sound_library_page.dart';
import 'package:myapp/sounds/sound_page.dart';
import 'package:myapp/sounds/sound_preview.dart';
import 'package:myapp/sounds/sound_upload_page.dart';
import 'package:myapp/shop/shop_filters.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/shop/listing_form.dart';
import 'package:myapp/shop/item_page.dart';
import 'package:myapp/widgets/report_sheet.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/studio/photo_studio_page.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/app/app_shell.dart';
import 'package:myapp/pages/video_feed_page.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/pages/post_page.dart';
import 'package:myapp/widgets/storefront.dart';
import 'package:myapp/pages/story_viewer_page.dart';
import 'package:myapp/pages/create_story_page.dart';
import 'package:myapp/services/comment_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/widgets/comment_section.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'fake_player.dart';
import 'package:myapp/pages/discover_page.dart';
import 'package:myapp/pages/home_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/story_service.dart';
import 'package:myapp/widgets/main_logo_widget.dart';
import 'package:myapp/widgets/post_tile.dart';
import 'package:myapp/widgets/post_widget.dart';
import 'package:myapp/widgets/shop_bar.dart';
import 'package:myapp/widgets/skeleton.dart';
import 'package:myapp/widgets/stories_row.dart';

late List<int> png;
class _O extends HttpOverrides { @override HttpClient createHttpClient(SecurityContext? c) => _C(); }
class _C implements HttpClient { @override bool autoUncompress = true; @override Future<HttpClientRequest> getUrl(Uri u) async => _Q(); @override dynamic noSuchMethod(Invocation i) => null; }
class _Q implements HttpClientRequest { @override HttpHeaders get headers => _H(); @override Future<HttpClientResponse> close() async => _S(); @override dynamic noSuchMethod(Invocation i) => null; }
class _H implements HttpHeaders { @override dynamic noSuchMethod(Invocation i) => null; }
class _S extends Stream<List<int>> implements HttpClientResponse {
  @override int get statusCode => 200; @override int get contentLength => png.length;
  @override HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;
  @override StreamSubscription<List<int>> listen(void Function(List<int>)? d, {Function? onError, void Function()? onDone, bool? cancelOnError}) => Stream.value(png).listen(d, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override dynamic noSuchMethod(Invocation i) => null;
}
final _key = GlobalKey();
Future<void> snap(WidgetTester t, String name, Widget home, {Brightness b = Brightness.light, Future<void> Function()? after}) async {
  t.view.physicalSize = const Size(390, 844); t.view.devicePixelRatio = 1; t.view.padding = const FakeViewPadding(top: 47, bottom: 34);
  await t.pumpWidget(RepaintBoundary(key: _key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildAppTheme(b), home: home)));
  for (var i = 0; i < 6; i++) { await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80))); await t.pump(const Duration(milliseconds: 200)); }
  if (after != null) { await after(); for (var i = 0; i < 6; i++) { await t.pump(const Duration(milliseconds: 100)); } }
  for (dynamic e = t.takeException(); e != null; e = t.takeException()) { print('PREVIEW-ERROR $name ${e.toString().split('\n').first}'); }
  await t.runAsync(() async {
    final img = await (_key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
    final s = base64Encode((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    for (var i = 0; i < s.length; i += 4000) { print('IMG|$name|${s.substring(i, i + 4000 > s.length ? s.length : i + 4000)}'); }
  });
  await t.pumpWidget(const SizedBox()); await t.pump(const Duration(seconds: 5));
}
Map<String, dynamic> d(Map<String, dynamic> m) => {'type': 'main_post', 'authorId': 'ann', 'timestamp': Timestamp.fromDate(DateTime.now().subtract(const Duration(hours: 2))), 'likes': ['a', 'b', 'c'], 'commentCount': 12, 'mediaUrl': 'https://x.test/a.png', ...m};
final product = d({'type': 'product', 'productImageUrl': 'https://x.test/a.png', 'productName': 'Green work jacket, M', 'price': 45, 'currency': 'GBP', 'description': 'Heavy cotton, worn twice. Collected or posted, and I can send more pictures of the lining and the buttons if you ask.'});
void main() {
  setUpAll(() async {
    setupFirebaseCoreMocks(); await Firebase.initializeApp(); HttpOverrides.global = _O(); keepPhotosOnPhone = false; VideoPlayerPlatform.instance = FakePlayer();
    final r = ui.PictureRecorder(); final c = Canvas(r); c.drawColor(const Color(0xFFD9674A), BlendMode.src); c.drawRect(const Rect.fromLTWH(260, 160, 280, 480), Paint()..color = const Color(0xFF124F48)); c.drawCircle(const Offset(400, 400), 30, Paint()..color = const Color(0xFFE9C46A));
    png = (await (await r.endRecording().toImage(800, 800)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    final root = Platform.environment['FLUTTER_ROOT']!; final m = '$root/bin/cache/artifacts/material_fonts';
    Future<void> load(String f, List<String> ps) async { final l = FontLoader(f); for (final p in ps) { l.addFont(Future.value(ByteData.sublistView(File(p).readAsBytesSync()))); } await l.load(); }
    await load('Roboto', [for (final w in ['Regular', 'Medium', 'Bold']) '$m/Roboto-$w.ttf']); await load('MaterialIcons', ['$m/MaterialIcons-Regular.otf']);
    await load(AppText.displayFamily, ['assets/fonts/BricolageGrotesque.ttf']);
    final cup = json.decode(File('.dart_tool/package_config.json').readAsStringSync())['packages'].firstWhere((p) => p['name'] == 'cupertino_icons')['rootUri'] as String;
    await load('packages/cupertino_icons/CupertinoIcons', ['${Uri.parse(cup).toFilePath()}/assets/CupertinoIcons.ttf']);
  });
  Widget tabbed() => VideoFeedPage.tab(more: FeedController(() async => MergedPager([(a, __) async => a != null ? [] : [FeedPost(id: 'v', data: d({'type': 'video', 'media': [{'kind': 'video', 'url': 'https://x.test/v.mp4', 'poster': 'https://x.test/a.png', 'width': 1080, 'height': 1920}], 'caption': 'Doors at ten.'}))]], pageSize: 8)));
  Widget app(Widget top, List<Widget> b) => AppShell(signedIn: true, onSignIn: () {}, newActivity: ValueNotifier(true), pages: [Scaffold(appBar: AppBar(title: const MainLogoWidget(size: 27), centerTitle: false, actions: [IconButton(icon: const MarzIcon(MarzIcons.add, size: 26), onPressed: () {}), InboxIcon(unread: 3, onPressed: () {}), const SizedBox(width: 4)]), body: ListView(children: [top, ...b])), const SizedBox(), tabbed(), const SizedBox(), const SizedBox()]);
  final small = {'kind': 'photo', 'url': 'https://x.test/a.png', 'width': 1000, 'height': 700};
  List<Widget> feed() => [PostWidget(post: d({'type': 'product', 'media': [small], 'productName': 'Green work jacket, M', 'price': 45, 'currency': 'GBP', 'description': 'Heavy cotton.'}), postId: 'p'), PostWidget(post: d({'type': 'music', 'mediaUrl': null, 'musicUrl': 'https://x.test/a.mp3', 'title': 'Night drive', 'artist': 'Lo Waves'}), postId: 'm')];
  FeedPost it(String id, String name, num price, Map<String, dynamic> m) => FeedPost(id: id, data: d({'type': 'product', 'media': [small], 'productName': name, 'price': price, 'pricePence': (price * 100).round(), 'currency': 'GBP', 'category': 'clothing', 'condition': 'very_good', 'size': 'M', 'brand': 'Carhartt', 'colour': 'Green', 'parcel': 'small', 'stock': 1, 'status': 'active', ...m}));
  final items = [it('a', 'Green work jacket', 45, {}), it('b', 'Red leather boots', 62.5, {'category': 'shoes', 'size': '6'}), it('c', 'Mars print, A3', 18, {'category': 'prints', 'status': 'active'}), it('e', 'Wool scarf', 12, {'category': 'accessories'}), it('f', 'Silver ring', 30, {'category': 'jewellery'}), it('g', 'Desk lamp', 25, {'category': 'home'})];
  Widget shop() => Scaffold(body: SafeArea(child: Column(children: [const SizedBox(height: 56), CategoryBar(selected: DiscoverCategory.shop, onSelected: (_) {}), const SizedBox(height: 8), Expanded(child: ShopView(open: (f, q) => (a, n) async => a == null ? items : []))])));
  Widget item(bool own, String status) => Scaffold(appBar: AppBar(actions: [IconButton(icon: const MarzIcon(MarzIcons.share, size: 24), onPressed: () {}), IconButton(icon: const MarzIcon(MarzIcons.bookmark, on: false, size: 24), onPressed: () {})]), body: ListView(children: [ItemDetailsView(post: it('a', 'Green work jacket', 45, {'status': status, 'description': 'Heavy cotton, worn twice. I can send more photos of the lining.'}), isLiked: true, likeCount: 3, onLike: () {}, onComments: () {})]), bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: own ? SellerButtons(status: ItemStatus.values.byName(status), onEdit: () {}, onStatus: (_) {}) : BuyButtons(inCart: false, onCart: () {}, onBuy: () {}))));
  FeedPost so(String id, String t, String a, Map<String, dynamic> m) => FeedPost(id: id, data: {'title': t, 'artist': a, 'creatorId': 'ann', 'kind': 'beat', 'genre': 'lofi', 'moods': ['calm', 'dreamy'], 'seconds': 125, 'previewStart': 48, 'previewUrl': 'https://x.test/$id.m4a', 'waveform': [for (var i = 0; i < 100; i++) (30 + 50 * (i % 7) / 7 + (i > 38 && i < 65 ? 20 : 0)).round()], 'licence': 'creator', 'credit': '$t by $a', 'allowReuse': true, 'allowCommercial': false, 'maxClipSeconds': 30, 'status': 'live', ...m});
  final sounds = [so('a', 'Night drive', 'Lo Waves', {}), so('b', 'Red dust', 'Ann Adeyemi', {'genre': 'afrobeats', 'artworkUrl': 'https://x.test/a.png', 'seconds': 201}), so('c', 'Door slam', 'MarzNet library', {'kind': 'effect', 'genre': '', 'seconds': 2, 'licence': 'cc0'}), so('e', 'Rain on a tent', 'MarzNet library', {'kind': 'effect', 'genre': '', 'seconds': 28}), so('f', 'Sunday choir', 'Bayo', {'genre': 'soul', 'kind': 'music', 'seconds': 184})];
  Widget lib() => Scaffold(appBar: AppBar(title: const Text('Sounds'), actions: [TextButton.icon(onPressed: () {}, icon: const MarzIcon(MarzIcons.add, size: 22), label: const Text('Add')), const SizedBox(width: 8)]), body: Column(children: [FeedTabs(labels: const ['Browse', 'Saved', 'Recent', 'Yours'], selected: 0, onSelected: (_) {}), Expanded(child: SoundBrowser(preview: SoundPreview(), open: (_) => (a, n) async => a == null ? sounds : []))]));
  Widget one() => Scaffold(appBar: AppBar(actions: [IconButton(icon: const MarzIcon(MarzIcons.bookmark, on: false, size: 24), onPressed: () {})]), body: ListView(children: [SoundDetails(sound: Sound(sounds[0]), preview: SoundPreview(), showCreator: false), SoundControls(sound: Sound(sounds[0]), onChange: (_) {}, onDelete: () {})]));

  testWidgets('checkout', (t) => snap(t, 'checkout', CheckoutPage(postIds: const ['a'], book: _B(), sellerName: (_) async => 'lo.waves', price: (_, __) async => _q)));
  testWidgets('checkoutdark', (t) => snap(t, 'checkoutdark', CheckoutPage(postIds: const ['a'], book: _B(), sellerName: (_) async => 'lo.waves', price: (_, __) async => _q), b: Brightness.dark));
  testWidgets('delivery', (t) => snap(t, 'delivery', DeliverySettingsPage(watch: () => Stream.value(const {DeliveryMethod.royalMail: {'prices': {'letter': 179, 'small': 329}}, DeliveryMethod.local: {'feePence': 300}}))));
  testWidgets('local', (t) => snap(t, 'local', const DeliveryMethodPage(method: DeliveryMethod.local, saved: {'feePence': 300, 'miles': 3, 'districts': ['SE1', 'SE5'], 'minOrderPence': 1000, 'freeOverPence': 5000, 'days': [2, 4, 6], 'from': '10:00', 'to': '16:00', 'origin': {'postcode': 'SE15 4QN'}})));
  testWidgets('cartp', (t) => snap(t, 'cartp', Scaffold(appBar: AppBar(title: const Text('Cart')), body: CartView(onRemove: (_) {}, onCheckout: () {}, lines: [for (final (n, p) in [('Green work jacket', 2000), ('Tote bag', 1250)]) CartLine.fromPost(n, {'type': 'product', 'productName': n, 'price': p / 100, 'pricePence': p, 'currency': 'GBP', 'authorId': 'x'})]))));
}
class _B extends AddressBook { @override Stream<List<SavedAddress>> watch() => Stream.value([(id: 'h', address: const Address(name: 'Bea Example', line1: '1 High Street', town: 'London', postcode: 'SE5 8AB'))]); }
final _q = Quote(unavailable: const {}, sellers: [SellerQuote(sellerId: 's', items: const [(id: 'a', name: 'Green work jacket', pence: 2000)], itemsPence: 2000, feePence: 149, refusals: const [], options: [
  DeliveryOption(method: DeliveryMethod.local, pence: 300, earliest: DateTime(2026, 12, 29), latest: DateTime(2026, 12, 29), from: '10:00', to: '16:00'),
  DeliveryOption(method: DeliveryMethod.royalMail, pence: 329, earliest: DateTime(2026, 12, 29), latest: DateTime(2026, 12, 31)),
  DeliveryOption(method: DeliveryMethod.collection, pence: 0, earliest: DateTime(2026, 12, 29), latest: DateTime(2026, 12, 29), from: '10:00', to: '16:00', district: 'SE15')])]);
