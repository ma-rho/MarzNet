import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// A private list of posts, kept in step with the signed-in person's account.
///
/// It holds post IDs only. Prices are always read from the post, so the cart
/// never shows an old one.
class PostList extends ChangeNotifier {
  PostList._(this._collection);

  static final PostList cart = PostList._('cart');
  static final PostList saved = PostList._('saved');

  /// Saved sounds, by their own IDs.
  static final PostList sounds = PostList._('savedSounds');

  final String _collection;

  StreamSubscription<User?>? _account;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _items;
  List<String> _postIds = const [];

  /// Most recently added first.
  List<String> get postIds => _postIds;
  bool contains(String postId) => _postIds.contains(postId);

  CollectionReference<Map<String, dynamic>> _list(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection(_collection);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _account ??= FirebaseAuth.instance.authStateChanges().listen(_follow);
  }

  void _follow(User? user) {
    _items?.cancel();
    _items = null;
    _set(const []);
    if (user == null) return;
    _items = _list(user.uid)
        .orderBy('addedAt', descending: true)
        .snapshots()
        .listen(
          (list) => _set([for (final item in list.docs) item.id]),
          onError: (Object e) => debugPrint('Could not load $_collection: $e'),
        );
  }

  void _set(List<String> postIds) {
    if (listEquals(postIds, _postIds)) return;
    _postIds = postIds;
    notifyListeners();
  }

  String get _uid {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to use this list.');
    return uid;
  }

  Future<void> add(String postId) =>
      _list(_uid).doc(postId).set({'addedAt': FieldValue.serverTimestamp()});

  /// Adds the post, or takes it out if it is already there.
  Future<void> toggle(String postId) => contains(postId) ? remove(postId) : add(postId);

  Future<void> remove(String postId) => _list(_uid).doc(postId).delete();
}
