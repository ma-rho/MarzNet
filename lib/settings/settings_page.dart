import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/ads/adverts.dart';
import 'package:myapp/services/account_details.dart';
import 'package:myapp/services/email_choices.dart';
import 'package:myapp/services/phone_alerts.dart';
import 'package:myapp/settings/account_pages.dart';
import 'package:myapp/settings/delete_account_page.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/plus/plus_page.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/settings/privacy_page.dart';
import 'package:myapp/settings/profile_menu.dart';
import 'package:myapp/settings/your_activity_page.dart';
import 'package:myapp/shop/address_page.dart';

/// The person's account, what MarzNet tells them, and where things are sent.
/// Everything else is in the menu on their profile.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    this.account = const AccountDetails(),
    this.loadUsername = _myUsername,
  });

  final AccountDetails account;
  final Future<String> Function() loadUsername;

  static Future<String> _myUsername() => usernameOf(FirebaseAuth.instance.currentUser!.uid);

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  SignInDetails? _details;
  String? _username;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final (details, username) = await (widget.account.load(), widget.loadUsername()).wait;
      if (mounted) {
        setState(() {
          _details = details;
          _username = username;
          _error = null;
        });
      }
    } catch (e) {
      debugPrint('Could not load the account: $e');
      if (mounted) {
        setState(() => _error = 'Your account could not be loaded. Tap to try again.');
      }
    }
  }

  Future<void> _open(Widget page) async {
    final changed = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(builder: (_) => page),
    );
    if (changed == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final details = _details, username = _username;
    final ready = details != null && username != null;
    final signsInHere = details?.hasPassword ?? true;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const MenuHeading('Account'),
          if (_error case final error?)
            ListTile(leading: const Icon(Icons.refresh), title: Text(error), onTap: _load),
          MenuEntry(
            icon: Icons.alternate_email,
            title: 'Username',
            note: username,
            onTap: ready ? () => _open(UsernamePage(username: username)) : null,
          ),
          MenuEntry(
            icon: Icons.mail_outline,
            title: 'Email',
            note: details?.email,
            onTap: ready
                ? () => _open(
                      signsInHere
                          ? EmailPage(email: details.email, account: widget.account)
                          : const GoogleAccountPage(title: 'Email'),
                    )
                : null,
          ),
          MenuEntry(
            icon: Icons.phone_iphone,
            title: 'Mobile number',
            note: details == null
                ? null
                : details.phone.isEmpty
                    ? 'Not added'
                    : details.phone,
            onTap: ready
                ? () => _open(PhoneNumberPage(phone: details.phone, account: widget.account))
                : null,
          ),
          MenuEntry(
            icon: Icons.lock_outline,
            title: 'Password',
            note: details == null
                ? null
                : signsInHere
                    ? 'Change your password'
                    : 'You sign in with Google',
            onTap: ready
                ? () => _open(
                      signsInHere
                          ? PasswordPage(account: widget.account)
                          : const GoogleAccountPage(title: 'Password'),
                    )
                : null,
          ),
          ListenableBuilder(
            listenable: Listenable.merge([Promotions.instance.settings, Plus.instance]),
            builder: (context, _) =>
                Promotions.instance.settings.value.plusOn || Plus.instance.active
                    ? MenuEntry(
                        icon: Icons.workspace_premium_outlined,
                        title: 'MarzNet Plus',
                        note: Plus.instance.active ? 'You have it' : null,
                        onTap: () => _open(const PlusPage()),
                      )
                    : const SizedBox.shrink(),
          ),
          const MenuHeading('Privacy'),
          MenuEntry(
            icon: Icons.lock_person_outlined,
            title: 'Private account',
            onTap: () => _open(const PrivacyPage()),
          ),
          MenuEntry(
            icon: Icons.tune,
            title: 'How others can interact with you',
            onTap: () => _open(const InteractionsPage()),
          ),
          if (Promotions.instance.settings.value.adsOn)
            FutureBuilder(
              future: Adverts.source.hasChoices,
              builder: (context, snapshot) => snapshot.data == true
                  ? MenuEntry(
                      icon: Icons.ads_click_outlined,
                      title: 'Advert choices',
                      opens: false,
                      onTap: Adverts.source.openChoices,
                    )
                  : const SizedBox.shrink(),
            ),
          const MenuHeading('Preferences'),
          MenuEntry(
            icon: Icons.notifications_none,
            title: 'Notifications',
            note: 'Alerts on this phone, and emails',
            onTap: () => _open(NotificationsPage()),
          ),
          MenuEntry(
            icon: Icons.place_outlined,
            title: 'Addresses',
            note: 'Where you want things sent',
            onTap: () => _open(const AddressesPage()),
          ),
          const MenuHeading('Leaving'),
          MenuEntry(
            icon: Icons.delete_outline,
            title: 'Delete account',
            onTap: ready
                ? () => _open(DeleteAccountPage(hasPassword: signsInHere, account: widget.account))
                : null,
          ),
        ],
      ),
    );
  }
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
