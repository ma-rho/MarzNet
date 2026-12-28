import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/chat_page.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/label.dart';
import 'package:myapp/shop/locker.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

typedef OrderItem = ({String name, int pence, String? photo});

/// What one person bought from one seller. Only the server writes these.
class Order {
  const Order({
    this.id = '',
    required this.number,
    required this.buyerId,
    required this.sellerId,
    required this.items,
    required this.itemsPence,
    required this.feePence,
    required this.deliveryPence,
    required this.sellerPence,
    this.delivery,
    this.deliverTo,
    this.locker,
    this.handover,
    this.trackingNumber,
    this.trackingUrl,
    this.at,
  });

  factory Order.read(Map<String, dynamic> data, {String id = ''}) {
    int pence(Object? value) => value is num ? value.toInt() : 0;
    final items = data['items'];
    final to = data['deliverTo'];
    final at = data['createdAt'];
    final locker = data['locker'];
    final tracking = data['tracking'];
    final link = tracking is Map ? Uri.tryParse('${tracking['url']}') : null;
    return Order(
      id: id,
      number: '${data['number']}',
      buyerId: '${data['buyerId']}',
      sellerId: '${data['sellerId']}',
      items: [
        if (items is List)
          for (final item in items.whereType<Map<Object?, Object?>>())
            (
              name: '${item['name']}',
              pence: pence(item['pence']),
              photo: item['photo'] is String ? item['photo'] as String : null,
            ),
      ],
      itemsPence: pence(data['itemsPence']),
      feePence: pence(data['feePence']),
      deliveryPence: pence(data['deliveryPence']),
      sellerPence: pence(data['sellerPence']),
      delivery: DeliveryOption.read(data['delivery']),
      deliverTo: to is Map ? Address.read(Map<String, dynamic>.from(to)) : null,
      locker: locker is Map ? Locker.read(locker) : null,
      handover: Handover.values.asNameMap()['${data['handover']}'],
      trackingNumber: tracking is Map ? '${tracking['number']}' : null,
      trackingUrl: link != null && link.isScheme('https') ? link : null,
      at: at is Timestamp ? at.toDate() : null,
    );
  }

  final String id;
  final String number;
  final String buyerId;
  final String sellerId;
  final List<OrderItem> items;
  final int itemsPence;
  final int feePence;
  final int deliveryPence;

  /// What the seller is paid. It includes delivery when they pay for that.
  final int sellerPence;
  final DeliveryOption? delivery;

  /// Null when the buyer collects it, from the seller or a locker.
  final Address? deliverTo;
  final Locker? locker;

  /// How the seller gives it to the carrier. Null until there is a label.
  final Handover? handover;
  final String? trackingNumber;
  final Uri? trackingUrl;
  final DateTime? at;

  int get totalPence => itemsPence + feePence + deliveryPence;

  String get title => switch (items) {
        [] => 'Order $number',
        [final only] => only.name,
        [final first, ...final rest] => '${first.name} and ${rest.length} more',
      };

  bool get isCollected => delivery?.method == DeliveryMethod.collection;

  String status({required bool selling}) => selling
      ? (isCollected ? 'Agree a time with the buyer' : 'Ready for you to send')
      : (isCollected ? 'Agree a time with the seller' : 'Waiting for the seller to send it');
}

/// What someone bought and sold.
class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key, this.watch = _mine});

  final Stream<List<Order>> Function({required bool selling}) watch;

  static Stream<List<Order>> _mine({required bool selling}) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return Stream.value(const []);
    return FirebaseFirestore.instance
        .collection('orders')
        .where(selling ? 'sellerId' : 'buyerId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots()
        .map((list) => [for (final doc in list.docs) Order.read(doc.data(), id: doc.id)]);
  }

  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Orders'),
            bottom: const TabBar(tabs: [Tab(text: 'Bought'), Tab(text: 'Sold')]),
          ),
          body: TabBarView(
            children: [
              _OrderList(watch: widget.watch, selling: false),
              _OrderList(watch: widget.watch, selling: true),
            ],
          ),
        ),
      );
}

class _OrderList extends StatefulWidget {
  const _OrderList({required this.watch, required this.selling});

  final Stream<List<Order>> Function({required bool selling}) watch;
  final bool selling;

  @override
  State<_OrderList> createState() => _OrderListState();
}

class _OrderListState extends State<_OrderList> {
  late final _orders = widget.watch(selling: widget.selling);

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: _orders,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            debugPrint('Could not load orders: ${snapshot.error}');
            return const EmptyState(
              title: 'Your orders could not be loaded',
              message: 'Check your connection, then open this again.',
            );
          }
          final orders = snapshot.data;
          if (orders == null) return const Center(child: OrbitLoader(size: 48));
          if (orders.isEmpty) {
            return EmptyState(
              title: 'Nothing here yet',
              message: widget.selling
                  ? 'What people buy from you will be here.'
                  : 'What you buy will be here.',
            );
          }
          return ListView.separated(
            itemCount: orders.length,
            separatorBuilder: (_, __) => const Divider(indent: 88),
            itemBuilder: (context, index) {
              final order = orders[index];
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: _ItemPhoto(order.items.firstOrNull?.photo),
                title: Text(order.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(order.status(selling: widget.selling)),
                trailing: Text(
                  pounds(widget.selling ? order.sellerPence : order.totalPence),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => OrderPage(order: order, selling: widget.selling),
                  ),
                ),
              );
            },
          );
        },
      );
}

class _ItemPhoto extends StatelessWidget {
  const _ItemPhoto(this.url);

  final String? url;

  @override
  Widget build(BuildContext context) {
    final blank = ColoredBox(color: Theme.of(context).colorScheme.surfaceContainer);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: SizedBox.square(
        dimension: 56,
        child: url == null
            ? blank
            : Image(
                image: networkPhoto(url!, width: 168),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => blank,
              ),
      ),
    );
  }
}

/// One order. The address is only shown: nobody can change it.
class OrderPage extends StatelessWidget {
  const OrderPage({super.key, required this.order, required this.selling});

  final Order order;
  final bool selling;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant);
    Widget heading(String words) => Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 6),
          child: Semantics(
            header: true,
            child: Text(words, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
        );
    Widget line(String label, String value, {bool strong = false}) {
      final style = TextStyle(fontSize: 16, fontWeight: strong ? FontWeight.w700 : null);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(label, style: style)),
              const SizedBox(width: 12),
              Text(value, style: style),
            ],
          ),
        ),
      );
    }

    final delivery = order.delivery;
    final to = order.deliverTo;
    return Scaffold(
      appBar: AppBar(title: Text('Order ${order.number}')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            order.status(selling: selling),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            selling
                ? 'Your money is released after the buyer has the order.'
                : 'The seller is paid only after you have your order.',
            style: quiet,
          ),
          if (order.at case final at?)
            Text('Ordered ${DateFormat('EEEE d MMMM').format(at)}', style: quiet),
          const SizedBox(height: 16),
          for (final item in order.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  _ItemPhoto(item.photo),
                  const SizedBox(width: 12),
                  Expanded(child: Text(item.name, style: const TextStyle(fontSize: 16))),
                  const SizedBox(width: 12),
                  Text(pounds(item.pence), style: const TextStyle(fontSize: 16)),
                ],
              ),
            ),
          heading('Delivery'),
          if (delivery != null) ...[
            Text(delivery.label, style: const TextStyle(fontSize: 16)),
            Text(delivery.when, style: quiet),
          ],
          if (to != null) ...[
            const SizedBox(height: 10),
            Text(to.name, style: const TextStyle(fontSize: 16)),
            Text(to.place, style: const TextStyle(fontSize: 16, height: 1.4)),
            if (to.note.isNotEmpty) Text(to.note, style: quiet),
          ],
          if (order.locker case final locker?) ...[
            const SizedBox(height: 10),
            Text(locker.name, style: const TextStyle(fontSize: 16)),
            Text(locker.place, style: const TextStyle(fontSize: 16, height: 1.4)),
          ],
          if (order.trackingUrl case final url?)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => launchUrl(url, mode: LaunchMode.externalApplication),
                child: const Text('Track this parcel'),
              ),
            ),
          if (selling && delivery != null && delivery.method.isLive) ...[
            heading('Send it'),
            SendParcel(
              orderId: order.id,
              method: delivery.method,
              handover: order.handover,
              trackingNumber: order.trackingNumber,
            ),
          ],
          heading(selling ? 'You receive' : 'You paid'),
          if (selling) ...[
            line('Items', pounds(order.itemsPence)),
            if (order.sellerPence > order.itemsPence)
              line('For delivery', pounds(order.sellerPence - order.itemsPence)),
            line('Total', pounds(order.sellerPence), strong: true),
          ] else ...[
            line('Items', pounds(order.itemsPence)),
            line('Buyer fee', pounds(order.feePence)),
            line('Delivery', order.deliveryPence == 0 ? 'Free' : pounds(order.deliveryPence)),
            line('Total', pounds(order.totalPence), strong: true),
          ],
          const SizedBox(height: 24),
          OutlinedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatPage(otherUserId: selling ? order.buyerId : order.sellerId),
              ),
            ),
            child: Text(selling ? 'Message the buyer' : 'Message the seller'),
          ),
        ],
      ),
    );
  }
}

/// Shown once a payment went through.
class OrderPlacedPage extends StatelessWidget {
  const OrderPlacedPage({super.key, this.orders = 1});

  final int orders;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              children: [
                Expanded(
                  child: EmptyState(
                    title: orders == 1 ? 'Order confirmed' : '$orders orders confirmed',
                    message: '${orders == 1 ? 'The seller has' : 'The sellers have'} been told. '
                        'They are paid only after you have your order.',
                  ),
                ),
                PrimaryButton(
                  label: orders == 1 ? 'See your order' : 'See your orders',
                  onPressed: () => Navigator.of(context).pushReplacement(
                    MaterialPageRoute<void>(builder: (_) => const OrdersPage()),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
