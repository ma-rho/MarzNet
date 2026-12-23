import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/services/media_upload_service.dart';

/// A picture that can be seen for 24 hours. Stored as a post of type "story".
class Story {
  const Story({
    required this.id,
    required this.authorId,
    required this.imageUrl,
    required this.postedAt,
    this.caption = '',
  });

  static const lifetime = Duration(hours: 24);

  final String id;
  final String authorId;
  final String imageUrl;
  final DateTime postedAt;
  final String caption;

  /// Null when [post] is not a story that can be shown now.
  static Story? fromPost(String id, Map<String, dynamic> post, {required DateTime now}) {
    final url = post['mediaUrl'];
    final author = post['authorId'];
    if (post['type'] != 'story' || url is! String || url.isEmpty) return null;
    if (author is! String || author.isEmpty) return null;
    // A story that is still being saved has no time from the server yet.
    final time = post['timestamp'];
    final postedAt = time is Timestamp ? time.toDate() : now;
    if (now.difference(postedAt) >= lifetime) return null;
    final caption = post['caption'];
    return Story(
      id: id,
      authorId: author,
      imageUrl: url,
      postedAt: postedAt,
      caption: caption is String ? caption.trim() : '',
    );
  }

  /// One list per person, oldest story first. People with the newest stories
  /// come first.
  static List<List<Story>> byAuthor(Iterable<Story> stories) {
    final sorted = [...stories]..sort((a, b) => a.postedAt.compareTo(b.postedAt));
    final groups = <String, List<Story>>{};
    for (final story in sorted) {
      groups.putIfAbsent(story.authorId, () => []).add(story);
    }
    return groups.values.toList()
      ..sort((a, b) => b.last.postedAt.compareTo(a.last.postedAt));
  }
}

class StoryService {
  CollectionReference<Map<String, dynamic>> get _posts =>
      FirebaseFirestore.instance.collection('posts');

  Future<void> create({
    required String uid,
    required String fileName,
    required Uint8List bytes,
    required String caption,
  }) async {
    final url = await MediaUploadService().uploadPhoto(uid: uid, fileName: fileName, bytes: bytes);
    try {
      await _posts.add({
        'type': 'story',
        'mediaUrl': url,
        'caption': caption,
        'timestamp': FieldValue.serverTimestamp(),
        'authorId': uid,
        'likes': <String>[],
        'commentCount': 0,
      });
    } catch (_) {
      await MediaUploadService().deleteFiles([url]);
      rethrow;
    }
  }

  Future<void> delete(Story story) async {
    await _posts.doc(story.id).delete();
    await MediaUploadService().deleteFiles([story.imageUrl]);
  }
}
