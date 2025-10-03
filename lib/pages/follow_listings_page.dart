import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/pages/user_profile_page.dart';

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
        backgroundColor: Colors.white,
        elevation: 1,
      ),
      body: StreamBuilder<QuerySnapshot>(
        // Fetch the list of user IDs from the appropriate subcollection.
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(userId)
            .collection(listType)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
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
              final followId = userIds[index].id;
              // Use a FutureBuilder to get each user's data since we only have their ID.
              return FutureBuilder<DocumentSnapshot>(
                future: FirebaseFirestore.instance.collection('users').doc(followId).get(),
                builder: (context, userSnapshot) {
                  if (userSnapshot.connectionState == ConnectionState.waiting) {
                    return const ListTile(
                      leading: CircleAvatar(backgroundColor: Colors.grey),
                      title: Text('Loading...'),
                    );
                  }
                  if (userSnapshot.hasError || !userSnapshot.hasData || !userSnapshot.data!.exists) {
                    return const ListTile(
                      title: Text('User not found'),
                    );
                  }
                  final userData = userSnapshot.data!.data() as Map<String, dynamic>;
                  final username = userData['username'] ?? 'User';
                  final profilePicUrl = userData['profilePicUrl'] ?? 'https://picsum.photos/50';

                  return ListTile(
                    leading: CircleAvatar(
                      backgroundImage: NetworkImage(profilePicUrl),
                    ),
                    title: Text(username),
                    onTap: () {
                      // Navigate to the tapped user's profile page.
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => UserProfilePage(
                              userUid: followId, // Pass the correct user ID
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
