import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/sounds/post_sound.dart';
import 'package:myapp/web/web_video.dart';

typedef ChosenFile = ({String name, Uint8List bytes});

/// What someone wants to share.
sealed class PostDraft {
  const PostDraft({this.tags = const PostTags()});

  /// Who and what it is about.
  final PostTags tags;
}

class PhotoDraft extends PostDraft {
  const PhotoDraft({required this.photos, required this.caption, this.sound, super.tags});

  final List<ChosenFile> photos;
  final String caption;
  final SoundChoice? sound;
}

class VideoDraft extends PostDraft {
  const VideoDraft({
    required this.video,
    required this.caption,
    this.cover,
    this.sound,
    super.tags,
  });

  final XFile video;
  final String caption;

  /// The moment to show before it plays, or null for one near the start.
  final Duration? cover;
  final SoundChoice? sound;
}

class MusicDraft extends PostDraft {
  const MusicDraft({
    required this.file,
    required this.title,
    required this.artist,
    required this.caption,
    this.library,
    super.tags,
  });

  final ChosenFile file;
  final String title;
  final String artist;
  final String caption;

  /// Whether a rights group may be involved, when it also goes in the sound
  /// library. Null keeps it out.
  final String? library;
}

class ProductDraft extends PostDraft {
  const ProductDraft({
    required this.photos,
    required this.details,
  });

  final List<ChosenFile> photos;
  final ItemDetails details;
}

/// What sharing is doing now, and how far along it is when that is known.
typedef ShareProgress = void Function(String step, double? done);

/// Uploads a draft's files, then adds the post. If anything fails, nothing is
/// left behind.
class PostService {
  final _videos = VideoPrep();

  /// Answers with something to tell the person, when there is anything.
  Future<String?> share(PostDraft draft, {required String uid, required ShareProgress onProgress}) async {
    final uploads = MediaUploadService();
    var fields = <String, dynamic>{};
    SoundChoice? sound;
    try {
      switch (draft) {
        case PhotoDraft(:final photos, :final caption):
          sound = draft.sound;
          final media = await _photos(uid, photos, onProgress, (done) => fields = {'media': done});
          fields = {
            'type': 'main_post',
            'mediaUrl': media.first.url,
            'media': [for (final photo in media) photo.toMap()],
            'caption': caption,
          };
        case ProductDraft(:final photos, :final details):
          final media = await _photos(uid, photos, onProgress, (done) => fields = {'media': done});
          onProgress('Listing your item', null);
          // The server checks the price and adds the post.
          await Server.saveListing({
            ...details.toMap(),
            'media': [for (final photo in media) photo.toMap()],
          });
          postAdded.value++;
          return null;
        case VideoDraft(:final video, :final caption, :final cover):
          sound = draft.sound;
          onProgress('Preparing your video', 0);
          final ready = await _videos.prepare(
            video,
            cover: cover,
            onProgress: (done) => onProgress('Preparing your video', done),
          );
          onProgress('Uploading', 0);
          final media = await uploads.uploadVideo(
            uid: uid,
            video: ready,
            onProgress: (done) => onProgress('Uploading', done),
          );
          fields = {
            'type': 'video',
            // Lists and older versions of the app show the still picture.
            'mediaUrl': media.poster,
            'media': [media.toMap()],
            'caption': caption,
          };
        case MusicDraft(:final file, :final title, :final artist, :final caption):
          onProgress('Uploading', null);
          final url = await uploads.uploadMusic(
            uid: uid,
            fileName: file.name,
            bytes: file.bytes,
            onProgress: (done) => onProgress('Uploading', done),
          );
          fields = {
            'type': 'music',
            'musicUrl': url,
            'title': title,
            'artist': artist,
            'caption': caption,
          };
      }
      final post = FirebaseFirestore.instance.collection('posts').doc();
      fields.addAll(draft.tags.toMap(uid));
      if (sound != null) {
        onProgress('Adding the sound', null);
        await shareWithSound('sharePost', post, {...fields, 'sound': sound.toMap()});
        WebVideo.keepAll();
        postAdded.value++;
        return null;
      }
      onProgress('Sharing', null);
      await post.set({
        ...fields,
        // The security rules check this against the account.
        'audience': await ProfileService.isPrivate(uid) ? 'followers' : 'everyone',
        'authorId': uid,
        'timestamp': FieldValue.serverTimestamp(),
        'likes': <String>[],
        'commentCount': 0,
      });
      WebVideo.keepAll();
      postAdded.value++;
      if (draft case MusicDraft(library: final collecting?)) {
        onProgress('Adding it to Sounds', null);
        return await _toLibrary(post.id, collecting);
      }
      return null;
    } catch (_) {
      // Nothing shows these files, so do not keep paying for them.
      await uploads.deleteFiles(PostMedia.filesOf(fields));
      rethrow;
    }
  }

  /// The post is there whatever happens here, so nothing is thrown.
  static Future<String?> _toLibrary(String postId, String collecting) async {
    try {
      final like = await Server.trackToLibrary(postId, collecting);
      return like == null
          ? 'Shared, and added to Sounds.'
          : 'Shared. It sounds like \u201c$like\u201d, so MarzNet checks it before it is in Sounds.';
    } on ServerException catch (e) {
      return 'Shared, but it is not in Sounds. ${e.message}';
    } catch (e) {
      debugPrint('Could not add a track to Sounds: $e');
      return 'Shared, but it could not be added to Sounds.';
    }
  }

  /// Has the server join a sound to [post]. When its answer gets lost, the post
  /// may still be there, and its files must then be kept.
  static Future<void> shareWithSound(
    String endpoint,
    DocumentReference<Map<String, dynamic>> post,
    Map<String, dynamic> fields,
  ) async {
    try {
      await Server.shareWithSound(endpoint, {...fields, 'id': post.id});
    } catch (_) {
      final there = await post.get().then((found) => found.exists, onError: (_) => false);
      if (!there) rethrow;
    }
  }

  Future<List<PostMedia>> _photos(
    String uid,
    List<ChosenFile> photos,
    ShareProgress onProgress,
    ValueChanged<List<Map<String, dynamic>>> onUploaded,
  ) async {
    final media = <PostMedia>[];
    for (final (index, photo) in photos.indexed) {
      onProgress(
        photos.length == 1 ? 'Uploading' : 'Uploading photo ${index + 1} of ${photos.length}',
        index / photos.length,
      );
      media.add(
        await MediaUploadService().uploadPostPhoto(
          uid: uid,
          fileName: photo.name,
          bytes: photo.bytes,
        ),
      );
      onUploaded([for (final done in media) done.toMap()]);
    }
    return media;
  }

  Future<void> cancelVideo() => _videos.cancel();
}
