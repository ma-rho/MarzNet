import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_service.dart' show ChosenFile, PostService, ShareProgress;
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/web/web_video.dart';

/// Who can watch a story. The names are what the database stores.
enum StoryAudience {
  everyone('Everyone'),
  followers('Followers');

  const StoryAudience(this.label);

  final String label;
}

/// A photo or video that can be seen for 24 hours.
///
/// This is only the notice that it exists. What it shows comes from
/// [StoryService.load], which the database refuses to people it is not for.
class Story {
  const Story({
    required this.id,
    required this.authorId,
    required this.postedAt,
    this.audience = StoryAudience.everyone,
  });

  static const lifetime = Duration(hours: 24);

  /// The stories seen since the app was opened.
  static final ValueNotifier<Set<String>> seen = ValueNotifier(const {});

  final String id;
  final String authorId;
  final DateTime postedAt;
  final StoryAudience audience;

  /// The stories [authorId]'s record says are up, oldest first. Followers-only
  /// ones are left out unless [isFollower].
  static List<Story> fromRecord(
    String authorId,
    Map<String, dynamic> record, {
    required DateTime now,
    required bool isFollower,
  }) {
    final items = record['items'];
    if (items is! Map) return const [];
    final stories = <Story>[];
    for (final MapEntry(:key, :value) in items.entries) {
      if (key is! String || value is! Map) continue;
      final audience = StoryAudience.values.asNameMap()[value['audience']];
      if (audience == null || (audience == StoryAudience.followers && !isFollower)) continue;
      // A story that is still being saved has no time from the server yet.
      final time = value['at'];
      final postedAt = time is Timestamp ? time.toDate() : now;
      if (now.difference(postedAt) >= lifetime) continue;
      stories.add(Story(id: key, authorId: authorId, postedAt: postedAt, audience: audience));
    }
    return stories..sort((a, b) => a.postedAt.compareTo(b.postedAt));
  }

  /// One list per person: people [following] first, then the newest.
  static List<List<Story>> arrange(
    Map<String, Map<String, dynamic>> records, {
    required DateTime now,
    required Set<String> following,
    required String? me,
  }) {
    final groups = [
      for (final MapEntry(key: uid, value: record) in records.entries)
        if (fromRecord(uid, record, now: now, isFollower: uid == me || following.contains(uid))
            case final stories when stories.isNotEmpty)
          stories,
    ];
    return groups
      ..sort((a, b) {
        final aFirst = following.contains(a.first.authorId);
        final bFirst = following.contains(b.first.authorId);
        if (aFirst != bFirst) return aFirst ? -1 : 1;
        return b.last.postedAt.compareTo(a.last.postedAt);
      });
  }
}

/// What a story shows.
typedef StoryContent = ({PostMedia media, String caption, PostSound? sound});

typedef StoryViewer = ({String uid, DateTime seenAt});

/// A story waiting to be shared.
sealed class StoryDraft {
  const StoryDraft();
}

class PhotoStory extends StoryDraft {
  const PhotoStory(this.photo);

  final ChosenFile photo;
}

class VideoStory extends StoryDraft {
  const VideoStory(this.video, {this.cover});

  final XFile video;

  /// The moment to show before it plays, or null for one near the start.
  final Duration? cover;
}

/// Stories live apart from posts: `stories/{person}` says which ones someone
/// has up, and `stories/{person}/items/{story}` holds each one.
class StoryService {
  final _videos = VideoPrep();

  static CollectionReference<Map<String, dynamic>> get _stories =>
      FirebaseFirestore.instance.collection('stories');

  static DocumentReference<Map<String, dynamic>> _item(Story story) =>
      _stories.doc(story.authorId).collection('items').doc(story.id);

  /// The records of everyone with a story from the last day.
  static Stream<Map<String, Map<String, dynamic>>> watch() => _stories
      .where(
        'latestAt',
        isGreaterThan: Timestamp.fromDate(DateTime.now().subtract(Story.lifetime)),
      )
      .orderBy('latestAt', descending: true)
      .limit(100)
      .snapshots()
      .map((found) => {for (final doc in found.docs) doc.id: doc.data()});

  /// What [story] shows, or null when it is gone.
  Future<StoryContent?> load(Story story) async {
    final data = (await _item(story).get()).data();
    final media = data == null ? null : PostMedia.of(data).firstOrNull;
    if (media == null) return null;
    final caption = data!['caption'];
    return (
      media: media,
      caption: caption is String ? caption.trim() : '',
      sound: PostSound.of(data),
    );
  }

  Future<void> create(
    StoryDraft draft, {
    required String uid,
    required String caption,
    required StoryAudience audience,
    required ShareProgress onProgress,
    SoundChoice? sound,
  }) async {
    final uploads = MediaUploadService();
    final PostMedia media;
    switch (draft) {
      case PhotoStory(:final photo):
        onProgress('Uploading', null);
        media = PostMedia(
          url: await uploads.uploadPhoto(uid: uid, fileName: photo.name, bytes: photo.bytes),
        );
      case VideoStory(:final video, :final cover):
        onProgress('Preparing your video', 0);
        final ready = await _videos.prepare(
          video,
          cover: cover,
          onProgress: (done) => onProgress('Preparing your video', done),
        );
        onProgress('Uploading', 0);
        media = await uploads.uploadVideo(
          uid: uid,
          video: ready,
          onProgress: (done) => onProgress('Uploading', done),
        );
    }
    final fields = {
      'media': [media.toMap()],
    };
    try {
      // A private account shows its stories to followers only.
      final seenBy = await ProfileService.isPrivate(uid) ? StoryAudience.followers : audience;
      final record = _stories.doc(uid);
      final item = record.collection('items').doc();
      if (sound != null) {
        onProgress('Adding the sound', null);
        await PostService.shareWithSound('shareStory', item, {
          ...fields,
          'audience': seenBy.name,
          'caption': caption,
          'sound': sound.toMap(),
        });
        WebVideo.keepAll();
        unawaited(_clearExpired(uid));
        return;
      }
      onProgress('Sharing', null);
      final batch = FirebaseFirestore.instance.batch()
        ..set(item, {
          ...fields,
          'audience': seenBy.name,
          'caption': caption,
          'postedAt': FieldValue.serverTimestamp(),
        })
        ..set(
          record,
          {
            'latestAt': FieldValue.serverTimestamp(),
            'items': {
              item.id: {'at': FieldValue.serverTimestamp(), 'audience': seenBy.name},
            },
          },
          SetOptions(merge: true),
        );
      await batch.commit();
    } catch (_) {
      await uploads.deleteFiles(PostMedia.filesOf(fields));
      rethrow;
    }
    WebVideo.keepAll();
    unawaited(_clearExpired(uid));
  }

  Future<void> cancelVideo() => _videos.cancel();

  Future<void> delete(Story story) async {
    final record = _stories.doc(story.authorId);
    final fields = (await _item(story).get()).data() ?? const {};
    await _removeFromRecord(record, {story.id});
    await _erase(_item(story), fields);
  }

  /// Notes that [viewer] has seen [story]. Only its author can read this.
  Future<void> markSeen(Story story, {required String viewer}) async {
    try {
      await _item(story)
          .collection('views')
          .doc(viewer)
          .set({'seenAt': FieldValue.serverTimestamp()});
    } catch (e) {
      debugPrint('Could not note that a story was seen: $e');
    }
  }

  Future<int> countViewers(Story story) async =>
      (await _item(story).collection('views').count().get()).count ?? 0;

  /// The latest people to see your own [story].
  Future<List<StoryViewer>> viewers(Story story) async {
    final found = await _item(story)
        .collection('views')
        .orderBy('seenAt', descending: true)
        .limit(200)
        .get();
    return [
      for (final doc in found.docs)
        if (doc.data()['seenAt'] case final Timestamp time) (uid: doc.id, seenAt: time.toDate()),
    ];
  }

  static Future<void> _removeFromRecord(
    DocumentReference<Map<String, dynamic>> record,
    Set<String> ids,
  ) =>
      FirebaseFirestore.instance.runTransaction((transaction) async {
        final data = (await transaction.get(record)).data();
        if (data == null) return;
        final left = {
          for (final MapEntry(:key, :value) in ((data['items'] as Map?) ?? const {}).entries)
            if (!ids.contains(key)) key as String: value,
        };
        final times = [
          for (final value in left.values)
            if (value is Map && value['at'] is Timestamp) value['at'] as Timestamp,
        ]..sort();
        times.isEmpty
            ? transaction.delete(record)
            : transaction.set(record, {'latestAt': times.last, 'items': left});
      });

  /// Deletes a story with its files and its list of viewers.
  static Future<void> _erase(
    DocumentReference<Map<String, dynamic>> item,
    Map<String, dynamic> fields,
  ) async {
    while (true) {
      final views = await item.collection('views').limit(400).get();
      if (views.docs.isEmpty) break;
      final batch = FirebaseFirestore.instance.batch();
      for (final view in views.docs) {
        batch.delete(view.reference);
      }
      await batch.commit();
    }
    await item.delete();
    await MediaUploadService().deleteFiles(PostMedia.filesOf(fields));
  }

  /// Clears away this person's own expired stories, so their files stop
  /// costing money. Runs after they share a new one.
  static Future<void> _clearExpired(String uid) async {
    try {
      final record = _stories.doc(uid);
      // A little late, so a phone whose clock is fast never deletes early.
      final before = DateTime.now().subtract(Story.lifetime + const Duration(hours: 1));
      final expired = await record
          .collection('items')
          .where('postedAt', isLessThan: Timestamp.fromDate(before))
          .limit(20)
          .get();
      if (expired.docs.isEmpty) return;
      await _removeFromRecord(record, {for (final doc in expired.docs) doc.id});
      for (final doc in expired.docs) {
        await _erase(doc.reference, doc.data());
      }
    } catch (e) {
      debugPrint('Could not clear old stories: $e');
    }
  }
}

/// Where to start in someone's stories: the first not seen yet.
int firstUnseen(List<Story> stories, Set<String> seen) =>
    math.max(0, stories.indexWhere((story) => !seen.contains(story.id)));
