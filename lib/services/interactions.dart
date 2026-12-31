import 'package:cloud_firestore/cloud_firestore.dart';

/// Who may do something to someone. The server and firestore.rules have the
/// same words.
enum WhoCan {
  everyone('Everyone'),
  followers('Followers'),
  nobody('No one');

  const WhoCan(this.label);

  final String label;

  static WhoCan of(Object? value) =>
      values.where((one) => one.name == value).firstOrNull ?? everyone;
}

typedef InteractionChoices = ({WhoCan tag, WhoCan mention});

/// Who can tag and mention the signed-in person. The server holds everyone to
/// it, for new posts and comments. What is already there stays.
abstract final class Interactions {
  static DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('private').doc('interactions');

  static Future<InteractionChoices> load(String uid) async {
    final data = (await _doc(uid).get()).data();
    return (tag: WhoCan.of(data?['tag']), mention: WhoCan.of(data?['mention']));
  }

  static Future<void> save(String uid, InteractionChoices choices) =>
      _doc(uid).set({'tag': choices.tag.name, 'mention': choices.mention.name});
}

/// Somewhere that someone was mentioned: a post, or a comment on it.
typedef Mention = ({String postId, String? commentId, String by, DateTime at});

/// Something someone changed on their own profile.
class AccountChange {
  const AccountChange({required this.what, required this.at, this.from = '', this.to = ''});

  final String what;
  final String from;
  final String to;
  final DateTime at;

  String get title => switch (what) {
        'username' => 'You changed your username',
        'name' => 'You changed your name',
        'bio' => 'You changed your bio',
        'profilePicUrl' => 'You changed your profile picture',
        'private' => to == 'true' ? 'You made your account private' : 'You made your account public',
        _ => 'You changed your profile',
      };

  String get note => switch (what) {
        'username' || 'name' when from.isEmpty => to,
        'username' || 'name' when to.isEmpty => 'It was $from',
        'username' || 'name' => 'From $from to $to',
        _ => '',
      };
}
