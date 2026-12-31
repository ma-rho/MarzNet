import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/services/follow_service.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/orbit.dart';

class FollowListingsPage extends StatelessWidget {
  final String userId;
  final String listType; // Can be 'followers' or 'following'

  const FollowListingsPage({
    super.key,
    required this.userId,
    required this.listType,
  });

  Future<void> _remove(BuildContext context, String uid) async {
    final messenger = ScaffoldMessenger.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this follower?'),
        content: const Text('They are not told.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await FollowService.instance.removeFollower(uid);
    } catch (e) {
      debugPrint('Could not remove a follower: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('That did not work. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(listType == 'followers' ? 'Followers' : 'Following'),
      ),
      body: StreamBuilder<QuerySnapshot>(
        // Fetch the list of user IDs from the appropriate subcollection.
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(userId)
            .collection(listType)
            .limit(200)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: OrbitLoader(size: 48));
          }
          if (snapshot.hasError) {
            return const Center(
              child: Text('This list could not be loaded. It may be private.'),
            );
          }
          final userIds = snapshot.data?.docs ?? [];
          if (userIds.isEmpty) {
            return Center(
              child: Text(listType == 'followers'
                  ? 'No followers yet.'
                  : 'Not following anyone yet.'),
            );
          }
          return ListView.builder(
            itemCount: userIds.length,
            itemBuilder: (context, index) {
              final uid = userIds[index].id;
              return CreatorRow(
                key: ValueKey(uid),
                uid: uid,
                trailing: listType == 'followers' &&
                        userId == FirebaseAuth.instance.currentUser?.uid
                    ? TextButton(
                        onPressed: () => _remove(context, uid),
                        child: const Text('Remove'),
                      )
                    : null,
              );
            },
          );
        },
      ),
    );
  }
}
