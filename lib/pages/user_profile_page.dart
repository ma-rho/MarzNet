import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/widgets/post_grid.dart';
import 'package:myapp/pages/follow_listings_page.dart';
import 'package:myapp/pages/chat_page.dart';

class UserProfilePage extends StatefulWidget {
  final String userUid;

  const UserProfilePage({super.key, required this.userUid});

  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage> {
  final String currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';

  Future<void> _toggleFollow() async {
    if (currentUserId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be logged in to follow users.')),
      );
      return;
    }

    final followingRef = FirebaseFirestore.instance
        .collection('users')
        .doc(currentUserId)
        .collection('following')
        .doc(widget.userUid);

    final followersRef = FirebaseFirestore.instance
        .collection('users')
        .doc(widget.userUid)
        .collection('followers')
        .doc(currentUserId);

    // The transaction no longer needs to update the counts on the main user docs
    return FirebaseFirestore.instance.runTransaction((transaction) async {
      final followingDoc = await transaction.get(followingRef);
      if (followingDoc.exists) {
        // Unfollow logic
        transaction.delete(followingRef);
        transaction.delete(followersRef);
      } else {
        // Follow logic
        transaction.set(followingRef, <String, dynamic>{});
        transaction.set(followersRef, <String, dynamic>{});
      }
    });
  }

  Future<void> _navigateToChat() async {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    if (currentUid == null || currentUid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be logged in to chat.')),
      );
      return;
    }

    final participants = [currentUid, widget.userUid]..sort();
    final chatId = participants.join('_');

    final chatDocRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
    final chatDoc = await chatDocRef.get();

    if (!chatDoc.exists) {
      await chatDocRef.set({
        'participants': participants,
        'lastMessage': '',
        'lastMessageTimestamp': FieldValue.serverTimestamp(),
      });
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatPage(otherUserId: widget.userUid),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isCurrentUserProfile = currentUserId == widget.userUid;

    return Scaffold(
      appBar: AppBar(
        title: Text(isCurrentUserProfile ? 'My Profile' : 'User Profile'),
        elevation: 0,
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StreamBuilder<DocumentSnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(widget.userUid)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snapshot.hasData || !snapshot.data!.exists) {
                  return const Center(child: Text('User not found.'));
                }

                final userData = snapshot.data!.data() as Map<String, dynamic>;
                final profilePicUrl = userData['profilePicUrl'] ??
                    'https://picsum.photos/200';
                final name = userData['username'] ?? 'User';

                return Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      CircleAvatar(
                        radius: 50,
                        backgroundImage: NetworkImage(profilePicUrl),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          // Corrected: Use StreamBuilders for real-time counts
                          _buildStatStreamColumn(
                            'Posts',
                            FirebaseFirestore.instance
                                .collection('posts')
                                .where('authorId', isEqualTo: widget.userUid)
                                .snapshots(),
                            widget.userUid,
                          ),
                          _buildStatStreamColumn(
                            'Followers',
                            FirebaseFirestore.instance
                                .collection('users')
                                .doc(widget.userUid)
                                .collection('followers')
                                .snapshots(),
                            widget.userUid,
                          ),
                          _buildStatStreamColumn(
                            'Following',
                            FirebaseFirestore.instance
                                .collection('users')
                                .doc(widget.userUid)
                                .collection('following')
                                .snapshots(),
                            widget.userUid,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (!isCurrentUserProfile)
                        StreamBuilder<DocumentSnapshot>(
                          stream: FirebaseFirestore.instance
                              .collection('users')
                              .doc(currentUserId)
                              .collection('following')
                              .doc(widget.userUid)
                              .snapshots(),
                          builder: (context, snapshot) {
                            final isFollowing = snapshot.hasData && snapshot.data!.exists;
                            return Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: _toggleFollow,
                                    child: Text(isFollowing ? 'Following' : 'Follow'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ElevatedButton(
                                    onPressed: _navigateToChat,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.teal,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    child: const Text('Message'),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                    ],
                  ),
                );
              },
            ),
            const Divider(),
            PostGrid(userId: widget.userUid),
          ],
        ),
      ),
    );
  }

  // New widget to handle the stream-based statistic display
  Widget _buildStatStreamColumn(String label, Stream<QuerySnapshot> stream, String userUid) {
    return StreamBuilder<QuerySnapshot>(
      stream: stream,
      builder: (context, snapshot) {
        // Determine the count, defaulting to 0 if no data
        final count = snapshot.hasData ? snapshot.data!.docs.length : 0;

        return InkWell(
          onTap: () {
            if (label.toLowerCase() != 'posts') { // Posts don't have a listing page
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => FollowListingsPage(
                    userId: userUid,
                    listType: label.toLowerCase(),
                  ),
                ),
              );
            }
          },
          child: Column(
            children: [
              Text(
                count.toString(),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              Text(label),
            ],
          ),
        );
      },
    );
  }
}
