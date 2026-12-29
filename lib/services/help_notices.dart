import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// Something that is not working for people right now.
typedef HelpNotice = ({String title, String body});

/// Where to write, and what MarzNet already knows is wrong.
typedef HelpInfo = ({String support, List<HelpNotice> notices});

/// Kept by staff in the app, so news of a fault needs no new version.
class HelpNotices {
  const HelpNotices();

  static const empty = (support: '', notices: <HelpNotice>[]);

  DocumentReference<Map<String, dynamic>> get _doc =>
      FirebaseFirestore.instance.doc('settings/help');

  Future<HelpInfo> load() async {
    try {
      return read((await _doc.get()).data());
    } catch (e) {
      debugPrint('Could not load the notices: $e');
      return empty;
    }
  }

  Future<void> save(HelpInfo info) => _doc.set({
        'support': info.support,
        'notices': [
          for (final (:title, :body) in info.notices) {'title': title, 'body': body},
        ],
      });

  static HelpInfo read(Map<String, dynamic>? data) {
    String text(Object? value) => value is String ? value.trim() : '';
    return (
      support: text(data?['support']),
      notices: [
        if (data?['notices'] case final List<dynamic> notices)
          for (final one in notices.whereType<Map<Object?, Object?>>())
            if (text(one['title']).isNotEmpty) (title: text(one['title']), body: text(one['body'])),
      ],
    );
  }
}
