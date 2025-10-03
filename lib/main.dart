import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
//import 'package:myapp/pages/create_account_page.dart';
import 'package:myapp/pages/home_page.dart';
import 'package:myapp/pages/login_page.dart';
//import 'package:myapp/pages/profile_page.dart';
//import 'package:myapp/pages/search_page.dart';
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
      title: 'Marketplace App',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          elevation: 1,
          iconTheme: IconThemeData(color: Colors.black),
          titleTextStyle: TextStyle(color: Colors.black, fontSize: 20, fontWeight: FontWeight.bold),
        ),
      ),
      // Use a StreamBuilder to listen for Firebase Auth state changes.
      // This allows the app to automatically switch between login and home screens.
      home: StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (context, snapshot) {
          // Show a loading indicator while the auth state is being checked.
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              body: Center(
                child: CircularProgressIndicator(),
              ),
            );
          }
          
          // If the user is logged in, show the HomePage.
          if (snapshot.hasData) {
            return const HomePage();
          } 
          
          // If the user is not logged in, show the LoginPage.
          else {
            return const LoginPage();
          }
        },
      ),
    );
  }
}
