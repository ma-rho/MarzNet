import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/auth_service.dart';

/// How someone signs in, and their number. Only they can see any of it.
typedef SignInDetails = ({String email, bool hasPassword, String phone});

/// Reads and changes the private part of an account.
class AccountDetails {
  const AccountDetails();

  static User get _user => FirebaseAuth.instance.currentUser!;

  static DocumentReference<Map<String, dynamic>> _record(String uid) =>
      FirebaseFirestore.instance.doc('users/$uid/private/account');

  Future<SignInDetails> load() async {
    try {
      // A new address counts once its link was opened, maybe on another phone.
      await _user.reload();
    } on FirebaseAuthException catch (e) {
      debugPrint('Could not refresh the account: ${e.code}');
      if (e.code == 'user-token-expired') rethrow;
    }
    final user = _user;
    final record = _record(user.uid);
    final saved = (await record.get()).data() ?? const {};
    final email = user.email ?? '';
    if (email.isNotEmpty && saved['email'] != email) {
      await record.set({'email': email}, SetOptions(merge: true));
    }
    return (
      email: email,
      hasPassword: user.providerData.any((one) => one.providerId == 'password'),
      phone: saved['phone'] is String ? saved['phone'] as String : '',
    );
  }

  /// The saved number, to fill in forms with. Empty when there is none.
  Future<String> phone() async {
    try {
      final phone = (await _record(_user.uid).get()).data()?['phone'];
      return phone is String ? phone : '';
    } catch (e) {
      debugPrint('Could not load the number: $e');
      return '';
    }
  }

  /// [phone] as "07700900123", or empty to remove it.
  Future<void> savePhone(String phone) =>
      _record(_user.uid).set({'phone': phone}, SetOptions(merge: true));

  /// Firebase only changes sign-in details for someone who just proved who
  /// they are.
  Future<void> _prove(String password) => _user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: _user.email!, password: password),
      );

  /// Before something that cannot be undone. Without a [password], Google asks.
  /// Returns false when they close Google's window.
  Future<bool> proveItIsMe(String? password) async {
    if (password == null) {
      if (!await AuthService().proveWithGoogle()) return false;
    } else {
      await _prove(password);
    }
    // The server looks at when they last did this.
    await _user.getIdToken(true);
    return true;
  }

  Future<void> changePassword(String now, String next) async {
    await _prove(now);
    await _user.updatePassword(next);
  }

  /// Sends a link to [email]. Nothing changes until it is opened.
  Future<void> changeEmail(String password, String email) async {
    await _prove(password);
    await _user.verifyBeforeUpdateEmail(email);
  }
}
