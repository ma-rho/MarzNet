import 'package:flutter/material.dart';
import 'package:myapp/shop/address_page.dart';
import 'package:myapp/shop/delivery_settings_page.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/selling_page.dart';
import 'package:myapp/widgets/orbit.dart';

/// Orders, deliveries, notifications and help.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          children: const [
            _Entry(
              icon: Icon(Icons.receipt_long_outlined),
              title: 'Orders',
              note: 'What you buy and sell',
              page: OrdersPage(),
            ),
            _Entry(
              icon: Icon(Icons.local_shipping_outlined),
              title: 'Live tracking',
              note: 'Deliveries on their way',
              page: _NothingYet(
                title: 'Live tracking',
                message: 'Deliveries on their way to you will be here.',
              ),
            ),
            _Entry(
              icon: Icon(Icons.place_outlined),
              title: 'Addresses',
              note: 'Where you want things sent',
              page: AddressesPage(),
            ),
            _Entry(
              icon: Icon(Icons.storefront_outlined),
              title: 'Selling',
              note: 'Sign up to sell, and get paid',
              page: SellingPage(),
            ),
            _Entry(
              icon: Icon(Icons.inventory_2_outlined),
              title: 'Delivery options',
              note: 'How you deliver what you sell',
              page: DeliverySettingsPage(),
            ),
            _Entry(
              icon: Icon(Icons.notifications_none),
              title: 'Notifications',
              note: 'What MarzNet tells you about',
              page: NotificationsPage(),
            ),
            _Entry(
              icon: Icon(Icons.help_outline),
              title: 'Help',
              page: _NothingYet(title: 'Help', message: 'Help will be here soon.'),
            ),
          ],
        ),
      );
}

class _Entry extends StatelessWidget {
  const _Entry({required this.icon, required this.title, this.note, required this.page});

  final Widget icon;
  final String title;
  final String? note;
  final Widget page;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: icon,
        title: Text(title),
        subtitle: note == null ? null : Text(note!),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => page),
        ),
      );
}

class _NothingYet extends StatelessWidget {
  const _NothingYet({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: EmptyState(title: 'Nothing here yet', message: message),
      );
}

/// What MarzNet always sends. Choices join it with the first optional message.
class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final quiet = TextStyle(
      fontSize: 15,
      height: 1.45,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    Widget part(String title, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 6),
              Text(text, style: quiet),
            ],
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          part(
            'Your account',
            'MarzNet emails you, and shows a message under Activity, when your account is opened '
                'on a new device or your sign-in details change. These keep your account safe, so '
                'they are always on.',
          ),
          part(
            'News and offers',
            'MarzNet does not send any. If that changes, they will be off until you turn them on '
                'here.',
          ),
        ],
      ),
    );
  }
}
