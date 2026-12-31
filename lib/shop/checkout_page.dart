import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_stripe/flutter_stripe.dart' show PlatformButtonType, PlatformPayButton;
import 'package:myapp/services/people.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/account_details.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/address_page.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/locker.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/payment.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// Where someone chooses an address and delivery, and sees the whole price.
class CheckoutPage extends StatefulWidget {
  const CheckoutPage({
    super.key,
    required this.postIds,
    this.book = const AddressBook(),
    this.price = Server.priceBasket,
    this.sellerName = _nameOf,
    this.till = const Till(),
    this.appleButton = _appleButton,
    this.onBought = _emptyCart,
    this.lockers = Server.findLockers,
    this.mobile = _savedMobile,
  });

  final List<String> postIds;
  final AddressBook book;
  final Future<Quote> Function(List<String> postIds, String? addressId) price;
  final Future<String> Function(String uid) sellerName;
  final Till till;

  /// Apple's own button, which has to look exactly as Apple draws it.
  final Widget Function(VoidCallback onPressed) appleButton;

  static Widget _appleButton(VoidCallback onPressed) => SizedBox(
        height: 52,
        child: PlatformPayButton(
          type: PlatformButtonType.checkout,
          borderRadius: 12,
          onPressed: onPressed,
        ),
      );
  final Future<List<Locker>> Function(String addressId) lockers;

  /// The number on this person's account, to start with.
  final Future<String> Function() mobile;

  static Future<String> _savedMobile() => const AccountDetails().phone();

  /// Told which items were paid for.
  final Future<void> Function(List<String> postIds) onBought;

  static Future<void> _emptyCart(List<String> postIds) => Future.wait([
        for (final id in postIds)
          if (PostList.cart.contains(id)) PostList.cart.remove(id),
      ]);

  static Future<String> _nameOf(String uid) async => (await People.instance.load(uid)).name;

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  late final _addresses = widget.book.watch();
  final _names = <String, Future<String>>{};

  /// What each seller's part is sent with, once chosen by hand.
  final _chosen = <String, DeliveryMethod>{};

  /// Where InPost takes it, once chosen.
  LockerChoice? _locker;

  String? _addressId;
  Address? _address;
  bool _started = false;

  Quote? _quote;
  String? _error;

  /// Whether a payment is under way, and what to say about the last one.
  bool _paying = false;
  String? _payError;

  /// Goes up with each request, so a slow old answer cannot replace a new one.
  int _asked = 0;

  Future<void> _ask() async {
    final mine = ++_asked;
    setState(() {
      _quote = null;
      _error = null;
    });
    try {
      final quote = await widget.price(widget.postIds, _addressId);
      if (mounted && mine == _asked) {
        setState(() => _quote = quote);
        _lookForApplePay(quote);
      }
    } catch (e) {
      debugPrint('Could not price the basket: $e');
      if (!mounted || mine != _asked) return;
      setState(
        () => _error = e is ServerException
            ? e.message
            : 'The price could not be worked out. Check your connection, then try again.',
      );
    }
  }

  /// Follows the address book: starts with the address used last, and prices
  /// again when the chosen one changes.
  void _follow(List<SavedAddress> addresses) {
    final chosen = addresses.where((saved) => saved.id == _addressId).firstOrNull ??
        addresses.firstOrNull;
    final changed = chosen?.id != _addressId || chosen?.address.postcode != _address?.postcode;
    _address = chosen?.address;
    // A locker near the old address is no use for a new one.
    if (changed) _locker = null;
    if (_started && !changed) return;
    _started = true;
    _addressId = chosen?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ask();
    });
  }

  Future<void> _chooseAddress() async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => AddressesPage(choosing: true, book: widget.book)),
    );
    if (id == null || !mounted || id == _addressId) return;
    // The address book has its details, and notices if the price may differ.
    setState(() {
      _addressId = id;
      _locker = null;
    });
  }

  Future<void> _chooseLocker() async {
    final mobile = _locker == null ? await widget.mobile() : null;
    if (!mounted) return;
    final choice = await Navigator.of(context).push<LockerChoice>(
      MaterialPageRoute(
        builder: (_) => LockerPage(
          find: () => widget.lockers(_addressId!),
          chosen: _locker,
          mobile: mobile,
        ),
      ),
    );
    if (choice != null && mounted) setState(() => _locker = choice);
  }

  bool _toLocker(SellerQuote seller) => _optionFor(seller)?.method == DeliveryMethod.inpost;

  /// What they chose, or the cheapest that comes to their door. Collecting it
  /// from the seller or a locker is only assumed when there is nothing else.
  DeliveryOption? _optionFor(SellerQuote seller) =>
      seller.options.where((one) => one.method == _chosen[seller.sellerId]).firstOrNull ??
      seller.options
          .where(
            (one) =>
                one.method != DeliveryMethod.collection && one.method != DeliveryMethod.inpost,
          )
          .firstOrNull ??
      seller.options.firstOrNull;

  int _totalOf(Quote quote) => quote.sellers.fold(
        0,
        (total, seller) =>
            total + seller.itemsPence + seller.feePence + (_optionFor(seller)?.pence ?? 0),
      );

  /// Whether to show Apple Pay's own button. Looked up once, with the first quote.
  bool _applePay = false;
  bool _looked = false;

  void _lookForApplePay(Quote quote) {
    if (_looked || quote.publicKey.isEmpty) return;
    _looked = true;
    widget.till.hasApplePay(quote.publicKey).then((has) {
      if (mounted && has) setState(() => _applePay = true);
    });
  }

  PaySummary _summary(Quote quote) {
    int sum(int Function(SellerQuote seller) of) =>
        quote.sellers.fold(0, (total, seller) => total + of(seller));
    return PaySummary(
      items: sum((seller) => seller.itemsPence),
      fee: sum((seller) => seller.feePence),
      delivery: sum((seller) => _optionFor(seller)?.pence ?? 0),
    );
  }

  Future<void> _pay(Quote quote, {bool withApplePay = false}) async {
    setState(() {
      _paying = true;
      _payError = null;
    });
    final postIds = [for (final seller in quote.sellers) for (final item in seller.items) item.id];
    final result = await widget.till.pay(
      postIds: postIds,
      addressId: _addressId,
      delivery: {
        for (final seller in quote.sellers) seller.sellerId: _optionFor(seller)!.method.id,
      },
      totalPence: _totalOf(quote),
      summary: _summary(quote),
      withApplePay: withApplePay,
      locker: quote.sellers.any(_toLocker) ? _locker : null,
      dark: Theme.of(context).brightness == Brightness.dark,
    );
    if (result.paid) {
      try {
        await widget.onBought(postIds);
      } catch (e) {
        debugPrint('Could not empty the cart: $e');
      }
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => OrderPlacedPage(orders: quote.sellers.length)),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _paying = false;
      _payError = result.message;
    });
    // Something may have been sold or changed price.
    if (result.message != null) await _ask();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_paying,
        child: Scaffold(
          appBar: AppBar(title: const Text('Checkout')),
          body: StreamBuilder(
            stream: _addresses,
            builder: (context, snapshot) {
              if (snapshot.data case final addresses?) {
                _follow(addresses);
              } else if (!snapshot.hasError) {
                return const Center(child: OrbitLoader(size: 48));
              } else {
                return const EmptyState(
                  title: 'Checkout could not be opened',
                  message: 'Check your connection, then try again.',
                );
              }
              return _body(context);
            },
          ),
        ),
      );

  Widget _body(BuildContext context) {
    final quote = _quote;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              ListTile(
                contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                leading: const Icon(Icons.place_outlined),
                title: Text(_address == null ? 'Add your address' : _address!.name),
                subtitle: Text(_address?.place ?? 'To see every way it can be delivered'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _paying ? null : _chooseAddress,
              ),
              const Divider(),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 16, height: 1.4),
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _ask, child: const Text('Try again')),
                    ],
                  ),
                )
              else if (quote == null)
                const Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: OrbitLoader(size: 48)),
                )
              else ...[
                for (final seller in quote.sellers)
                  _SellerPart(
                    quote: seller,
                    name: _names.putIfAbsent(
                      seller.sellerId,
                      () => widget.sellerName(seller.sellerId),
                    ),
                    chosen: _optionFor(seller),
                    onChosen: (method) {
                      if (!_paying) setState(() => _chosen[seller.sellerId] = method);
                    },
                    locker: _toLocker(seller)
                        ? ListTile(
                            leading: const Icon(Icons.grid_view_outlined),
                            title: Text(_locker?.locker.name ?? 'Choose a locker near you'),
                            subtitle: Text(
                              _locker?.locker.place ?? 'InPost texts you a code when it arrives',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: _paying ? null : _chooseLocker,
                          )
                        : null,
                  ),
                if (quote.unavailable.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Text(
                      quote.unavailable.length == 1
                          ? 'One item is left out: ${quote.unavailable.values.first}'
                          : '${quote.unavailable.length} items are left out, as they cannot be '
                              'bought now.',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
        if (quote != null && quote.sellers.isNotEmpty) _total(context, quote),
      ],
    );
  }

  Widget _total(BuildContext context, Quote quote) {
    final scheme = Theme.of(context).colorScheme;
    int sum(int Function(SellerQuote seller) of) =>
        quote.sellers.fold(0, (total, seller) => total + of(seller));
    final items = sum((seller) => seller.itemsPence);
    final fee = sum((seller) => seller.feePence);
    final small = sum((seller) => seller.smallPence);
    final delivery = sum((seller) => _optionFor(seller)?.pence ?? 0);
    final complete = quote.sellers.every((seller) => seller.options.isNotEmpty);
    final needsLocker = _locker == null && quote.sellers.any(_toLocker);
    Widget line(String label, String amount, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: strong ? 17 : 15,
                      fontWeight: strong ? FontWeight.w700 : null,
                    ),
                  ),
                ),
                Text(
                  amount,
                  style: TextStyle(
                    fontSize: strong ? 18 : 15,
                    fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        );
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              line('Items', pounds(items)),
              line('Buyer fee', pounds(fee - small)),
              if (small > 0)
                line('Small order fee, under ${pounds(Fees.current.smallUnderPence)}', pounds(small)),
              line('Delivery', complete ? (delivery == 0 ? 'Free' : pounds(delivery)) : 'Not set'),
              const SizedBox(height: 4),
              line(
                complete ? 'Total' : 'Total before delivery',
                pounds(items + fee + (complete ? delivery : 0)),
                strong: true,
              ),
              const SizedBox(height: 12),
              if (_payError case final error?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15, height: 1.4, color: scheme.error),
                    ),
                  ),
                ),
              // Above the other way to pay, as Apple asks, and only once there is
              // a total to agree to.
              if (_applePay && complete && !needsLocker) ...[
                AbsorbPointer(
                  absorbing: _paying,
                  child: widget.appleButton(() => _pay(quote, withApplePay: true)),
                ),
                const SizedBox(height: 10),
              ],
              PrimaryButton(
                label: !complete
                    ? 'Pay'
                    : needsLocker
                        ? 'Choose a locker'
                        : _applePay
                            ? 'Pay ${pounds(items + fee + delivery)} another way'
                            : 'Pay ${pounds(items + fee + delivery)}',
                busy: _paying,
                onPressed: !complete
                    ? null
                    : needsLocker
                        ? _chooseLocker
                        : () => _pay(quote),
              ),
              const SizedBox(height: 8),
              Text(
                kIsWeb
                    ? 'You pay on Stripe\u2019s page, with card, Apple Pay or Google Pay. The seller is '
                        'paid only after you have your order.'
                    : 'The seller is paid only after you have your order.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One seller's items, and how they can be delivered.
class _SellerPart extends StatelessWidget {
  const _SellerPart({
    required this.quote,
    required this.name,
    required this.chosen,
    required this.onChosen,
    this.locker,
  });

  final SellerQuote quote;
  final Future<String> name;
  final DeliveryOption? chosen;
  final ValueChanged<DeliveryMethod> onChosen;

  /// Which locker it goes to, when it goes to one.
  final Widget? locker;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 14, height: 1.4, color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
          child: FutureBuilder(
            future: name,
            builder: (context, snapshot) => Semantics(
              header: true,
              child: Text(
                'From ${snapshot.data ?? 'the seller'}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
        for (final item in quote.items)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(item.name, style: const TextStyle(fontSize: 16))),
                const SizedBox(width: 12),
                Text(pounds(item.pence), style: const TextStyle(fontSize: 16)),
              ],
            ),
          ),
        const SizedBox(height: 6),
        if (quote.options.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text(
              quote.refusals.isEmpty
                  ? 'This seller has not set up delivery yet.'
                  : 'This seller cannot deliver this to you yet.',
              style: const TextStyle(fontSize: 16),
            ),
          )
        else
          RadioGroup<DeliveryMethod>(
            groupValue: chosen?.method,
            onChanged: (method) {
              if (method != null) onChosen(method);
            },
            child: Column(
              children: [
                for (final option in quote.options)
                  RadioListTile<DeliveryMethod>(
                    value: option.method,
                    title: Text(option.label),
                    subtitle: Text(option.when),
                    secondary: Text(
                      option.price,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                  ),
              ],
            ),
          ),
        ?locker,
        for (final reason in quote.refusals)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(reason, style: quiet),
          ),
        const SizedBox(height: 14),
        const Divider(),
      ],
    );
  }
}
