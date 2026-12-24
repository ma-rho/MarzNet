import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/price.dart';
import 'package:myapp/services/video_prep.dart';

typedef ChosenFile = ({String name, Uint8List bytes});

/// What someone wants to share.
sealed class PostDraft {
  const PostDraft({this.itemId});

  /// One of the author's own listings that this post points to.
  final String? itemId;
}

class PhotoDraft extends PostDraft {
  const PhotoDraft({required this.photos, required this.caption, super.itemId});

  final List<ChosenFile> photos;
  final String caption;
}

class VideoDraft extends PostDraft {
  const VideoDraft({required this.video, required this.caption, super.itemId});

  final XFile video;
  final String caption;
}

class MusicDraft extends PostDraft {
  const MusicDraft({
    required this.file,
    required this.title,
    required this.artist,
    required this.caption,
    super.itemId,
  });

  final ChosenFile file;
  final String title;
  final String artist;
  final String caption;
}

class ProductDraft extends PostDraft {
  const ProductDraft({
    required this.photos,
    required this.name,
    required this.description,
    required this.price,
  });

  final List<ChosenFile> photos;
  final String name;
  final String description;
  final Price price;
}

/// What sharing is doing now, and how far along it is when that is known.
typedef ShareProgress = void Function(String step, double? done);

/// Uploads a draft's files, then adds the post. If anything fails, nothing is
/// left behind.
class PostService {
  final _videos = VideoPrep();

  Future<void> share(PostDraft draft, {required String uid, required ShareProgress onProgress}) async {
    final uploads = MediaUploadService();
    var fields = <String, dynamic>{};
    try {
      switch (draft) {
        case PhotoDraft(:final photos, :final caption):
          final media = await _photos(uid, photos, onProgress, (done) => fields = {'media': done});
          fields = {
            'type': 'main_post',
            'mediaUrl': media.first.url,
            'media': [for (final photo in media) photo.toMap()],
            'caption': caption,
          };
        case ProductDraft(:final photos, :final name, :final description, :final price):
          final media = await _photos(uid, photos, onProgress, (done) => fields = {'media': done});
          fields = {
            'type': 'product',
            'productImageUrl': media.first.url,
            'media': [for (final photo in media) photo.toMap()],
            'productName': name,
            'description': description,
            'price': price.amount,
            'currency': price.currency,
          };
        case VideoDraft(:final video, :final caption):
          onProgress('Preparing your video', 0);
          final ready = await _videos.prepare(
            video,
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
      onProgress('Sharing', null);
      await FirebaseFirestore.instance.collection('posts').add({
        ...fields,
        if (draft.itemId != null) 'productId': draft.itemId,
        'authorId': uid,
        'timestamp': FieldValue.serverTimestamp(),
        'likes': <String>[],
        'commentCount': 0,
      });
      postAdded.value++;
    } catch (_) {
      // Nothing shows these files, so do not keep paying for them.
      await uploads.deleteFiles(PostMedia.filesOf(fields));
      rethrow;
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

/// Turns what was typed into a price, or null when it is not one.
Price? readPrice(String typed, String currency) {
  final amount = double.tryParse(typed.trim().replaceAll(',', '.'));
  if (amount == null || !amount.isFinite) return null;
  final rounded = (amount * 100).roundToDouble() / 100;
  return rounded <= 0 ? null : Price(rounded, currency);
}
