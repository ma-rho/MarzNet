import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/pages/user_profile_page.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/widgets/user_avatar.dart';

void openProfile(BuildContext context, String uid) => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => UserProfilePage(userUid: uid)),
    );

/// Follow, or Following once they are followed. Empty on your own profile.
class FollowButton extends StatelessWidget {
  const FollowButton({super.key, required this.uid, this.compact = false});

  final String uid;

  /// A plain text button, for the top of a post. It goes once followed.
  final bool compact;

  Future<void> _toggle(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    if (FirebaseAuth.instance.currentUser == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Sign in to follow people.')));
      return;
    }
    HapticFeedback.selectionClick();
    try {
      await FollowService.instance.toggle(uid);
    } catch (e) {
      debugPrint('Could not change who you follow: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('That did not work. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (uid.isEmpty || uid == FirebaseAuth.instance.currentUser?.uid) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: FollowService.instance,
      builder: (context, _) {
        final follows = FollowService.instance.follows(uid);
        final asked = FollowService.instance.asked(uid);
        if (compact) {
          return follows
              ? const SizedBox.shrink()
              : TextButton(
                  onPressed: () => _toggle(context),
                  child: Text(asked ? 'Requested' : 'Follow'),
                );
        }
        return follows || asked
            ? OutlinedButton(
                onPressed: () => _toggle(context),
                child: Text(follows ? 'Following' : 'Requested'),
              )
            : FilledButton(onPressed: () => _toggle(context), child: const Text('Follow'));
      },
    );
  }
}

/// Someone in a list, with a button to follow them.
class CreatorRow extends StatelessWidget {
  const CreatorRow({super.key, required this.uid, this.person, this.subtitle, this.trailing});

  final String uid;

  /// Given when it is already known, so it is not loaded again.
  final Person? person;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: person == null ? People.instance.load(uid) : null,
        builder: (context, snapshot) {
          final who = person ?? snapshot.data;
          return ListTile(
            onTap: () => openProfile(context, uid),
            leading: UserAvatar(name: who?.name ?? '', imageUrl: who?.imageUrl, radius: 22),
            title: Text(
              who?.name ?? '',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            subtitle: subtitle == null ? null : Text(subtitle!, overflow: TextOverflow.ellipsis),
            trailing: trailing ?? FollowButton(uid: uid),
          );
        },
      );
}

/// A sideways row of people to follow, shown between posts.
class SuggestedCreators extends StatelessWidget {
  const SuggestedCreators({super.key, required this.people});

  final List<String> people;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Text(
            'Creators to follow',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 6, 16),
          child: Row(
            children: [
              for (final uid in people)
                Container(
                  key: ValueKey(uid),
                  width: 148,
                  margin: const EdgeInsets.only(right: 10),
                  padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
                  decoration: BoxDecoration(
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: FutureBuilder(
                    future: People.instance.load(uid),
                    builder: (context, snapshot) => Column(
                      children: [
                        GestureDetector(
                          onTap: () => openProfile(context, uid),
                          child: Column(
                            children: [
                              UserAvatar(
                                name: snapshot.data?.name ?? '',
                                imageUrl: snapshot.data?.imageUrl,
                                radius: 28,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                snapshot.data?.name ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        FollowButton(uid: uid),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(),
      ],
    );
  }
}
