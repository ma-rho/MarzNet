import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/photos.dart';
import 'package:myapp/services/post_media.dart';

/// Stands in for the phone's own compressor and records what it is asked.
class _Compressor extends FlutterImageCompressPlatform {
  Uint8List answer = Uint8List.fromList([9]);
  final asked = <({int side, int quality, CompressFormat format, bool keepsDetails})>[];

  @override
  Future<Uint8List> compressWithList(
    Uint8List image, {
    int minWidth = 1920,
    int minHeight = 1080,
    int quality = 95,
    int rotate = 0,
    int inSampleSize = 1,
    bool autoCorrectionAngle = true,
    CompressFormat format = CompressFormat.jpeg,
    bool keepExif = false,
  }) async {
    expect(minWidth, minHeight);
    expect(autoCorrectionAngle, isTrue);
    asked.add((side: minWidth, quality: quality, format: format, keepsDetails: keepExif));
    return answer;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final photo = Uint8List.fromList([1, 2, 3]);
  late _Compressor compressor;

  setUp(() => FlutterImageCompressPlatform.instance = compressor = _Compressor());

  test('camera photos become smaller JPEGs without their location', () async {
    for (final extension in ['.jpg', '.JPEG', '.heic']) {
      final result = await preparePhoto(photo, extension: extension);
      expect(result.extension, '.jpg');
      expect(result.bytes, [9]);
    }
    for (final request in compressor.asked) {
      expect(request, (side: 1440, quality: 88, format: CompressFormat.jpeg, keepsDetails: false));
    }
  });

  test('profile pictures are kept smaller', () async {
    await preparePhoto(photo, extension: '.jpg', size: PhotoSize.profile);
    expect(compressor.asked.single.side, 640);
  });

  test('see-through pictures keep a format that allows it, and GIFs keep moving', () async {
    expect((await preparePhoto(photo, extension: '.png')).extension, '.webp');
    expect(compressor.asked.single.format, CompressFormat.webp);
    final gif = await preparePhoto(photo, extension: '.gif');
    expect(gif, (bytes: photo, extension: '.gif'));
    expect(compressor.asked, hasLength(1));
  });

  test('a file that is not a photo is refused', () async {
    compressor.answer = Uint8List(0);
    expect(preparePhoto(photo, extension: '.jpg'), throwsA(isA<PhotoException>()));
  });

  test('every upload has a type the storage rules accept', () {
    for (final name in ['a.jpg', 'a.webp', 'a.gif', 'a.mp3', 'a.wav']) {
      expect(MediaUploadService.contentTypeFor(name), isNotNull, reason: name);
    }
    expect(PostMedia.filesOf({'mediaUrl': 'a', 'productImageUrl': 'b'}), {'a', 'b'});
  });
}
