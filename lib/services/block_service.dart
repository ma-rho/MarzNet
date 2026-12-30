import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/feed.dart';

/// Who the signed-in person has blocked. [blockedPeople] always holds the
/// current list, so feeds can leave them out.
class BlockService {
  BlockService._();

  static final BlockService instance = BlockService._();

  StreamSubscription<User?>? _account;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _list;

  /// Follows the account from now on. Safe to call again.
  void start() => _account ??= FirebaseAuth.instance.authStateChanges().listen((user) {
        _list?.cancel();
        _list = null;
        _set(const {});
        if (user == null) return;
        _list = _blocked(user.uid).snapshots().listen(
              (list) => _set({for (final person in list.docs) person.id}),
              onError: (Object e) => debugPrint('Could not load who you blocked: $e'),
            );
      });

  void _set(Set<String> people) {
    if (!setEquals(people, blockedPeople.value)) blockedPeople.value = people;
  }

  CollectionReference<Map<String, dynamic>> _blocked(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('blocked');

  String get _me {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to block people.');
    return uid;
  }

  /// Blocks someone, and ends any follow between the two.
  Future<void> block(String uid) async {
    final me = _me;
    final users = FirebaseFirestore.instance.collection('users');
    final batch = FirebaseFirestore.instance.batch()
      ..set(_blocked(me).doc(uid), {'blockedAt': FieldValue.serverTimestamp()});
    for (final (from, to) in [(me, uid), (uid, me)]) {
      batch
        ..delete(users.doc(from).collection('following').doc(to))
        ..delete(users.doc(to).collection('followers').doc(from))
        ..delete(users.doc(to).collection('followRequests').doc(from));
    }
    await batch.commit();
  }

  Future<void> unblock(String uid) => _blocked(_me).doc(uid).delete();
}
