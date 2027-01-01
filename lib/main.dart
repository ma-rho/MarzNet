import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:myapp/plus/billing.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/app/auth_gate.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/app/web_address.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/shop/fees.dart';
import 'firebase_options.dart';

void main() async {
  // Ensure that Flutter is initialized before using Firebase.
  if (kIsWeb) {
    // Ordinary addresses, such as /app/music, instead of ones with a #.
    WebAddress.remember();
    usePathUrlStrategy();
  }
  WidgetsFlutterBinding.ensureInitialized();
  
  // Initialize Firebase with the options from firebase_options.dart.
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  
  // App Check is not set up in the new Firebase projects yet. The web also
  // needs a reCAPTCHA key made for them.
  if (!kIsWeb && kReleaseMode) {
    await FirebaseAppCheck.instance.activate();
  }

  keepPhotosOnPhone = true;

  // Prices use the launch fees until this answers.
  unawaited(Fees.load());
  Plus.instance.start();
  unawaited(
    Promotions.instance.loadSettings().then((_) {
      // The store is left alone until there is something to sell.
      if (Promotions.instance.settings.value.plusOn) AppStoreBilling.instance.start();
    }),
  );

  // Run the application.
  runApp(const MainApp());
}

class MainApp extends StatelessWidget {
  const MainApp({super.key, this.home = const AuthGate()});

  /// Tests use their own, as the real one needs Firebase.
  final Widget home;

  Route<void> _first(RouteSettings settings) =>
      MaterialPageRoute<void>(settings: settings, builder: (_) => home);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MarzNet',
      theme: buildAppTheme(),
      darkTheme: buildAppTheme(Brightness.dark),
      // Flutter takes either a home or its own first page. WebAddress opens the
      // page in a browser's address above this one, once someone may see it.
      onGenerateInitialRoutes: (_) => [_first(const RouteSettings(name: '/'))],
      onGenerateRoute: _first,
    );
  }
}
