import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/services/follow_service.dart';

/// Something on MarzNet that a message points to. The message holds only this,
/// so what people see is always the post or sound as it is now.
@immutable
class SharedThing {
  const SharedThing.post(this.id) : kind = 'post';
  const SharedThing.sound(this.id) : kind = 'sound';
  const SharedThing._(this.kind, this.id);

  final String kind;
  final String id;

  static SharedThing? of(Map<String, dynamic> message) {
    final shared = message['shared'];
    if (shared is! Map) return null;
    final kind = shared['kind'], id = shared['id'];
    return kind is String && id is String && ['post', 'sound'].contains(kind)
        ? SharedThing._(kind, id)
        : null;
  }

  Map<String, dynamic> toMap() => {'kind': kind, 'id': id};

  /// The line in the Inbox when no words came with it.
  String get summary => kind == 'sound' ? 'Shared a sound' : 'Shared a post';
}

/// Sends messages, and knows who someone writes to.
class MessageService {
  const MessageService();

  static final _store = FirebaseFirestore.instance;

  static String chatIdOf(String one, String other) => ([one, other]..sort()).join('_');

  /// An ID for a message that is about to be sent. Sending the same one twice
  /// leaves one message.
  String newId() => _store.collection('chats').doc().id;

  Future<void> send({
    required String to,
    required String id,
    String text = '',
    SharedThing? shared,
    String? about,
  }) async {
    final me = FirebaseAuth.instance.currentUser!.uid;
    final chat = _store.collection('chats').doc(chatIdOf(me, to));
    final message = chat.collection('messages').doc(id);
    final batch = _store.batch()
      ..set(
        chat,
        {
          'participants': [me, to]..sort(),
          'lastMessageText': text.isEmpty ? shared!.summary : text,
          'lastMessageTimestamp': FieldValue.serverTimestamp(),
          if (about != null) 'about': about,
        },
        SetOptions(merge: true),
      )
      ..set(message, {
        'senderId': me,
        'text': text,
        'timestamp': FieldValue.serverTimestamp(),
        if (shared != null) 'shared': shared.toMap(),
      });
    try {
      await batch.commit();
    } on FirebaseException catch (e) {
      // An earlier try got through, and only its answer was lost.
      if (e.code == 'permission-denied' && await _isSent(message, me)) return;
      rethrow;
    }
  }

  Future<bool> _isSent(DocumentReference<Map<String, dynamic>> message, String me) async {
    try {
      return (await message.get()).data()?['senderId'] == me;
    } catch (_) {
      return false;
    }
  }

  /// People to share with: who they write to, then who they follow.
  Future<List<String>> suggestions() async {
    final me = FirebaseAuth.instance.currentUser!.uid;
    final chats = await _store
        .collection('chats')
        .where('participants', arrayContains: me)
        .orderBy('lastMessageTimestamp', descending: true)
        .limit(24)
        .get();
    final recent = <({String uid, DateTime at})>[];
    for (final chat in chats.docs) {
      final people = chat.data()['participants'], at = chat.data()['lastMessageTimestamp'];
      if (people is! List || at is! Timestamp) continue;
      final other = people.whereType<String>().where((uid) => uid != me).firstOrNull;
      if (other != null) recent.add((uid: other, at: at.toDate()));
    }
    // How much they write to the latest few, counted by the database.
    final written = <String, int>{};
    await Future.wait([
      for (final chat in recent.take(12))
        () async {
          try {
            final count = await _store
                .collection('chats/${chatIdOf(me, chat.uid)}/messages')
                .where('senderId', isEqualTo: me)
                .count()
                .get();
            written[chat.uid] = count.count ?? 0;
          } catch (e) {
            debugPrint('Could not count messages: $e');
          }
        }(),
    ]);
    return suggestPeople(
      recent: recent,
      written: written,
      following: await FollowService.instance.load(),
      blocked: blockedPeople.value,
      now: DateTime.now(),
    );
  }
}

/// Puts people in order: someone written to often or lately comes first, and
/// people who are only followed come last. Nobody is made up.
List<String> suggestPeople({
  required List<({String uid, DateTime at})> recent,
  required Map<String, int> written,
  required Set<String> following,
  required DateTime now,
  Set<String> blocked = const {},
  int most = 24,
}) {
  final scores = <String, double>{};
  for (final (:uid, :at) in recent) {
    final days = now.difference(at).inHours / 24;
    // A chat from today counts as much as twenty messages, and half as much a
    // week later.
    scores[uid] = (written[uid] ?? 0).clamp(0, 60) + 20 / (1 + days / 7);
  }
  final ranked = scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
  return [
    for (final uid in {...ranked, ...following})
      if (!blocked.contains(uid)) uid,
  ].take(most).toList();
}
