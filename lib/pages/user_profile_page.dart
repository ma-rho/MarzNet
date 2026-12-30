import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:myapp/pages/chat_page.dart';
import 'package:myapp/pages/cart_page.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/widgets/create_button.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/report_sheet.dart';
import 'package:myapp/widgets/storefront.dart';

class UserProfilePage extends StatefulWidget {
  final String userUid;

  const UserProfilePage({super.key, required this.userUid});

  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage> {
  final String currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';

  void _openChat() {
    if (currentUserId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in to send messages.')),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ChatPage(otherUserId: widget.userUid)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOwn = currentUserId == widget.userUid;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          const CreateButton(),
          const CartButton(),
          if (!isOwn)
            ValueListenableBuilder(
              valueListenable: blockedPeople,
              builder: (context, people, _) {
                final blocked = people.contains(widget.userUid);
                return PopupMenuButton<bool>(
                  tooltip: 'More options',
                  onSelected: (report) => report
                      ? reportThing(context, kind: 'person', id: widget.userUid)
                      : toggleBlock(context, widget.userUid, blocked: blocked),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: true, child: Text('Report')),
                    PopupMenuItem(value: false, child: Text(blocked ? 'Unblock' : 'Block')),
                  ],
                );
              },
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: Storefront(
        uid: widget.userUid,
        isOwn: isOwn,
        actions: isOwn
            ? const []
            : [
                FollowButton(uid: widget.userUid),
                OutlinedButton(
                  onPressed: _openChat,
                  child: const Text('Message'),
                ),
              ],
      ),
    );
  }
}
