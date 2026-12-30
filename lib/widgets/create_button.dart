import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/pages/post_page.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// Opens the page for making a post, a story or something to sell.
void openCreate(BuildContext context) {
  if (FirebaseAuth.instance.currentUser == null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Sign in to share something.')));
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const PostPage()),
  );
}

/// The + at the top of the pages where people look around.
class CreateButton extends StatelessWidget {
  const CreateButton({super.key, this.overVideo = false});

  /// White with a shadow, to be seen over any video.
  final bool overVideo;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Create',
        color: overVideo ? Colors.white : null,
        icon: MarzIcon(MarzIcons.add, size: 26, shadow: overVideo),
        onPressed: () => openCreate(context),
      );
}
