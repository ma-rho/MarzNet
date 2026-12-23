import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/photos.dart';
import 'package:path/path.dart' as path;
import 'package:uuid/uuid.dart';

/// Uploads media to the only folder that `storage.rules` lets a user write to.
class MediaUploadService {
  MediaUploadService({FirebaseStorage? storage}) : _givenStorage = storage;

  final FirebaseStorage? _givenStorage;
  FirebaseStorage get _storage => _givenStorage ?? FirebaseStorage.instance;

  // Keep in step with validMedia() in storage.rules.
  static const Map<String, String> _contentTypes = {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'gif': 'image/gif',
    'heic': 'image/heic',
    'heif': 'image/heif',
    'mp3': 'audio/mpeg',
    'wav': 'audio/wav',
  };

  static String? contentTypeFor(String filePath) =>
      _contentTypes[path.extension(filePath).replaceFirst('.', '').toLowerCase()];

  /// Uploads the file and returns its download URL. Photos are shrunk first.
  ///
  /// Takes bytes, not a path, because browsers do not give apps file paths.
  Future<String> upload({
    required String uid,
    required String fileName,
    required Uint8List bytes,
    PhotoSize photoSize = PhotoSize.post,
  }) async {
    var extension = path.extension(fileName).toLowerCase();
    var file = bytes;
    if (!(contentTypeFor(fileName)?.startsWith('audio/') ?? false)) {
      final photo = await preparePhoto(bytes, extension: extension, size: photoSize);
      file = photo.bytes;
      extension = photo.extension;
    }
    final contentType = contentTypeFor('file$extension');
    if (contentType == null) {
      throw UnsupportedError('This file type is not supported.');
    }
    final ref = _storage.ref().child('user_uploads/$uid/${const Uuid().v4()}$extension');
    final snapshot = await ref.putData(
      file,
      SettableMetadata(
        contentType: contentType,
        // Every file has its own name and never changes, so phones can keep
        // it. "private" stops shared caches holding on to deleted files.
        cacheControl: 'private, max-age=31536000',
      ),
    );
    return snapshot.ref.getDownloadURL();
  }

  /// Deletes files that nothing shows any more, so they stop costing money.
  ///
  /// Never throws: a file left behind is not worth troubling anyone about.
  Future<void> deleteFiles(Iterable<Object?> urls) async {
    for (final url in urls.whereType<String>().toSet()) {
      // Profile pictures can come from Google, which are not ours to delete.
      if (!url.contains('firebasestorage') || !url.contains('user_uploads')) continue;
      try {
        await _storage.refFromURL(url).delete();
      } catch (e) {
        debugPrint('Could not delete a file: $e');
      }
    }
  }
}

/// The files a post keeps in storage.
List<Object?> postFiles(Map<String, dynamic> post) =>
    [post['mediaUrl'], post['musicUrl'], post['productImageUrl']];
