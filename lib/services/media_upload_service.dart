import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:path/path.dart' as path;
import 'package:uuid/uuid.dart';

/// Uploads media to the only folder that `storage.rules` lets a user write to.
class MediaUploadService {
  MediaUploadService({FirebaseStorage? storage})
      : _storage = storage ?? FirebaseStorage.instance;

  final FirebaseStorage _storage;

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

  /// Uploads the file and returns its download URL.
  ///
  /// Takes bytes, not a path, because browsers do not give apps file paths.
  Future<String> upload({
    required String uid,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final contentType = contentTypeFor(fileName);
    if (contentType == null) {
      throw UnsupportedError('This file type is not supported.');
    }
    final extension = path.extension(fileName).toLowerCase();
    final ref =
        _storage.ref().child('user_uploads/$uid/${const Uuid().v4()}$extension');
    final snapshot = await ref.putData(
      bytes,
      SettableMetadata(contentType: contentType),
    );
    return snapshot.ref.getDownloadURL();
  }
}
