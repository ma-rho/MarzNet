import 'package:cloud_firestore/cloud_firestore.dart';

/// Thrown when another account already holds the requested username.
class UsernameTakenException implements Exception {
  const UsernameTakenException();

  @override
  String toString() => 'This username is already taken.';
}

/// MarzNet is being tested, and this email did not sign up as a tester.
class NotATesterException implements Exception {
  const NotATesterException(this.signUp);

  /// The page where testers sign up.
  final Uri? signUp;

  @override
  String toString() => 'Only testers can join for now.';
}

/// Creates and updates the Firestore documents that belong to an account.
///
/// * `users/{uid}` is PUBLIC. Never store email, age or address here.
/// * `users/{uid}/private/account` can only be read by its owner.
/// * Age is not asked for here. It is checked when someone signs up to sell.
/// * `usernames/{lower-cased name}` reserves a username for one account.
class AccountService {
  AccountService({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  static final RegExp _usernamePattern = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._]*$');

  /// Returns an error message, or null when the username is acceptable.
  static String? validateUsername(String username) {
    if (username.isEmpty || username.length > 20) {
      return 'Username must be 1-20 characters long.';
    }
    if (!_usernamePattern.hasMatch(username)) {
      return 'Start with a letter or number, then use only letters, numbers, underscores and periods.';
    }
    return null;
  }

  static String? validateName(String? value) {
    final name = (value ?? '').trim();
    if (name.isEmpty) return 'Please enter your name.';
    if (name.length > 80) return 'Name must be 80 characters or fewer.';
    return null;
  }

  static const bioLength = 150;

  static String? validateBio(String? value) {
    // The database counts emoji the same way.
    final length = (value ?? '').trim().runes.length;
    return length > bioLength ? 'Bios can be up to $bioLength characters.' : null;
  }

  DocumentReference<Map<String, dynamic>> _user(String uid) =>
      _firestore.collection('users').doc(uid);

  DocumentReference<Map<String, dynamic>> _reservation(String username) =>
      _firestore.collection('usernames').doc(username.toLowerCase());

  Future<bool> isUsernameTaken(String username) async =>
      (await _reservation(username).get()).exists;

  Future<void> createAccount({
    required String uid,
    required String name,
    required String username,
    required String email,
  }) async {
    try {
      await _create(uid: uid, name: name, username: username, email: email);
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      final testing = (await _firestore.doc('settings/testing').get()).data();
      if (testing?['testersOnly'] != true) rethrow;
      final page = Uri.tryParse('${testing?['signUp']}');
      throw NotATesterException(page != null && page.isScheme('https') ? page : null);
    }
  }

  Future<void> _create({
    required String uid,
    required String name,
    required String username,
    required String email,
  }) {
    return _firestore.runTransaction<void>((transaction) async {
      final reservation = await transaction.get(_reservation(username));
      if (reservation.exists) {
        throw const UsernameTakenException();
      }
      transaction.set(_reservation(username), <String, dynamic>{'uid': uid});
      transaction.set(_user(uid), <String, dynamic>{
        'name': name,
        'username': username,
        'uid': uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      transaction.set(
        _user(uid).collection('private').doc('account'),
        <String, dynamic>{
          'email': email,
          'createdAt': FieldValue.serverTimestamp(),
        },
      );
    });
  }

  /// Changes the username alone.
  Future<void> changeUsername({required String uid, required String username}) async {
    final user = (await _user(uid).get()).data() ?? const {};
    String saved(String field) => user[field] is String ? user[field] as String : '';
    await updateProfile(
      uid: uid,
      name: saved('name'),
      username: username,
      profilePicUrl: saved('profilePicUrl'),
      bio: saved('bio'),
    );
  }

  Future<void> updateProfile({
    required String uid,
    required String name,
    required String username,
    required String profilePicUrl,
    required String bio,
  }) {
    return _firestore.runTransaction<void>((transaction) async {
      final user = await transaction.get(_user(uid));
      final oldUsername = user.data()?['username'] as String? ?? '';
      final isRename = oldUsername.toLowerCase() != username.toLowerCase();

      // Firestore requires every read to happen before the first write.
      final newReservation = await transaction.get(_reservation(username));
      final oldReservation = isRename && oldUsername.isNotEmpty
          ? await transaction.get(_reservation(oldUsername))
          : null;

      if (newReservation.exists && newReservation.data()?['uid'] != uid) {
        throw const UsernameTakenException();
      }
      if (!newReservation.exists) {
        transaction.set(_reservation(username), <String, dynamic>{'uid': uid});
      }
      if (oldReservation != null &&
          oldReservation.exists &&
          oldReservation.data()?['uid'] == uid) {
        transaction.delete(oldReservation.reference);
      }
      transaction.update(_user(uid), <String, dynamic>{
        'name': name,
        'username': username,
        'profilePicUrl': profilePicUrl,
        'bio': bio,
      });
    });
  }
}
