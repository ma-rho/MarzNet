import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/price.dart';
import 'package:path/path.dart' as path;
import 'package:share_plus/share_plus.dart';

/// Opens the phone's share sheet with a post's picture and words.
///
/// MarzNet has no public web pages yet, so there is no link to share.
Future<void> sharePost(BuildContext context, Map<String, dynamic> post) async {
  // iPads open the sheet next to whatever was tapped.
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
  final author = await People.instance.load(post['authorId'] as String);
  final text = shareText(post, author.name);
  final url = postImageUrl(post);

  Uint8List? picture;
  var name = 'marznet.jpg';
  if (url != null) {
    try {
      final file = FirebaseStorage.instance.refFromURL(url);
      name = file.name;
      picture = await file.getData(12 * 1024 * 1024);
    } catch (e) {
      debugPrint('Sharing without the picture: $e');
    }
  }
  await SharePlus.instance.share(
    ShareParams(
      text: text,
      files: picture == null ? null : [XFile.fromData(picture, mimeType: MediaUploadService.contentTypeFor(name) ?? 'image/jpeg')],
      fileNameOverrides: picture == null ? null : ['marznet${path.extension(name)}'],
      sharePositionOrigin: origin,
    ),
  );
}

String shareText(Map<String, dynamic> post, String author) {
  String field(String name) => post[name] is String ? (post[name] as String).trim() : '';
  final price = Price.of(post)?.label;
  final title = [field('productName'), field('title'), field('caption')]
      .firstWhere((text) => text.isNotEmpty, orElse: () => '');
  return [
    if (title.isNotEmpty) price == null ? title : '$title, $price',
    'From $author on MarzNet',
  ].join('\n');
}
