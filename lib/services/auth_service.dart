import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:myapp/app/session.dart';
import 'package:myapp/services/account_service.dart';

/// Signing in, signing up and signing out. AuthGate reacts to the result, so
/// pages do not navigate after calling these.
class AuthService {
  AuthService({FirebaseAuth? auth, AccountService? accounts})
      : _auth = auth ?? FirebaseAuth.instance,
        _accounts = accounts ?? AccountService();

  final FirebaseAuth _auth;
  final AccountService _accounts;

  // GoogleSignIn must be initialised exactly once.
  static Future<void>? _googleReady;
  static Future<void> _initialiseGoogle() =>
      _googleReady ??= GoogleSignIn.instance.initialize();

  Future<void> signIn(String email, String password) async {
    await _auth.signInWithEmailAndPassword(email: email, password: password);
  }

  /// Creates the sign-in and its profile, or neither.
  Future<void> signUp({
    required String name,
    required String username,
    required int age,
    required String email,
    required String password,
  }) async {
    if (await _accounts.isUsernameTaken(username)) {
      throw const UsernameTakenException();
    }
    AppSession.instance.creatingAccount = true;
    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = credential.user!;
      try {
        await _accounts.createAccount(
          uid: user.uid,
          name: name,
          username: username,
          age: age,
          email: email,
        );
      } catch (_) {
        await user.delete();
        rethrow;
      }
      // The account is usable without these, so a failure is not an error.
      try {
        await user.updateDisplayName(name);
        await user.sendEmailVerification();
      } catch (e) {
        debugPrint('Sign-up follow-up failed: $e');
      }
    } finally {
      AppSession.instance.creatingAccount = false;
    }
  }

  /// Returns false when the person closes Google's window.
  Future<bool> signInWithGoogle() async {
    if (kIsWeb) {
      await _auth.signInWithPopup(GoogleAuthProvider());
      return true;
    }
    await _initialiseGoogle();
    try {
      final account = await GoogleSignIn.instance.authenticate();
      await _auth.signInWithCredential(
        GoogleAuthProvider.credential(idToken: account.authentication.idToken),
      );
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return false;
      rethrow;
    }
  }

  Future<void> sendPasswordReset(String email) =>
      _auth.sendPasswordResetEmail(email: email);

  Future<void> signOut() async {
    AppSession.instance.guest = false;
    if (!kIsWeb) {
      try {
        await _initialiseGoogle();
        await GoogleSignIn.instance.signOut();
      } catch (e) {
        // Never let Google stop someone signing out of MarzNet.
        debugPrint('Google sign-out failed: $e');
      }
    }
    await _auth.signOut();
  }
}
