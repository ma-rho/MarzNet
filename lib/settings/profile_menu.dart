import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:myapp/music/purchases_page.dart';
import 'package:myapp/music/sell_music_page.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/plus/plus_page.dart';
import 'package:myapp/promote/boost_page.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/settings/cases_page.dart';
import 'package:myapp/settings/held_sounds_page.dart';
import 'package:myapp/settings/help_page.dart';
import 'package:myapp/settings/legal_page.dart';
import 'package:myapp/settings/settings_page.dart';
import 'package:myapp/settings/your_activity_page.dart';
import 'package:myapp/shop/delivery_settings_page.dart';
import 'package:myapp/shop/earnings_page.dart';
import 'package:myapp/shop/orders_page.dart';
import 'package:myapp/shop/selling_page.dart';
import 'package:myapp/sounds/sound_library_page.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Someone at the top of their own menu.
typedef MenuOwner = ({String name, String username, String? imageUrl});

/// Everything about buying, selling and support, from the side of the profile.
class ProfileMenu extends StatefulWidget {
  const ProfileMenu({
    super.key,
    required this.owner,
    required this.onSignOut,
    this.staff = isStaff,
  });

  final Future<MenuOwner> owner;
  final Future<void> Function() onSignOut;
  final Future<bool> Function() staff;

  @override
  State<ProfileMenu> createState() => _ProfileMenuState();
}

class _ProfileMenuState extends State<ProfileMenu> {
  late final _staff = widget.staff();

  /// [address] is for pages of the web app that people can link to.
  void _open(Widget page, [String? address]) {
    final navigator = Navigator.of(context)..pop();
    navigator.push(
      MaterialPageRoute<void>(settings: RouteSettings(name: address), builder: (_) => page),
    );
  }

  Future<void> _signOut() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('Alerts stop on this phone until you sign in again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Stay')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (sure == true) await widget.onSignOut();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Drawer(
      backgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(left: Radius.circular(20)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  FutureBuilder(
                    future: widget.owner,
                    builder: (context, snapshot) => _Owner(snapshot.data),
                  ),
                  const Divider(height: 1),
                  MenuEntry(
                    icon: Icons.insights_outlined,
                    title: 'Your Activity',
                    onTap: () => _open(const YourActivityPage()),
                  ),
                  const MenuHeading('Buying'),
                  MenuEntry(
                    icon: Icons.receipt_long_outlined,
                    title: 'Orders',
                    onTap: () => _open(const OrdersPage()),
                  ),
                  MenuEntry(
                    icon: Icons.local_shipping_outlined,
                    title: 'Live tracking',
                    onTap: () => _open(const OrdersPage.onTheWay()),
                  ),
                  if (kIsWeb)
                    MenuEntry(
                      icon: Icons.library_music_outlined,
                      title: 'Music you bought',
                      onTap: () => _open(const PurchasesPage(), '/music/purchases'),
                    ),
                  const MenuHeading('Selling'),
                  if (kIsWeb)
                    MenuEntry(
                      icon: Icons.music_note_outlined,
                      title: 'Sell music',
                      onTap: () => _open(const SellMusicPage(), '/music/sell'),
                    ),
                  MenuEntry(
                    icon: Icons.storefront_outlined,
                    title: 'Sell on MarzNet',
                    onTap: () => _open(const SellingPage()),
                  ),
                  MenuEntry(
                    icon: Icons.payments_outlined,
                    title: 'Earnings',
                    onTap: () => _open(const EarningsPage()),
                  ),
                  MenuEntry(
                    icon: Icons.inventory_2_outlined,
                    title: 'Delivery options',
                    onTap: () => _open(const DeliverySettingsPage()),
                  ),
                  const MenuHeading('Creating'),
                  MenuEntry(
                    icon: Icons.graphic_eq,
                    title: 'Sounds',
                    onTap: () => _open(const SoundLibraryPage()),
                  ),
                  if (Promotions.instance.settings.value.plusOn || Plus.instance.active)
                    MenuEntry(
                      icon: Icons.workspace_premium_outlined,
                      title: 'MarzNet Plus',
                      onTap: () => _open(const PlusPage()),
                    ),
                  if (Promotions.instance.settings.value.boostsOn)
                    MenuEntry(
                      icon: Icons.campaign_outlined,
                      title: 'Your boosts',
                      onTap: () => _open(const YourBoostsPage()),
                    ),
                  const MenuHeading('Support and legal'),
                  MenuEntry(
                    icon: Icons.help_outline,
                    title: 'Help',
                    onTap: () => _open(const HelpPage()),
                  ),
                  for (final document in LegalDocument.values)
                    MenuEntry(
                      icon: switch (document) {
                        LegalDocument.terms => Icons.description_outlined,
                        LegalDocument.privacy => Icons.privacy_tip_outlined,
                        LegalDocument.refunds => Icons.currency_pound,
                      },
                      title: document.title,
                      onTap: () => _open(LegalPage(document: document)),
                    ),
                  FutureBuilder(
                    future: _staff,
                    builder: (context, snapshot) => snapshot.data != true
                        ? const SizedBox.shrink()
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const MenuHeading('MarzNet staff'),
                              MenuEntry(
                                icon: Icons.gavel_outlined,
                                title: 'Problems to settle',
                                onTap: () => _open(const CasesPage()),
                              ),
                              MenuEntry(
                                icon: Icons.music_note_outlined,
                                title: 'Sounds to check',
                                onTap: () => _open(const HeldSoundsPage()),
                              ),
                              MenuEntry(
                                icon: Icons.campaign_outlined,
                                title: 'Help page notices',
                                onTap: () => _open(const HelpNoticesPage()),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
            const Divider(height: 1),
            MenuEntry(
              icon: Icons.settings_outlined,
              title: 'Settings',
              onTap: () => _open(const SettingsPage()),
            ),
            MenuEntry(
              icon: Icons.logout,
              title: 'Sign out',
              opens: false,
              onTap: _signOut,
            ),
          ],
        ),
      ),
    );
  }
}

class _Owner extends StatelessWidget {
  const _Owner(this.owner);

  final MenuOwner? owner;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = owner?.name ?? '', username = owner?.username ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
      child: Row(
        children: [
          UserAvatar(name: username, imageUrl: owner?.imageUrl, radius: 26),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? username : name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                if (name.isNotEmpty && username.isNotEmpty)
                  Text(
                    '@$username',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close menu',
            icon: const Icon(Icons.close, size: 22),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

/// The name of a group of [MenuEntry].
class MenuHeading extends StatelessWidget {
  const MenuHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Semantics(
          header: true,
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
}

/// One line in a menu or in Settings.
class MenuEntry extends StatelessWidget {
  const MenuEntry({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.note,
    this.opens = true,
  });

  final IconData icon;
  final String title;
  final String? note;

  /// Whether it leads to a page, which the arrow shows.
  final bool opens;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      minTileHeight: 52,
      leading: Icon(icon, size: 24, color: scheme.onSurface),
      title: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
      subtitle: note == null
          ? null
          : Text(
              note!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
            ),
      trailing: opens ? Icon(Icons.chevron_right, color: scheme.onSurfaceVariant) : null,
      onTap: onTap,
    );
  }
}
