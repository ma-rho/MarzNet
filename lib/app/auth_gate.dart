import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/app/app_shell.dart';
import 'package:myapp/app/session.dart';
import 'package:myapp/app/web_address.dart';
import 'package:myapp/pages/complete_profile_page.dart';
import 'package:myapp/pages/login_page.dart';
import 'package:myapp/services/activity_service.dart';
import 'package:myapp/services/block_service.dart';
import 'package:myapp/services/device_service.dart';
import 'package:myapp/shop/open_order.dart';
import 'package:myapp/widgets/orbit.dart';

/// Shows sign-in, profile set-up or the app, whichever the person needs next.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  // Kept for the life of the gate: a new stream on each rebuild would briefly
  // replace the sign-up form and lose what was typed.
  final Stream<User?> _authState = FirebaseAuth.instance.authStateChanges();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSession.instance,
      builder: (context, _) => StreamBuilder<User?>(
        stream: _authState,
        initialData: FirebaseAuth.instance.currentUser,
        builder: (context, snapshot) {
          final session = AppSession.instance;
          final user = snapshot.data;

          if (user == null && snapshot.connectionState == ConnectionState.waiting) {
            return const _Loading();
          }
          if (session.creatingAccount || (user == null && !session.guest)) {
            return const LoginPage();
          }
          if (user == null) {
            return OpenAddress(
              key: const ValueKey('guest'),
              signedIn: false,
              child: AppShell(signedIn: false, onSignIn: () => session.guest = false),
            );
          }
          return _ProfileGate(key: ValueKey(user.uid), user: user);
        },
      ),
    );
  }
}

/// Google sign-in creates an account without a username, so ask for one before
/// opening the app.
class _ProfileGate extends StatefulWidget {
  const _ProfileGate({super.key, required this.user});

  final User user;

  @override
  State<_ProfileGate> createState() => _ProfileGateState();
}

class _ProfileGateState extends State<_ProfileGate> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _profile =
      FirebaseFirestore.instance
          .collection('users')
          .doc(widget.user.uid)
          .snapshots(includeMetadataChanges: true);
  Future<void>? _told;

  @override
  void initState() {
    super.initState();
    ActivityService.instance.load();
    BlockService.instance.start();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _profile,
      builder: (context, snapshot) {
        final profile = snapshot.data;
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(child: Text('Could not load your profile. Please reopen the app.')),
          );
        }
        if (profile != null && profile.exists) {
          _told ??= DeviceService.appOpened();
          return AlertListener(
            child: OpenAddress(
              signedIn: true,
              child: AppShell(
                signedIn: true,
                onSignIn: () {},
                newActivity: ActivityService.instance.hasNew,
              ),
            ),
          );
        }
        // "Missing" in the offline cache may only mean "not downloaded yet".
        if (profile == null || profile.metadata.isFromCache) {
          return const _Loading();
        }
        return CompleteProfilePage(user: widget.user);
      },
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: OrbitLoader(size: 48)));
}
