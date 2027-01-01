import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:myapp/web/browser.dart';

/// How large a photo is kept. The number is its shorter side in pixels; the
/// other side follows, so nothing is cropped or stretched.
enum PhotoSize {
  /// Sharp across the full width of any current phone.
  post(1440),

  /// Profile pictures are only ever shown small.
  profile(640),

  /// The small copy that grids use.
  thumb(400);

  const PhotoSize(this.shortSide);

  final int shortSide;
}

/// A photo that is ready to upload.
typedef PreparedPhoto = ({Uint8List bytes, String extension});

/// Thrown when a file is not a photo this phone can read.
class PhotoException implements Exception {
  const PhotoException();

  @override
  String toString() => 'That photo could not be prepared. Please try another one.';
}

/// Shrinks a photo before it is uploaded, to save storage and data.
///
/// Small photos are never enlarged. Hidden details such as where it was taken
/// are left out, because anyone can download a public photo.
Future<PreparedPhoto> preparePhoto(
  Uint8List bytes, {
  required String extension,
  PhotoSize size = PhotoSize.post,
}) async {
  final kind = extension.toLowerCase();
  // Shrinking a GIF would stop it moving.
  if (kind == '.gif') return (bytes: bytes, extension: kind);
  // Pictures with see-through parts need a format that keeps them.
  final format = kind == '.png' || kind == '.webp' ? CompressFormat.webp : CompressFormat.jpeg;
  // A thumbnail is too small for the difference to show.
  final quality = size == PhotoSize.thumb ? 80 : photoQuality;
  try {
    if (kIsWeb) {
      return await Browser.shrinkPhoto(
        bytes,
        shortSide: size.shortSide,
        quality: quality / 100,
        seeThrough: format == CompressFormat.webp,
      );
    }
    final small = await FlutterImageCompress.compressWithList(
      bytes,
      minWidth: size.shortSide,
      minHeight: size.shortSide,
      quality: quality,
      format: format,
    );
    if (small.isEmpty) throw const PhotoException();
    return (bytes: small, extension: format == CompressFormat.webp ? '.webp' : '.jpg');
  } catch (e) {
    debugPrint('Could not shrink a photo: $e');
    throw const PhotoException();
  }
}

/// High enough that people should not see a difference on a phone.
const photoQuality = 88;

/// How large [bytes] is as a picture, without decoding all of it.
Future<({int width, int height})?> photoShape(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final picture = await ui.ImageDescriptor.encoded(buffer);
    final shape = (width: picture.width, height: picture.height);
    picture.dispose();
    buffer.dispose();
    return shape;
  } catch (e) {
    debugPrint('Could not measure a photo: $e');
    return null;
  }
}

/// Turned on by main(). Tests have no phone storage to keep pictures in.
bool keepPhotosOnPhone = false;

/// A photo from MarzNet. Once downloaded it stays on the phone for a while, so
/// opening the app again does not download it again.
///
/// [width] is how many pixels wide it is shown, to save memory.
ImageProvider networkPhoto(String url, {int? width}) {
  final ImageProvider photo =
      keepPhotosOnPhone && !kIsWeb ? CachedNetworkImageProvider(url)
          // Browsers may only allow a photo as a plain image element.
          : NetworkImage(url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback);
  return width == null
      ? photo
      : ResizeImage(photo, width: width, policy: ResizeImagePolicy.fit);
}
