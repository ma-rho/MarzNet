import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/pages/chat_page.dart';
import 'package:intl/intl.dart';
import 'package:myapp/widgets/user_avatar.dart';

class ConversationsPage extends StatelessWidget {
  const ConversationsPage({super.key});

  String _formatTimestamp(Timestamp? timestamp) {
    if (timestamp == null) {
      return '';
    }
    final now = DateTime.now();
    final date = timestamp.toDate();
    if (now.difference(date).inDays < 1) {
      return DateFormat('jm').format(date); // Just the time
    }
    return DateFormat('MM/dd/yy').format(date); // Date
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Messages')),
        body: const Center(child: Text('Please log in to see your messages.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Messages'),
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('chats')
            .where('participants', arrayContains: currentUser.uid)
            .orderBy('lastMessageTimestamp', descending: true)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }
          if (snapshot.data!.docs.isEmpty) {
            return const Center(child: Text('No conversations yet.'));
          }

          final conversations = snapshot.data!.docs;

          return ListView.builder(
            itemCount: conversations.length,
            itemBuilder: (context, index) {
              final chatData = conversations[index].data() as Map<String, dynamic>;
              final participants = chatData['participants'] as List<dynamic>;
              final otherUserId = participants.firstWhere(
                (id) => id != currentUser.uid,
                orElse: () => null,
              );

              return FutureBuilder<DocumentSnapshot>(
                future: FirebaseFirestore.instance.collection('users').doc(otherUserId).get(),
                builder: (context, userSnapshot) {
                  if (!userSnapshot.hasData || userSnapshot.hasError) {
                    return Container();
                  }
                  final otherUserData = userSnapshot.data!.data() as Map<String, dynamic>;
                  final otherUsername = otherUserData['username'] ?? 'User';

                  return ListTile(
                    leading: UserAvatar(
                      name: otherUsername,
                      imageUrl: otherUserData['profilePicUrl'] as String?,
                    ),
                    title: Text(otherUsername),
                    subtitle: Text(chatData['lastMessageText'] ?? ''),
                    trailing: Text(
                      _formatTimestamp(chatData['lastMessageTimestamp'] as Timestamp?),
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
                    ),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => ChatPage(
                            otherUserId: otherUserId,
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
