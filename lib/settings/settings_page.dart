import 'package:flutter/material.dart';
import 'package:myapp/services/email_choices.dart';
import 'package:myapp/services/phone_alerts.dart';
import 'package:myapp/settings/cases_page.dart';
import 'package:myapp/shop/address_page.dart';
import 'package:myapp/shop/delivery_settings_page.dart';
import 'package:myapp/shop/earnings_page.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/selling_page.dart';
import 'package:myapp/widgets/orbit.dart';

/// Orders, deliveries, notifications and help.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.staff = isStaff});

  final Future<bool> Function() staff;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          children: [
            const _Entry(
              icon: Icon(Icons.receipt_long_outlined),
              title: 'Orders',
              note: 'What you buy and sell',
              page: OrdersPage(),
            ),
            const _Entry(
              icon: Icon(Icons.local_shipping_outlined),
              title: 'Live tracking',
              note: 'Deliveries on their way',
              page: OrdersPage.onTheWay(),
            ),
            const _Entry(
              icon: Icon(Icons.place_outlined),
              title: 'Addresses',
              note: 'Where you want things sent',
              page: AddressesPage(),
            ),
            const _Entry(
              icon: Icon(Icons.storefront_outlined),
              title: 'Selling',
              note: 'Sign up to sell, and get paid',
              page: SellingPage(),
            ),
            const _Entry(
              icon: Icon(Icons.payments_outlined),
              title: 'Earnings',
              note: 'Your money, payments and invoices',
              page: EarningsPage(),
            ),
            const _Entry(
              icon: Icon(Icons.inventory_2_outlined),
              title: 'Delivery options',
              note: 'How you deliver what you sell',
              page: DeliverySettingsPage(),
            ),
            _Entry(
              icon: const Icon(Icons.notifications_none),
              title: 'Notifications',
              note: 'What MarzNet tells you about',
              page: NotificationsPage(),
            ),
            const _Entry(
              icon: Icon(Icons.help_outline),
              title: 'Help',
              page: _NothingYet(title: 'Help', message: 'Help will be here soon.'),
            ),
            _ForStaff(staff: staff),
          ],
        ),
      );
}

/// Shows only to MarzNet's staff.
class _ForStaff extends StatefulWidget {
  const _ForStaff({required this.staff});

  final Future<bool> Function() staff;

  @override
  State<_ForStaff> createState() => _ForStaffState();
}

class _ForStaffState extends State<_ForStaff> {
  late final _staff = widget.staff();

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _staff,
        builder: (context, snapshot) => snapshot.data != true
            ? const SizedBox()
            : const _Entry(
                icon: Icon(Icons.gavel_outlined),
                title: 'Problems to settle',
                note: 'For MarzNet staff',
                page: CasesPage(),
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
  NotificationsPage({super.key, PhoneAlerts? alerts, this.emails = const EmailChoices()})
      : alerts = alerts ?? PhoneAlerts.instance;

  final PhoneAlerts alerts;
  final EmailChoices emails;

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
          _PhoneAlertsChoice(alerts: alerts),
          _EmailSwitches(emails: emails),
          part(
            'Emails you always get',
            'Receipts, cancelled orders, refunds, decisions about problems, new sign-ins and '
                'changes to your sign-in details. They protect your money and your account, so '
                'they are always on.',
          ),
          part(
            'Activity',
            'Everything also shows under Activity in the app, whatever you choose here.',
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

/// One switch for each kind of email that can be turned off.
class _EmailSwitches extends StatefulWidget {
  const _EmailSwitches({required this.emails});

  final EmailChoices emails;

  @override
  State<_EmailSwitches> createState() => _EmailSwitchesState();
}

class _EmailSwitchesState extends State<_EmailSwitches> {
  /// The ones that are off, or null while that is not known.
  Set<EmailChoice>? _off;
  final _saving = <EmailChoice>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final off = await widget.emails.load();
      if (mounted) setState(() => _off = off);
    } catch (e) {
      debugPrint('Could not load email choices: $e');
      if (mounted) {
        setState(() => _error = 'Your choices could not be loaded. Check your connection, then open this again.');
      }
    }
  }

  Future<void> _change(EmailChoice choice, bool on) async {
    void show(bool on) => on ? _off!.remove(choice) : _off!.add(choice);
    setState(() {
      show(on);
      _saving.add(choice);
      _error = null;
    });
    try {
      await widget.emails.save(choice, on: on);
    } catch (e) {
      debugPrint('Could not save an email choice: $e');
      if (mounted) {
        setState(() {
          show(!on);
          _error = 'That could not be saved. Please try again.';
        });
      }
    }
    if (mounted) setState(() => _saving.remove(choice));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final off = _off;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: const Text(
              'Emails',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
          ),
          for (final choice in EmailChoice.values)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(choice.title, style: const TextStyle(fontSize: 16)),
              subtitle: Text(
                choice.note,
                style: TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant),
              ),
              value: off != null && !off.contains(choice),
              onChanged:
                  off == null || _saving.contains(choice) ? null : (on) => _change(choice, on),
            ),
          if (_error case final error?)
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(fontSize: 15, height: 1.45, color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

/// Alerts on this phone, which people turn on themselves.
class _PhoneAlertsChoice extends StatefulWidget {
  const _PhoneAlertsChoice({required this.alerts});

  final PhoneAlerts alerts;

  @override
  State<_PhoneAlertsChoice> createState() => _PhoneAlertsChoiceState();
}

class _PhoneAlertsChoiceState extends State<_PhoneAlertsChoice> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // They may have changed the phone's settings since.
    widget.alerts.check();
  }

  Future<void> _change(bool on) async {
    setState(() => _busy = true);
    await (on ? widget.alerts.turnOn() : widget.alerts.turnOff());
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.alerts,
        builder: (context, _) {
          final state = widget.alerts.state;
          final can = state == AlertState.on || state == AlertState.off;
          return Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Alerts on this phone',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  widget.alerts.problem ??
                      switch (state) {
                        AlertState.refused =>
                          'Your phone blocks alerts from MarzNet. Allow them in the phone\u2019s settings.',
                        AlertState.unavailable =>
                          'Alerts do not work on this device yet. You still get emails, and '
                              'messages under Activity.',
                        _ => 'When something you buy or sell moves on, even while MarzNet is closed.',
                      },
                  style: TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              value: state == AlertState.on,
              onChanged: can && !_busy ? _change : null,
            ),
          );
        },
      );
}
