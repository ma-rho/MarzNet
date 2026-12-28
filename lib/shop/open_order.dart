import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' hide Order;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/activity_service.dart';
import 'package:myapp/services/phone_alerts.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/widgets/orbit.dart';

/// Opens an order from its ID, as an alert or Activity gives it.
class OpenOrderPage extends StatefulWidget {
  const OpenOrderPage({super.key, required this.orderId, this.find = _find});

  final String orderId;

  /// The order, and whether this person is selling it.
  final Future<(Order, bool)?> Function(String id) find;

  static Future<(Order, bool)?> _find(String id) async {
    final doc = await FirebaseFirestore.instance.collection('orders').doc(id).get();
    final data = doc.data();
    if (data == null) return null;
    return (
      Order.read(data, id: id),
      data['sellerId'] == FirebaseAuth.instance.currentUser?.uid,
    );
  }

  @override
  State<OpenOrderPage> createState() => _OpenOrderPageState();
}

class _OpenOrderPageState extends State<OpenOrderPage> {
  late final _found = widget.find(widget.orderId);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _found,
        builder: (context, snapshot) {
          if (snapshot.data case (final order, final selling)) {
            return OrderPage(order: order, selling: selling);
          }
          return Scaffold(
            appBar: AppBar(title: const Text('Order')),
            body: snapshot.connectionState != ConnectionState.done
                ? const Center(child: OrbitLoader(size: 48))
                : const EmptyState(
                    title: 'This order could not be opened',
                    message: 'Check your connection, or that you are signed in to the right account.',
                  ),
          );
        },
      );
}

void openOrder(BuildContext context, String orderId) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => OpenOrderPage(orderId: orderId)),
    );

/// Sits around the signed-in app, and opens the order in an alert that was tapped.
class AlertListener extends StatefulWidget {
  const AlertListener({super.key, required this.child});

  final Widget child;

  @override
  State<AlertListener> createState() => _AlertListenerState();
}

class _AlertListenerState extends State<AlertListener> {
  StreamSubscription<String>? _opened;
  StreamSubscription<Object>? _arrived;

  @override
  void initState() {
    super.initState();
    final alerts = PhoneAlerts.instance;
    unawaited(alerts.check());
    if (!alerts.phone.canTry) return;
    _opened = alerts.phone.opened.listen((id) {
      if (mounted) openOrder(context, id);
    }, onError: _failed);
    _arrived = alerts.phone.arrived.listen((message) {
      // iPhones show it by themselves. Android leaves that to the app.
      unawaited(ActivityService.instance.load());
      final said = message.notification;
      if (!mounted || said == null || alerts.phone.isIPhone) return;
      final id = message.data['orderId'];
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${said.title}\n${said.body}'),
          duration: const Duration(seconds: 6),
          action: id is String
              ? SnackBarAction(label: 'Open', onPressed: () => openOrder(context, id))
              : null,
        ),
      );
    }, onError: _failed);
  }

  void _failed(Object e) => debugPrint('Could not follow alerts: $e');

  @override
  void dispose() {
    _opened?.cancel();
    _arrived?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
