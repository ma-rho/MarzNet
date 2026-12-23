import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:myapp/services/account_service.dart';

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  // Method for standard email & password sign-in
  Future<User?> signInWithEmailAndPassword(String email, String password) async {
    try {
      final UserCredential userCredential = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      return userCredential.user;
    } catch (e) {
      print('Error signing in with email and password: ${e.toString()}');
      return null;
    }
  }

  // Method for creating a new account with email & password
  Future<User?> createAccountWithEmailAndPassword(String name, String username, int age, String email, String password) async {
    try {
      // Create user in Firebase Auth
      final UserCredential userCredential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      final User? user = userCredential.user;

      // If user is created, store additional info in Firestore
      if (user != null) {
        await AccountService().createAccount(
          uid: user.uid,
          name: name,
          username: username,
          age: age,
          email: email,
        );
        // Update Firebase Auth user's display name
        await user.updateDisplayName(name);
      }
      return user;
    } catch (e) {
      print('Error creating account: ${e.toString()}');
      return null;
    }
  }

  
  // Method to sign out from all providers
  Future<void> signOut() async {
    // Also sign out from Google
    await GoogleSignIn.instance.signOut();
    // Sign out from Firebase
    await _auth.signOut();
  }
}
