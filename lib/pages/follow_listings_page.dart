import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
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
            return const Center(child: Text('Error loading users.'));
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
              return CreatorRow(key: ValueKey(uid), uid: uid);
            },
          );
        },
      ),
    );
  }
}
