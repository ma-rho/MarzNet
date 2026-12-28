// This is the updated ProfilePage with the "Edit Profile" button functionality.
import 'package:flutter/material.dart';
import 'package:myapp/pages/saved_page.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/services/location_share.dart';
import 'package:myapp/services/phone_alerts.dart';
import 'package:myapp/services/auth_service.dart';
import 'package:myapp/pages/edit_profile_page.dart'; // Import the new edit profile page
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/settings/settings_page.dart';
import 'package:myapp/sounds/sound_library_page.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/storefront.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final String currentUserId;

  @override
  void initState() {
    super.initState();
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser != null) {
      currentUserId = currentUser.uid;
    } else {
      currentUserId = '';
    }
  }

  void _showProfileModal() {
    showModalBottomSheet(
      context: context,
      builder: (BuildContext context) {
        return Container(
          height: 200,
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Text(
                'Hello, ${FirebaseAuth.instance.currentUser?.displayName ?? 'User'}!',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () async {
                  // Close this page's menus first; AuthGate then shows sign-in.
                  Navigator.of(context).popUntil((route) => route.isFirst);
                  // While they can still say so.
                  await LocationShare.instance.stop();
                  await PhoneAlerts.instance.signingOut();
                  await AuthService().signOut();
                },
                child: const Text('Sign Out'),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (currentUserId.isEmpty) {
      return const Scaffold(
        body: Center(
          child: Text('Please log in to view your profile.'),
        ),
      );
    }
    
    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          const CartButton(),
          IconButton(
            tooltip: 'Menu',
            icon: const Icon(Icons.menu),
            onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
          ),
        ],
      ),
      endDrawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: <Widget>[
            DrawerHeader(
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary),
              child: Text(
                'Menu',
                style: TextStyle(color: Theme.of(context).colorScheme.onPrimary, fontSize: 24),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.settings),
              title: const Text('Settings'),
              onTap: () {
                Navigator.pop(context);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
                );
              },
            ),
            ListTile(
              leading: const MarzIcon(MarzIcons.bookmark),
              title: const Text('Saved'),
              onTap: () {
                Navigator.pop(context);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SavedPage()),
                );
              },
            ),
            ListTile(
              leading: const MarzIcon(MarzIcons.music),
              title: const Text('Sounds'),
              onTap: () {
                Navigator.pop(context);
                openSounds(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign Out'),
              onTap: _showProfileModal,
            ),
          ],
        ),
      ),
      body: Storefront(
        uid: currentUserId,
        isOwn: true,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (context) => const EditProfilePage()),
            ),
            child: const Text('Edit profile'),
          ),
        ],
      ),
    );
  }
}
