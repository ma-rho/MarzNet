import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/feed.dart';

/// The most posts someone can keep at the top of their profile. The security
/// rules have the same limit.
const mostPinned = 3;

const _pinnedKey = '_pinned';

extension Pinned on FeedPost {
  /// Whether this copy shows at the top because its author pinned it.
  bool get isPinned => data[_pinnedKey] == true;
}

/// The IDs in someone's own order, the last one pinned first.
List<String> pinnedIds(Map<String, dynamic>? user) => switch (user?['pinned']) {
      final List<Object?> ids => ids.whereType<String>().take(mostPinned).toList(),
      _ => const [],
    };

/// Everything about pinning posts to a profile.
abstract final class Pins {
  /// Changes when the signed-in person pins something, so their profile reloads.
  static final ValueNotifier<int> changed = ValueNotifier(0);

  static DocumentReference<Map<String, dynamic>> _user(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid);
  static DocumentReference<Map<String, dynamic>> _post(String id) =>
      FirebaseFirestore.instance.collection('posts').doc(id);

  static Future<bool> has(String uid, String postId) async =>
      pinnedIds((await _user(uid).get()).data()).contains(postId);

  /// What [uid] pinned, as this person may see it. Anything that is gone,
  /// hidden or not really theirs is left out.
  static Future<List<FeedPost>> of(String uid, {required bool isOwn}) async {
    try {
      final ids = pinnedIds((await _user(uid).get()).data());
      final found = await Future.wait([for (final id in ids) _load(id)]);
      return [
        for (final post in found.nonNulls)
          if (post.authorId == uid && !post.isStory && (isOwn || !post.isPaused))
            FeedPost(id: post.id, data: {...post.data, _pinnedKey: true}, cursor: post.cursor),
      ];
    } catch (e) {
      // The posts still show in their usual place.
      debugPrint('Could not load pinned posts: $e');
      return const [];
    }
  }

  static Future<FeedPost?> _load(String id) async {
    try {
      final doc = await _post(id).get();
      return doc.exists ? FeedPost.of(doc) : null;
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  /// Pins [postId], or takes it off. False when there is no room for another.
  static Future<bool> set(String uid, String postId, {required bool on}) async {
    final room = await FirebaseFirestore.instance.runTransaction((transaction) async {
      var ids = pinnedIds((await transaction.get(_user(uid))).data());
      if (on && ids.length >= mostPinned && !ids.contains(postId)) {
        // One that was deleted should not take up a place.
        final docs = [for (final id in ids) await transaction.get(_post(id))];
        ids = [for (final doc in docs) if (doc.exists) doc.id];
        if (ids.length >= mostPinned) return false;
      }
      transaction.update(_user(uid), {
        'pinned': [
          if (on) postId,
          for (final id in ids) if (id != postId) id,
        ],
      });
      return true;
    });
    if (room) changed.value++;
    return room;
  }
}

/// Puts pinned posts before the rest of a profile, and never shows one twice.
class PinnedFirst {
  PinnedFirst(this._load);

  final Future<List<FeedPost>> Function() _load;
  List<FeedPost> _pinned = const [];
  bool _placed = false;

  /// Call this whenever the profile starts from the top.
  Future<void> start() async {
    _pinned = await _load();
    _placed = false;
  }

  List<FeedPost> into(List<FeedPost> page) {
    final ids = {for (final post in _pinned) post.id};
    final first = _placed ? const <FeedPost>[] : _pinned;
    _placed = true;
    return [
      ...first,
      for (final post in page) if (!ids.contains(post.id)) post,
    ];
  }
}
