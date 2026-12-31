import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:myapp/app/session.dart';
import 'package:myapp/music/music_item_page.dart';
import 'package:myapp/music/music_shop.dart';
import 'package:myapp/music/purchases_page.dart';
import 'package:myapp/music/sell_music_page.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/paid_page.dart';

/// The pages of the web app that have an address of their own, for links in
/// emails, for people who share an item, and for coming back from Stripe.
abstract final class WebAddress {
  /// Where to go once the app is ready, such as "/music/item?id=abc".
  static Uri? _wanted;

  /// Remembers the address that the browser opened. It comes before the app
  /// changes what the browser shows.
  static void remember() {
    if (kIsWeb) want(pageOf(Uri.base));
  }

  static void want(Uri? page) {
    _wanted = page;
    // Anyone can look around the music shop.
    if (page != null && pageFor(page) != null && !_needsAccount(page)) {
      AppSession.instance.guest = true;
    }
  }

  /// "https://marznet.example/app/music/item?id=abc" as "/music/item?id=abc".
  @visibleForTesting
  static Uri? pageOf(Uri address) {
    final parts = [...address.pathSegments.where((part) => part.isNotEmpty)];
    if (parts.firstOrNull == 'app') parts.removeAt(0);
    if (parts.isEmpty) return null;
    return Uri(
      path: '/${parts.join('/')}',
      queryParameters: address.queryParameters.isEmpty ? null : address.queryParameters,
    );
  }

  static bool _needsAccount(Uri page) =>
      page.path != '/music' && page.path != '/music/item';

  /// Null for an address that there is no page for.
  @visibleForTesting
  static Widget? pageFor(Uri page) {
    // These come from a link, so only what an ID can look like is used.
    String? id(String name) => switch (page.queryParameters[name]) {
          final value? when RegExp(r'^\w{1,40}$').hasMatch(value) => value,
          _ => null,
        };
    return switch (page.path) {
      '/music' => const MusicShopPage(),
      '/music/item' => switch (id('id')) {
          final item? => MusicItemPage(id: item, stopped: id('stopped')),
          null => const MusicShopPage(),
        },
      '/music/purchases' => PurchasesPage(paid: id('paid')),
      '/music/sell' => const SellMusicPage(),
      '/orders' => const OrdersPage(),
      '/cart' => switch (id('stopped')) {
          final checkout? => StoppedPayment(checkoutId: checkout),
          null => const CartPage(),
        },
      '/paid' => switch (id('checkout')) {
          final checkout? => PaidPage(checkoutId: checkout),
          null => const OrdersPage(),
        },
      _ => null,
    };
  }

  /// The page that was asked for, once, if this person may see it.
  static (Uri, Widget)? take({required bool signedIn}) {
    final page = _wanted;
    if (page == null || (!signedIn && _needsAccount(page))) return null;
    _wanted = null;
    final widget = pageFor(page);
    return widget == null ? null : (page, widget);
  }
}

/// Opens the page that the address asks for, above the app itself.
class OpenAddress extends StatefulWidget {
  const OpenAddress({super.key, required this.signedIn, required this.child});

  final bool signedIn;
  final Widget child;

  @override
  State<OpenAddress> createState() => _OpenAddressState();
}

class _OpenAddressState extends State<OpenAddress> {
  @override
  void initState() {
    super.initState();
    if (WebAddress.take(signedIn: widget.signedIn) case (final address, final page)) {
      // Without what only counts once, so opening it again does not repeat it.
      final keep = {
        for (final MapEntry(:key, :value) in address.queryParameters.entries)
          if (key == 'id') key: value,
      };
      final shown = Uri(path: address.path, queryParameters: keep.isEmpty ? null : keep);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            settings: RouteSettings(name: '$shown'),
            builder: (_) => page,
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
