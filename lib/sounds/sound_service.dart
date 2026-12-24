import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/sounds/sound.dart';

/// Reads the sound library. Only the server changes it.
class SoundService {
  static CollectionReference<Map<String, dynamic>> get _sounds =>
      FirebaseFirestore.instance.collection('sounds');

  /// Sounds everyone can hear, newest first.
  ///
  /// The database does the choice that leaves least; [SoundFilters.matches]
  /// does the rest.
  static PostSource library(SoundFilters filters) => (after, limit) {
        Query<Map<String, dynamic>> sounds = _sounds.where('status', isEqualTo: 'live');
        if (filters.searchWord case final word?) {
          sounds = sounds.where('searchWords', arrayContains: word);
        } else if (filters.mood case final mood?) {
          sounds = sounds.where('moods', arrayContains: mood.name);
        } else if (filters.genre case final genre?) {
          sounds = sounds.where('genre', isEqualTo: genre.name);
        } else if (filters.kind case final kind?) {
          sounds = sounds.where('kind', isEqualTo: kind.name);
        }
        return _page(sounds, after, limit);
      };

  /// Someone's own sounds, including any they have withdrawn.
  static PostSource by(String uid) =>
      (after, limit) => _page(_sounds.where('creatorId', isEqualTo: uid), after, limit);

  static Future<List<FeedPost>> _page(
    Query<Map<String, dynamic>> sounds,
    FeedPost? after,
    int limit,
  ) async {
    var page = sounds.orderBy('createdAt', descending: true).limit(limit);
    if (after?.cursor != null) page = page.startAfterDocument(after!.cursor!);
    return [for (final doc in (await page.get()).docs) FeedPost.of(doc)];
  }

  /// Null when it was deleted or withdrawn.
  static Future<Sound?> load(String id) async {
    try {
      final doc = await _sounds.doc(id).get();
      return doc.exists ? Sound(FeedPost.of(doc)) : null;
    } on FirebaseException catch (e) {
      // The database will not show a withdrawn sound to anyone else.
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  static Future<List<Sound>> loadAll(Iterable<String> ids) async =>
      (await Future.wait([for (final id in ids) load(id)])).nonNulls.toList();

  static CollectionReference<Map<String, dynamic>>? get _recent {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return uid == null
        ? null
        : FirebaseFirestore.instance.collection('users').doc(uid).collection('recentSounds');
  }

  /// The last 30 sounds this person played.
  static Future<List<Sound>> recent() async {
    final list = await _recent?.orderBy('playedAt', descending: true).limit(30).get();
    return loadAll([for (final doc in list?.docs ?? const []) doc.id as String]);
  }

  static Future<void> played(String id) async {
    try {
      await _recent?.doc(id).set({'playedAt': FieldValue.serverTimestamp()});
    } catch (e) {
      // Not worth interrupting anyone's listening.
      debugPrint('Could not remember a sound: $e');
    }
  }

  /// Whether this person works for MarzNet, and may add to the free library.
  static Future<bool> isStaff() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return false;
    try {
      return (await FirebaseFirestore.instance.collection('staff').doc(uid).get()).exists;
    } catch (_) {
      return false;
    }
  }
}

/// Tells lists that someone added or changed a sound.
final ValueNotifier<int> soundsChanged = ValueNotifier(0);
