import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/services/location_share.dart';
import 'package:myapp/services/phone_alerts.dart';
import 'package:myapp/services/auth_service.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/settings/profile_menu.dart';
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/pages/edit_profile_page.dart';
import 'package:myapp/pages/cart_page.dart';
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

  late Future<MenuOwner> _owner = _load();

  Future<MenuOwner> _load() async {
    final user = await FirebaseFirestore.instance.collection('users').doc(currentUserId).get();
    final profile = Profile.of(user.data() ?? const {});
    return (name: profile.name, username: profile.username, imageUrl: profile.imageUrl);
  }

  Future<void> _signOut() async {
    // Close this page's menus first; AuthGate then shows sign-in.
    Navigator.of(context).popUntil((route) => route.isFirst);
    // While they can still say so.
    await LocationShare.instance.stop();
    await PhoneAlerts.instance.signingOut();
    await AuthService().signOut();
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
          const CreateButton(),
          const CartButton(),
          IconButton(
            tooltip: 'Menu',
            icon: const Icon(Icons.menu),
            onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
          ),
        ],
      ),
      endDrawer: ProfileMenu(owner: _owner, onSignOut: _signOut),
      onEndDrawerChanged: (open) {
        // Their name or picture may have changed since.
        if (open || !mounted) return;
        setState(() {
          _owner = _load();
        });
      },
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
