import 'package:flutter/foundation.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
// Stripe's package has moved to Flutter's new home for its design parts.
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/locker.dart';

/// What the server answers once items are held for someone to pay for.
typedef StartedPayment = ({String checkoutId, String clientSecret, String publicKey});

/// How paying went. Without a message, the person simply changed their mind.
typedef PayResult = ({bool paid, String? message});

/// Takes a payment, from holding the items to hearing that Stripe has the
/// money. Card details go straight to Stripe.
class Till {
  const Till({
    this.start = Server.startCheckout,
    this.show = _showForm,
    this.check = Server.checkPayment,
    this.cancel = Server.cancelCheckout,
    this.pause = const Duration(seconds: 2),
  });

  final Future<StartedPayment> Function({
    required List<String> postIds,
    required String? addressId,
    required Map<String, String> delivery,
    required int totalPence,
    LockerChoice? locker,
  }) start;

  /// Shows Stripe's form. False when the person closes it.
  final Future<bool> Function(StartedPayment payment, {required bool dark}) show;
  final Future<String> Function(String checkoutId) check;
  final Future<String> Function(String checkoutId) cancel;

  /// How long to wait before asking again.
  final Duration pause;

  Future<PayResult> pay({
    required List<String> postIds,
    required String? addressId,
    required Map<String, String> delivery,
    required int totalPence,
    required bool dark,
    LockerChoice? locker,
  }) async {
    final StartedPayment payment;
    try {
      payment = await start(
        postIds: postIds,
        addressId: addressId,
        delivery: delivery,
        totalPence: totalPence,
        locker: locker,
      );
    } catch (e) {
      debugPrint('Could not start a payment: $e');
      return (
        paid: false,
        message: e is ServerException ? e.message : 'The payment could not be started.',
      );
    }

    String? problem;
    try {
      if (await show(payment, dark: dark)) return await _confirm(payment.checkoutId);
    } catch (e) {
      debugPrint('The payment form failed: $e');
      problem = 'The payment did not go through. Nothing was taken.';
    }
    try {
      // The server asks Stripe first, in case the money did arrive.
      if (await cancel(payment.checkoutId) == 'paid') return (paid: true, message: null);
    } catch (e) {
      // The server gives up on it by itself after half an hour.
      debugPrint('Could not cancel a checkout: $e');
      if (problem != null) problem = _unsure;
    }
    return (paid: false, message: problem);
  }

  static const _unsure =
      'MarzNet could not check your payment. Look in Settings, under Orders, before you pay again.';

  Future<PayResult> _confirm(String checkoutId) async {
    for (var tries = 0; tries < 5; tries++) {
      if (tries > 0) await Future<void>.delayed(pause);
      try {
        if (await check(checkoutId) == 'paid') return (paid: true, message: null);
      } catch (e) {
        debugPrint('Could not check a payment: $e');
      }
    }
    return (paid: false, message: _unsure);
  }

  /// From Apple, for members of its paid developer programme. Empty until then,
  /// and the form then leaves Apple Pay out.
  static const _appleMerchant = String.fromEnvironment('APPLE_MERCHANT_ID');

  static Future<bool> _showForm(StartedPayment payment, {required bool dark}) async {
    Stripe.publishableKey = payment.publicKey;
    if (_appleMerchant.isNotEmpty) Stripe.merchantIdentifier = _appleMerchant;
    await Stripe.instance.applySettings();
    await Stripe.instance.initPaymentSheet(
      paymentSheetParameters: SetupPaymentSheetParameters(
        paymentIntentClientSecret: payment.clientSecret,
        merchantDisplayName: 'MarzNet',
        style: dark ? ThemeMode.dark : ThemeMode.light,
        applePay: _appleMerchant.isEmpty
            ? null
            : const PaymentSheetApplePay(merchantCountryCode: 'GB'),
        googlePay: PaymentSheetGooglePay(
          merchantCountryCode: 'GB',
          currencyCode: 'GBP',
          testEnv: payment.publicKey.startsWith('pk_test_'),
        ),
      ),
    );
    try {
      await Stripe.instance.presentPaymentSheet();
      return true;
    } on StripeException catch (e) {
      if (e.error.code == FailureCode.Canceled) return false;
      rethrow;
    }
  }
}
