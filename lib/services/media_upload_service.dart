import 'package:audio_decoder/audio_decoder.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';
import 'package:myapp/services/video_prep.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/web/web_video.dart';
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
    'm4a': 'audio/mp4',
    'mp4': 'video/mp4',
    'wav': 'audio/wav',
    'zip': 'application/zip',
  };

  static String? contentTypeFor(String filePath) =>
      _contentTypes[path.extension(filePath).replaceFirst('.', '').toLowerCase()];

  /// Shrinks a photo, uploads it and returns its download URL.
  ///
  /// Takes bytes, not a path, because browsers do not give apps file paths.
  Future<String> uploadPhoto({
    required String uid,
    required String fileName,
    required Uint8List bytes,
    PhotoSize size = PhotoSize.post,
  }) async {
    final photo = await preparePhoto(bytes, extension: path.extension(fileName), size: size);
    return _put(uid, photo.bytes, photo.extension);
  }

  /// Uploads a photo for a post, with the small copy that grids use.
  Future<PostMedia> uploadPostPhoto({
    required String uid,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final extension = path.extension(fileName);
    final photo = await preparePhoto(bytes, extension: extension);
    final small = await preparePhoto(bytes, extension: extension, size: PhotoSize.thumb);
    final shape = await photoShape(photo.bytes);
    final urls = await _putAll(uid, [
      (photo.bytes, photo.extension),
      (small.bytes, small.extension),
    ]);
    return PostMedia(
      url: urls[0],
      thumb: urls[1],
      width: shape?.width,
      height: shape?.height,
    );
  }

  /// Uploads a video that [VideoPrep] has made ready, and its still picture.
  Future<PostMedia> uploadVideo({
    required String uid,
    required PreparedVideo video,
    ValueChanged<double>? onProgress,
  }) async {
    final poster = await preparePhoto(video.poster, extension: '.jpg');
    final small = await preparePhoto(video.poster, extension: '.jpg', size: PhotoSize.thumb);
    // The still shows the video the right way up, whatever its file says.
    final shape = await photoShape(poster.bytes);
    final made = video.url;
    final urls = [
      if (made != null) made,
      ...await _putAll(
        uid,
        [
          if (made == null) (video.bytes, '.mp4'),
          (poster.bytes, poster.extension),
          (small.bytes, small.extension),
        ],
        onProgress: onProgress,
      ),
    ];
    return PostMedia(
      isVideo: true,
      url: urls[0],
      poster: urls[1],
      thumb: urls[2],
      width: shape?.width ?? video.details.width,
      height: shape?.height ?? video.details.height,
      seconds: (video.details.length.inMilliseconds / 1000).ceil(),
    );
  }

  /// Uploads music. MP3 and M4A go up untouched; WAV is far larger than it
  /// needs to be, so it becomes high-quality AAC.
  Future<String> uploadMusic({
    required String uid,
    required String fileName,
    required Uint8List bytes,
    ValueChanged<double>? onProgress,
  }) async {
    var extension = path.extension(fileName).toLowerCase();
    var music = bytes;
    if (extension == '.wav' && kIsWeb) {
      // The server makes it smaller, as browsers cannot.
      final sent = await uploadRecording(
        uid: uid,
        fileName: fileName,
        bytes: bytes,
        onProgress: onProgress,
      );
      final made = await Server.ask(
        'makeMusic',
        {'path': sent},
        wait: const Duration(minutes: 3),
      );
      return made['url'] as String;
    }
    if (extension == '.wav') {
      music = await AudioDecoder.convertToBytes(
        bytes,
        formatHint: 'wav',
        format: AudioFormat.m4a,
        options: const M4aOptions(bitRate: 256000),
      );
      extension = '.m4a';
    }
    return _put(uid, music, extension, onProgress: onProgress);
  }

  /// Sends a recording to the server, exactly as it is. Nobody can open it
  /// there, so this returns its place and not an address.
  Future<String> uploadRecording({
    required String uid,
    required String fileName,
    required Uint8List bytes,
    ValueChanged<double>? onProgress,
  }) async {
    final extension = path.extension(fileName).toLowerCase();
    final ref = _storage.ref().child('sound_uploads/$uid/${const Uuid().v4()}$extension');
    await _send(ref, bytes, extension, onProgress: onProgress);
    return ref.fullPath;
  }

  /// Sends a file that will be for sale. Only the server can open it. Returns
  /// its place.
  Future<String> uploadForSale({
    required String uid,
    required String fileName,
    required Uint8List bytes,
    ValueChanged<double>? onProgress,
  }) async {
    final extension = path.extension(fileName).toLowerCase();
    final ref = _storage.ref().child('digital_uploads/$uid/${const Uuid().v4()}$extension');
    await _send(ref, bytes, extension, onProgress: onProgress);
    return ref.fullPath;
  }

  /// Uploads files that belong together: all of them, or none.
  Future<List<String>> _putAll(
    String uid,
    List<(Uint8List, String)> files, {
    ValueChanged<double>? onProgress,
  }) async {
    final urls = <String>[];
    try {
      for (final (index, (bytes, extension)) in files.indexed) {
        // The first file is the large one, so it is the one worth reporting.
        urls.add(await _put(uid, bytes, extension, onProgress: index == 0 ? onProgress : null));
      }
      return urls;
    } catch (_) {
      await deleteFiles(urls);
      rethrow;
    }
  }

  Future<String> _put(
    String uid,
    Uint8List bytes,
    String extension, {
    ValueChanged<double>? onProgress,
  }) async {
    final ref = _storage.ref().child('user_uploads/$uid/${const Uuid().v4()}$extension');
    await _send(ref, bytes, extension, onProgress: onProgress);
    return ref.getDownloadURL();
  }

  Future<void> _send(
    Reference ref,
    Uint8List bytes,
    String extension, {
    ValueChanged<double>? onProgress,
  }) async {
    final contentType = contentTypeFor('file$extension');
    if (contentType == null) {
      throw UnsupportedError('This file type is not supported.');
    }
    final task = ref.putData(
      bytes,
      SettableMetadata(
        contentType: contentType,
        // Every file has its own name and never changes, so phones can keep
        // it. "private" stops shared caches holding on to deleted files.
        cacheControl: 'private, max-age=31536000',
      ),
    );
    final progress = onProgress == null
        ? null
        : task.snapshotEvents.listen(
            (event) {
              if (event.totalBytes > 0) onProgress(event.bytesTransferred / event.totalBytes);
            },
            // The task itself reports a failure.
            onError: (_) {},
          );
    try {
      await task;
    } finally {
      await progress?.cancel();
    }
  }

  /// Deletes files that nothing shows any more, so they stop costing money.
  ///
  /// Never throws: a file left behind is not worth troubling anyone about.
  Future<void> deleteFiles(Iterable<Object?> urls) async {
    for (final url in urls.whereType<String>().toSet()) {
      // Profile pictures can come from Google, which are not ours to delete.
      if (!url.contains('firebasestorage') || !url.contains('user_uploads')) continue;
      // Nothing was shared, so it is still needed for the next try.
      if (kIsWeb && WebVideo.isWaiting(url)) continue;
      try {
        await _storage.refFromURL(url).delete();
      } catch (e) {
        debugPrint('Could not delete a file: $e');
      }
    }
  }
}
