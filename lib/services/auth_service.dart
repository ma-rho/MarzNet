import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:myapp/app/session.dart';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/location_share.dart';
import 'package:myapp/services/phone_alerts.dart';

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
  Future<bool> signInWithGoogle() => _askGoogle(
        onWeb: _auth.signInWithPopup,
        onPhone: _auth.signInWithCredential,
      );

  /// Asks someone who is signed in to prove it at Google once more. Returns
  /// false when they close the window.
  Future<bool> proveWithGoogle() => _askGoogle(
        onWeb: _auth.currentUser!.reauthenticateWithPopup,
        onPhone: _auth.currentUser!.reauthenticateWithCredential,
      );

  Future<bool> _askGoogle({
    required Future<Object?> Function(AuthProvider provider) onWeb,
    required Future<Object?> Function(AuthCredential credential) onPhone,
  }) async {
    if (kIsWeb) {
      await onWeb(GoogleAuthProvider());
      return true;
    }
    await _initialiseGoogle();
    try {
      final account = await GoogleSignIn.instance.authenticate();
      await onPhone(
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

/// Signs out, and stops what this phone does for the account.
Future<void> signOutOfPhone() async {
  // While they can still say so.
  await LocationShare.instance.stop();
  await PhoneAlerts.instance.signingOut();
  await AuthService().signOut();
}
