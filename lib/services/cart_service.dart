import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// The signed-in person's cart, kept in step with their account.
///
/// It holds post IDs only. Prices are always read from the post, so the cart
/// never shows an old one.
class CartService extends ChangeNotifier {
  CartService._();

  static final CartService instance = CartService._();

  StreamSubscription<User?>? _account;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _items;
  List<String> _postIds = const [];

  /// Most recently added first.
  List<String> get postIds => _postIds;
  bool contains(String postId) => _postIds.contains(postId);

  CollectionReference<Map<String, dynamic>> _cart(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('cart');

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
    _items = _cart(user.uid)
        .orderBy('addedAt', descending: true)
        .snapshots()
        .listen(
          (cart) => _set([for (final item in cart.docs) item.id]),
          onError: (Object e) => debugPrint('Could not load the cart: $e'),
        );
  }

  void _set(List<String> postIds) {
    if (listEquals(postIds, _postIds)) return;
    _postIds = postIds;
    notifyListeners();
  }

  String get _uid {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Sign in to use the cart.');
    return uid;
  }

  Future<void> add(String postId) =>
      _cart(_uid).doc(postId).set({'addedAt': FieldValue.serverTimestamp()});

  Future<void> remove(String postId) => _cart(_uid).doc(postId).delete();
}
