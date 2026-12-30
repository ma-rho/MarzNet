import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/pages/chat_page.dart';
import 'package:intl/intl.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/reads_service.dart';
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/people_finder.dart';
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
    return DateFormat('d MMM').format(date); // Date
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Inbox')),
        body: const Center(child: Text('Please log in to see your messages.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        actions: const [CreateButton(), SizedBox(width: 4)],
      ),
      body: PeopleFinder(
        hint: 'Search people to message',
        me: currentUser.uid,
        onChosen: (uid, _) => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => ChatPage(otherUserId: uid)),
        ),
        child: StreamBuilder<QuerySnapshot>(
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
              return const Center(child: Text('Your messages could not be loaded.'));
            }
            if (snapshot.data!.docs.isEmpty) {
              return const EmptyState(
                title: 'No messages yet',
                message: 'Search for someone above to start a conversation.',
              );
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

                if (otherUserId is! String) return const SizedBox.shrink();
                final chatId = conversations[index].id;
                return ListenableBuilder(
                  key: ValueKey(chatId),
                  listenable: ReadsService.instance,
                  builder: (context, _) {
                    final unread = ReadsService.instance.isUnread(chatId);
                    final scheme = Theme.of(context).colorScheme;
                    final weight = unread ? FontWeight.w700 : FontWeight.w400;
                    return FutureBuilder(
                      future: People.instance.load(otherUserId),
                      builder: (context, snapshot) {
                        final person = snapshot.data;
                        return ListTile(
                          leading: UserAvatar(
                            name: person?.name ?? '',
                            imageUrl: person?.imageUrl,
                            radius: 24,
                          ),
                          title: Text(
                            person?.name ?? '',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: unread ? FontWeight.w700 : FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            chatData['lastMessageText'] as String? ?? 'Say hello',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: weight,
                              color: unread ? scheme.onSurface : scheme.onSurfaceVariant,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _formatTimestamp(chatData['lastMessageTimestamp'] as Timestamp?),
                                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                              ),
                              if (unread) ...[
                                const SizedBox(width: 8),
                                Semantics(
                                  label: 'Unread',
                                  child: CircleAvatar(radius: 4, backgroundColor: scheme.secondary),
                                ),
                              ],
                            ],
                          ),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => ChatPage(otherUserId: otherUserId),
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
      ),
    );
  }
}
