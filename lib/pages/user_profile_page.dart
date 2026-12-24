import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/pages/chat_page.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/storefront.dart';

class UserProfilePage extends StatefulWidget {
  final String userUid;

  const UserProfilePage({super.key, required this.userUid});

  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage> {
  final String currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
  bool _openingChat = false;

  Future<void> _navigateToChat() async {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    if (currentUid == null || currentUid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to send messages.')),
      );
      return;
    }

    final participants = [currentUid, widget.userUid]..sort();
    final chatId = participants.join('_');
    final chatDocRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
    setState(() => _openingChat = true);
    try {
      final chatDoc = await chatDocRef.get();
      if (!chatDoc.exists) {
        await chatDocRef.set({
          'participants': participants,
          'lastMessage': '',
          'lastMessageTimestamp': FieldValue.serverTimestamp(),
        });
      }
    } catch (e) {
      debugPrint('Could not open a chat: $e');
      if (!mounted) return;
      setState(() => _openingChat = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That chat could not be opened. Please try again.')),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _openingChat = false);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatPage(otherUserId: widget.userUid),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOwn = currentUserId == widget.userUid;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: const [CartButton(), SizedBox(width: 4)],
      ),
      body: Storefront(
        uid: widget.userUid,
        isOwn: isOwn,
        actions: isOwn
            ? const []
            : [
                FollowButton(uid: widget.userUid),
                OutlinedButton(
                  onPressed: _openingChat ? null : _navigateToChat,
                  child: const Text('Message'),
                ),
              ],
      ),
    );
  }
}
