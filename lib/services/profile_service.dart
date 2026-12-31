import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/services/reviews.dart';

/// What everyone can see about someone.
class Profile {
  const Profile({required this.username, this.name = '', this.bio = '', this.imageUrl, this.isPrivate = false, this.ratings = const {}, this.links = const []});

  factory Profile.of(Map<String, dynamic> user) {
    String text(String field) => user[field] is String ? (user[field] as String).trim() : '';
    return Profile(
      username: text('username').isEmpty ? 'MarzNet user' : text('username'),
      name: text('name'),
      bio: text('bio'),
      imageUrl: text('profilePicUrl').isEmpty ? null : text('profilePicUrl'),
      isPrivate: user['private'] == true,
      links: bioLinks(user),
      ratings: {
        for (final role in ReviewRole.values)
          role: Rating.of(user['rating'] is Map ? (user['rating'] as Map)[role.name] : null),
      },
    );
  }

  final String username;
  final String name;
  final String bio;
  final String? imageUrl;

  /// Only followers see what they share.
  final bool isPrivate;

  /// The stars others gave them, as a seller and as a buyer.
  final Map<ReviewRole, Rating> ratings;

  /// Links under the bio, for members of MarzNet Plus.
  final List<BioLink> links;
}

typedef ProfileStats = ({int posts, int followers, int following});

abstract final class ProfileService {
  static DocumentReference<Map<String, dynamic>> _user(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid);

  /// Null when there is no such account.
  static Stream<Profile?> watch(String uid) => _user(uid).snapshots().map((doc) {
        final data = doc.data();
        return data == null ? null : Profile.of(data);
      });

  /// Counted by the database, so a popular profile costs a few reads and not
  /// one for every follower and post.
  ///
  /// [all] is for themselves and their followers.
  static Future<ProfileStats> stats(String uid, {required bool all}) async {
    Future<int> count(Query<Map<String, dynamic>> query) async =>
        (await query.count().get()).count ?? 0;
    final theirs = FirebaseFirestore.instance
        .collection('posts')
        .where('authorId', isEqualTo: uid)
        // Leaves out stories from before they had their own place.
        .where('type', whereIn: const ['main_post', 'video', 'music', 'product']);
    final (posts, followers, following) = await (
      count(all ? theirs : theirs.where('audience', isEqualTo: 'everyone')),
      count(_user(uid).collection('followers')),
      count(_user(uid).collection('following')),
    ).wait;
    return (posts: posts, followers: followers, following: following);
  }

  /// Whether [uid]'s own new posts are for followers only.
  static Future<bool> isPrivate(String uid) async =>
      (await _user(uid).get()).data()?['private'] == true;
}
