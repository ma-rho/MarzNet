import 'dart:async';

import 'package:flutter/material.dart';
import 'package:myapp/music/music.dart' show Ask, textIn, wordsIn;
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/services/post_list.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/widgets/orbit.dart';

/// Back from Stripe's page after paying. Only the server knows whether the
/// money arrived, so it is asked.
class PaidPage extends StatefulWidget {
  const PaidPage({
    super.key,
    required this.checkoutId,
    this.ask = Server.ask,
    this.pause = const Duration(seconds: 2),
    this.onBought = _emptyCart,
  });

  final String checkoutId;
  final Ask ask;
  final Duration pause;
  final Future<void> Function(List<String> postIds) onBought;

  static Future<void> _emptyCart(List<String> postIds) => Future.wait([
        for (final id in postIds)
          if (PostList.cart.contains(id)) PostList.cart.remove(id),
      ]);

  @override
  State<PaidPage> createState() => _PaidPageState();
}

class _PaidPageState extends State<PaidPage> {
  bool _unsure = false;

  Future<void> _check() async {
    setState(() => _unsure = false);
    for (var tries = 0; tries < 6; tries++) {
      if (tries > 0) await Future<void>.delayed(widget.pause);
      if (!mounted) return;
      try {
        final answer = await widget.ask('checkPayment', {'checkoutId': widget.checkoutId});
        if (textIn(answer, 'status') != 'paid') continue;
        try {
          await widget.onBought(wordsIn(answer, 'items'));
        } catch (e) {
          debugPrint('Could not empty the cart: $e');
        }
        if (!mounted) return;
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/orders'),
            builder: (_) => const OrderPlacedPage(),
          ),
        );
        return;
      } catch (e) {
        debugPrint('Could not check a payment: $e');
      }
    }
    if (mounted) setState(() => _unsure = true);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Your payment')),
        body: _unsure
            ? EmptyState(
                title: 'We could not check your payment yet',
                message: 'If it went through, your order is under Orders. Look there before you '
                    'pay again.',
                actionLabel: 'Check again',
                onAction: _check,
              )
            : const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OrbitLoader(size: 48),
                    SizedBox(height: 20),
                    Text('Checking your payment', style: TextStyle(fontSize: 16)),
                  ],
                ),
              ),
      );
}

/// Back from Stripe's page without paying. The items go back to the shop, and
/// they are still in the cart.
class StoppedPayment extends StatefulWidget {
  const StoppedPayment({super.key, required this.checkoutId, this.ask = Server.ask});

  final String checkoutId;
  final Ask ask;

  @override
  State<StoppedPayment> createState() => _StoppedPaymentState();
}

class _StoppedPaymentState extends State<StoppedPayment> {
  @override
  void initState() {
    super.initState();
    widget.ask('cancelCheckout', {'checkoutId': widget.checkoutId}).then(
      (_) {},
      // The server lets go by itself after a while.
      onError: (Object e) => debugPrint('Could not cancel a checkout: $e'),
    );
  }

  @override
  Widget build(BuildContext context) => const CartPage();
}
