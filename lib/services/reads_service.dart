import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// What the signed-in person has already read, for the unread badges.
class ReadsService extends ChangeNotifier {
  ReadsService._();

  static final ReadsService instance = ReadsService._();

  StreamSubscription<User?>? _account;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  String? _uid;
  Map<String, dynamic> _reads = const {};
  Map<String, Map<String, dynamic>> _chats = const {};
  bool _readsLoaded = false;

  /// Conversations with something new in them.
  int get unreadChats => _readsLoaded ? _chats.keys.where(isUnread).length : 0;

  bool isUnread(String chatId) =>
      _readsLoaded && chatIsUnread(chatId, chat: _chats[chatId], reads: _reads);

  /// Null means nothing has been seen yet.
  DateTime? get activitySeenAt => _time(_reads['activitySeenAt']);
  bool get loaded => _readsLoaded;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _account ??= FirebaseAuth.instance.authStateChanges().listen(_follow);
  }

  DocumentReference<Map<String, dynamic>> _doc(String uid) => FirebaseFirestore.instance
      .collection('users')
      .doc(uid)
      .collection('private')
      .doc('reads');

  void _follow(User? user) {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    _uid = user?.uid;
    _reads = const {};
    _chats = const {};
    _readsLoaded = false;
    notifyListeners();
    if (user == null) return;
    _subscriptions.addAll([
      _doc(user.uid).snapshots().listen(
        (doc) {
          _reads = doc.data() ?? const {};
          _readsLoaded = true;
          notifyListeners();
        },
        onError: (Object e) => debugPrint('Could not load what was read: $e'),
      ),
      FirebaseFirestore.instance
          .collection('chats')
          .where('participants', arrayContains: user.uid)
          .orderBy('lastMessageTimestamp', descending: true)
          .limit(50)
          .snapshots()
          .listen(
        (chats) {
          _chats = {for (final chat in chats.docs) chat.id: chat.data()};
          notifyListeners();
        },
        onError: (Object e) => debugPrint('Could not load conversations: $e'),
      ),
    ]);
  }

  Future<void> markChatRead(String chatId) => _mark({
        'chats': {chatId: FieldValue.serverTimestamp()},
      });

  Future<void> markActivitySeen() => _mark({'activitySeenAt': FieldValue.serverTimestamp()});

  // A badge that stays a little longer is not worth interrupting anyone for.
  Future<void> _mark(Map<String, dynamic> change) async {
    final uid = _uid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await _doc(uid).set(change, SetOptions(merge: true));
    } catch (e) {
      debugPrint('Could not save what was read: $e');
    }
  }
}

DateTime? _time(Object? value) => value is Timestamp ? value.toDate() : null;

/// Whether [chat] has a message newer than the last time it was opened.
bool chatIsUnread(
  String chatId, {
  required Map<String, dynamic>? chat,
  required Map<String, dynamic> reads,
}) {
  final text = chat?['lastMessageText'];
  if (text is! String || text.isEmpty) return false;
  final chats = reads['chats'];
  final read = chats is Map ? chats : const {};
  if (!read.containsKey(chatId)) return true;
  final last = _time(chat?['lastMessageTimestamp']);
  final seen = _time(read[chatId]);
  // Either time is missing only while it is being saved, which is now.
  return last != null && seen != null && last.isAfter(seen);
}
