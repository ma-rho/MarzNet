import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:myapp/app/auth_gate.dart';
import 'package:myapp/app/theme.dart';
import 'firebase_options.dart';

void main() async {
  // Ensure that Flutter is initialized before using Firebase.
  WidgetsFlutterBinding.ensureInitialized();
  
  // Initialize Firebase with the options from firebase_options.dart.
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  
  // Activate Firebase App Check.
  await FirebaseAppCheck.instance.activate(
    webProvider: ReCaptchaV3Provider('6LfBsNwrAAAAAD0IYM0eAWOWoncWiTe-tksIILI9'),
  );
  
  // Run the application.
  runApp(const MainApp());
}

class MainApp extends StatelessWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MarzNet',
      theme: buildAppTheme(),
      home: const AuthGate(),
    );
  }
}
