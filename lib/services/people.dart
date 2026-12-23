import 'package:cloud_firestore/cloud_firestore.dart';

/// The public part of someone's account that posts, stories and chats show.
typedef Person = ({String name, String? imageUrl});

/// Loads each person once, however many of their posts are on screen.
class People {
  People._();

  static final People instance = People._();

  final Map<String, Future<Person>> _people = {};

  Future<Person> load(String uid) => _people.putIfAbsent(uid, () => _fetch(uid));

  /// Call after someone changes their profile.
  void forget(String uid) => _people.remove(uid);

  Future<Person> _fetch(String uid) async {
    try {
      final user = (await FirebaseFirestore.instance.collection('users').doc(uid).get()).data();
      return fromUser(user);
    } catch (_) {
      forget(uid);
      rethrow;
    }
  }

  static Person fromUser(Map<String, dynamic>? user) {
    final name = user?['username'];
    final picture = user?['profilePicUrl'];
    return (
      name: name is String && name.isNotEmpty ? name : 'MarzNet user',
      imageUrl: picture is String && picture.isNotEmpty ? picture : null,
    );
  }
}
