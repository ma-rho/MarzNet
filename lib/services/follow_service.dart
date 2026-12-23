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
    notifyListeners();
  }

  /// Both halves are written together, as the security rules require.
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
    } else {
      batch
        ..set(following, <String, dynamic>{})
        ..set(follower, <String, dynamic>{});
    }
    await batch.commit();
  }
}
