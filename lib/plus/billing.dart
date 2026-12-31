import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:myapp/services/server.dart';

/// Something the store sells, with the price it shows for this person.
typedef StoreProduct = ({String id, String price});

/// Buys through the phone's own store, as Apple asks for anything digital.
/// Physical things keep going through Stripe.
abstract class Billing {
  /// Whether things can be bought on this phone.
  Future<bool> get ready;

  /// The products the store knows. One that is not set up there is missing.
  Future<Map<String, StoreProduct>> products(Set<String> ids);

  /// Starts to buy. How it ends comes through [news].
  Future<void> buy(String id, {required String token, required bool once});

  /// Asks the store for what was bought before.
  Future<void> restore();

  Stream<BillingNews> get news;
}

enum BillingStep { waiting, done, cancelled, failed }

typedef BillingNews = ({BillingStep step, String? problem});

class AppStoreBilling implements Billing {
  AppStoreBilling._();

  static final AppStoreBilling instance = AppStoreBilling._();

  static bool get _isApple =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  final _news = StreamController<BillingNews>.broadcast();
  StreamSubscription<List<PurchaseDetails>>? _purchases;
  final Map<String, ProductDetails> _products = {};

  @override
  Stream<BillingNews> get news => _news.stream;

  @override
  Future<bool> get ready async => _isApple && await InAppPurchase.instance.isAvailable();

  /// Listens from the moment someone is signed in, as the store can hand over
  /// a renewal, or a purchase that was cut off, at any time.
  void start() {
    if (!_isApple) return;
    _purchases ??= InAppPurchase.instance.purchaseStream.listen(
      (all) async {
        for (final one in all) {
          await _take(one);
        }
      },
      onError: (Object e) => debugPrint('The store went quiet: $e'),
    );
  }

  Future<void> _take(PurchaseDetails purchase) async {
    void say(BillingStep step, [String? problem]) => _news.add((step: step, problem: problem));
    switch (purchase.status) {
      case PurchaseStatus.pending:
        say(BillingStep.waiting);
        return;
      case PurchaseStatus.canceled:
        say(BillingStep.cancelled);
      case PurchaseStatus.error:
        debugPrint('The store refused: ${purchase.error?.code}');
        say(BillingStep.failed, 'The App Store could not do that. You were not charged.');
      case PurchaseStatus.purchased || PurchaseStatus.restored:
        try {
          await Server.confirmPurchase(purchase.verificationData.serverVerificationData);
          say(BillingStep.done);
        } on ServerException catch (e) {
          say(BillingStep.failed, e.message);
          // Left open, so the store hands it over again next time.
          return;
        } catch (e) {
          debugPrint('Could not confirm a purchase: $e');
          say(
            BillingStep.failed,
            'The App Store took your payment, but MarzNet did not hear about it. Open this page '
            'again in a moment, or press Restore purchases.',
          );
          return;
        }
    }
    if (purchase.pendingCompletePurchase) await InAppPurchase.instance.completePurchase(purchase);
  }

  @override
  Future<Map<String, StoreProduct>> products(Set<String> ids) async {
    if (!await ready) return const {};
    final found = await InAppPurchase.instance.queryProductDetails(ids);
    if (found.error != null) debugPrint('Could not load products: ${found.error!.code}');
    for (final product in found.productDetails) {
      _products[product.id] = product;
    }
    return {
      for (final product in found.productDetails)
        product.id: (id: product.id, price: product.price),
    };
  }

  @override
  Future<void> buy(String id, {required String token, required bool once}) async {
    final product = _products[id];
    if (product == null) throw StateError('That is not in the store.');
    final details = PurchaseParam(productDetails: product, applicationUserName: token);
    final store = InAppPurchase.instance;
    // Finished by hand, once the server has it.
    once
        ? await store.buyConsumable(purchaseParam: details, autoConsume: false)
        : await store.buyNonConsumable(purchaseParam: details);
  }

  @override
  Future<void> restore() => InAppPurchase.instance.restorePurchases();
}
