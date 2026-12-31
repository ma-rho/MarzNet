import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Who the signed-in person follows.
class FollowService extends ChangeNotifier {
  FollowService._();

  static final FollowService instance = FollowService._();

  StreamSubscription<User?>? _account;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _following;
  Completer<void> _loaded = Completer();
  Set<String> _ids = const {};

  Set<String> get ids => _ids;
  bool follows(String uid) => _ids.contains(uid);

  /// Private accounts that were asked, as far as this app knows.
  final Set<String> _asked = {};
  bool asked(String uid) => _asked.contains(uid) && !follows(uid);

  /// Whether everything [uid] shares is for this person: it is their own, or
  /// they follow them.
  bool seesAll(String uid) => follows(uid) || uid == FirebaseAuth.instance.currentUser?.uid;

  /// Which of [people] have a private account.
  static Future<Set<String>> privateAmong(Iterable<String> people) async {
    final ids = people.toList();
    final found = await Future.wait([
      for (var i = 0; i < ids.length; i += 30)
        FirebaseFirestore.instance
            .collection('users')
            .where(FieldPath.documentId, whereIn: ids.skip(i).take(30).toList())
            .where('private', isEqualTo: true)
            .get(),
    ]);
    return {
      for (final page in found)
        for (final person in page.docs) person.id,
    };
  }

  /// Looks up whether a private account was already asked.
  Future<void> checkAsked(String uid) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null || me == uid) return;
    try {
      final request = await _request(uid, me).get();
      if (request.exists ? _asked.add(uid) : _asked.remove(uid)) notifyListeners();
    } catch (e) {
      debugPrint('Could not look up a follow request: $e');
    }
  }

  static DocumentReference<Map<String, dynamic>> _request(String uid, String from) =>
      FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('followRequests')
          .doc(from);

  /// The people followed, once they are known.
  Future<Set<String>> load() async {
    _start();
    await _loaded.future;
    return _ids;
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _start();
  }

  void _start() => _account ??= FirebaseAuth.instance.authStateChanges().listen(_follow);

  void _follow(User? user) {
    _following?.cancel();
    if (_loaded.isCompleted) _loaded = Completer();
    _asked.clear();
    if (user == null) return _set(const {});
    _following = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .collection('following')
        .snapshots()
        .listen(
      (list) => _set({for (final person in list.docs) person.id}),
      onError: (Object e) {
        debugPrint('Could not load who you follow: $e');
        _set(const {});
      },
    );
  }

  void _set(Set<String> ids) {
    if (!_loaded.isCompleted) _loaded.complete();
    if (setEquals(ids, _ids)) return;
    _ids = ids;
    _asked.removeAll(ids);
    notifyListeners();
  }

  /// Follows someone, or stops. A private account is asked first, and asking
  /// again takes it back.
  ///
  /// Both halves of a follow are written together, as the security rules
  /// require.
  Future<void> toggle(String uid) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null || me == uid) return;
    final users = FirebaseFirestore.instance.collection('users');
    final following = users.doc(me).collection('following').doc(uid);
    final follower = users.doc(uid).collection('followers').doc(me);
    final batch = FirebaseFirestore.instance.batch();
    if (follows(uid)) {
      batch
        ..delete(following)
        ..delete(follower);
    } else if (_asked.contains(uid)) {
      await _request(uid, me).delete();
      _asked.remove(uid);
      return notifyListeners();
    } else if ((await users.doc(uid).get()).data()?['private'] == true) {
      await _request(uid, me).set({'from': me, 'askedAt': FieldValue.serverTimestamp()});
      _asked.add(uid);
      return notifyListeners();
    } else {
      batch
        ..set(following, <String, dynamic>{})
        ..set(follower, <String, dynamic>{});
    }
    await batch.commit();
  }

  /// Takes someone off this person's own followers.
  Future<void> removeFollower(String uid) async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return;
    final users = FirebaseFirestore.instance.collection('users');
    await (FirebaseFirestore.instance.batch()
          ..delete(users.doc(me).collection('followers').doc(uid))
          ..delete(users.doc(uid).collection('following').doc(me)))
        .commit();
  }
}
