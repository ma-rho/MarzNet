import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/services/message_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/reads_service.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:myapp/widgets/report_sheet.dart';
import 'package:myapp/widgets/shared_card.dart';
import 'package:myapp/widgets/orbit.dart';

class ChatPage extends StatefulWidget {
  final String otherUserId;

  /// The item to talk about, by its post ID.
  final String? aboutItem;

  const ChatPage({super.key, required this.otherUserId, this.aboutItem});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _messageController = TextEditingController();
  final String? _currentUserId = FirebaseAuth.instance.currentUser?.uid;
  String _chatId = '';
  String? _lastRead;
  late String? _about = widget.aboutItem;

  @override
  void initState() {
    super.initState();
    _chatId = _generateChatId();
    if (_about == null) _findItem();
  }

  String _generateChatId() => MessageService.chatIdOf(_currentUserId!, widget.otherUserId);

  /// Once for each new message seen while the chat is open.
  void _markRead(String newestMessage) {
    if (_lastRead == newestMessage) return;
    _lastRead = newestMessage;
    ReadsService.instance.markChatRead(_chatId);
  }

  /// The other person. They may have deleted their account.
  late final _other =
      FirebaseFirestore.instance.collection('users').doc(widget.otherUserId).get();

  Future<void> _sendMessage() async {
    if (_messageController.text.trim().isEmpty) {
      return;
    }

    final String text = _messageController.text.trim();
    _messageController.clear();
    try {
      await _send(text);
    } catch (e) {
      debugPrint('Could not send a message: $e');
      if (!mounted) return;
      // Give it back, so nothing has to be typed again.
      if (_messageController.text.isEmpty) _messageController.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your message could not be sent.')),
      );
    }
  }

  static const _messages = MessageService();

  Future<void> _send(String text) =>
      _messages.send(to: widget.otherUserId, id: _messages.newId(), text: text, about: _about);

  /// The item the chat was last about, when it was not opened from one.
  Future<void> _findItem() async {
    try {
      final chat = await FirebaseFirestore.instance.collection('chats').doc(_chatId).get();
      final about = chat.data()?['about'];
      if (mounted && _about == null && about is String && about.isNotEmpty) {
        setState(() => _about = about);
      }
    } catch (e) {
      debugPrint('Could not load what the chat is about: $e');
    }
  }

  String _formatTimestamp(Timestamp? timestamp) {
    if (timestamp == null) {
      return '';
    }
    final date = timestamp.toDate();
    return DateFormat('h:mm a').format(date);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: FutureBuilder(
          future: _other,
          builder: (context, snapshot) => Text(switch (snapshot.data) {
            null => 'Chat',
            final other => People.fromUser(other.data()).name,
          }),
        ),
        actions: [
          PopupMenuButton<bool>(
            tooltip: 'More options',
            onSelected: (report) => report
                ? reportThing(context, kind: 'person', id: widget.otherUserId)
                : toggleBlock(
                    context,
                    widget.otherUserId,
                    blocked: blockedPeople.value.contains(widget.otherUserId),
                  ),
            itemBuilder: (_) => [
              const PopupMenuItem(value: true, child: Text('Report')),
              PopupMenuItem(
                value: false,
                child: Text(
                  blockedPeople.value.contains(widget.otherUserId) ? 'Unblock' : 'Block',
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_about case final item?)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: LinkedItem(key: ValueKey(item), itemId: item),
            ),
          Expanded(
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('chats')
                  .doc(_chatId)
                  .collection('messages')
                  .orderBy('timestamp', descending: true)
                  .limit(200)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: OrbitLoader(size: 48));
                }
                if (snapshot.hasError) {
                  debugPrint('Could not load messages: ${snapshot.error}');
                  return const EmptyState(
                    title: 'Messages could not be loaded',
                    message: 'Check your connection, then open this again.',
                  );
                }
                if (snapshot.data!.docs.isEmpty) {
                  return const Center(child: Text('Start your conversation!'));
                }

                final messages = snapshot.data!.docs;
                _markRead(messages.first.id);
                // Newest at the bottom, and always in view above the keyboard.
                return ListView.builder(
                  reverse: true,
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[index].data() as Map<String, dynamic>;
                    final isMe = message['senderId'] == _currentUserId;
                    final timestamp = _formatTimestamp(message['timestamp'] as Timestamp?);

                    return Align(
                      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
                        ),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isMe
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Theme.of(context).colorScheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (SharedThing.of(message) case final thing?)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: SharedCard(key: ValueKey(messages[index].id), thing: thing),
                              ),
                            if (message['text'] case final String text when text.isNotEmpty)
                              Text(text),
                            const SizedBox(height: 4),
                            Text(
                              timestamp,
                              style: TextStyle(
                                fontSize: 11,
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          FutureBuilder(
            future: _other,
            builder: (context, snapshot) => switch (snapshot.data) {
              final other? when !other.exists => const SafeArea(
                  top: false,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('This account was deleted.', textAlign: TextAlign.center),
                  ),
                ),
              _ => _composer(context),
            },
          ),
        ],
      ),
    );
  }

  Widget _composer(BuildContext context) => Padding(
        padding: const EdgeInsets.all(8.0),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _messageController,
                decoration: InputDecoration(
                  hintText: 'Type a message...',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(20),
                    borderSide: BorderSide.none,
                  ),
                  filled: true,
                  fillColor: Theme.of(context).colorScheme.surfaceContainer,
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.send),
              onPressed: _sendMessage,
              color: Theme.of(context).colorScheme.primary,
            ),
          ],
        ),
      );
}
