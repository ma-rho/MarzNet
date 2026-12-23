import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Opens a post's comments. Swipe up for the full height, down to close.
Future<void> showComments(BuildContext context, Widget comments) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      // The panel draws its own handle, so dragging it can also expand.
      showDragHandle: false,
      builder: (_) => comments,
    );

class CommentSection extends StatefulWidget {
  final String postId;
  final String postAuthorId;
  final String currentUserId;

  const CommentSection({
    super.key,
    required this.postId,
    required this.postAuthorId,
    required this.currentUserId,
  });

  @override
  State<CommentSection> createState() => _CommentSectionState();
}

class _CommentSectionState extends State<CommentSection> {
  // Kept here so typing or dragging does not load everything again.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _comments = FirebaseFirestore.instance
      .collection('posts')
      .doc(widget.postId)
      .collection('comments')
      .orderBy('timestamp', descending: true)
      .snapshots();
  final Map<String, Future<DocumentSnapshot<Map<String, dynamic>>>> _authors = {};

  Future<void> _addComment(String text) async {
    final postRef = FirebaseFirestore.instance.collection('posts').doc(widget.postId);
    final commentRef = postRef.collection('comments').doc();

    // The comment and the count must be written together: the security rules
    // reject a count change that has no matching comment.
    final batch = FirebaseFirestore.instance.batch();
    batch.set(commentRef, {
      'text': text,
      'authorId': widget.currentUserId,
      'timestamp': FieldValue.serverTimestamp(),
    });
    batch.update(postRef, {
      'commentCount': FieldValue.increment(1),
      'lastCommentId': commentRef.id,
    });
    await batch.commit();
  }

  Widget _tile(Map<String, dynamic> comment) {
    final authorId = comment['authorId'] as String? ?? '';
    if (authorId.isEmpty) {
      return CommentTile(username: 'User', text: comment['text'] as String? ?? '');
    }
    return FutureBuilder(
      future: _authors.putIfAbsent(
        authorId,
        () => FirebaseFirestore.instance.collection('users').doc(authorId).get(),
      ),
      builder: (context, snapshot) {
        final author = snapshot.data?.data();
        return CommentTile(
          username: author?['username'] as String? ?? 'User',
          imageUrl: author?['profilePicUrl'] as String?,
          text: comment['text'] as String? ?? '',
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: _comments,
        builder: (context, snapshot) {
          final comments = snapshot.data?.docs;
          return CommentsPanel(
            loading: comments == null && !snapshot.hasError,
            failed: snapshot.hasError,
            count: comments?.length ?? 0,
            itemBuilder: (context, index) => KeyedSubtree(
              key: ValueKey(comments![index].id),
              child: _tile(comments[index].data()),
            ),
            onSend: _addComment,
          );
        },
      );
}

class CommentTile extends StatelessWidget {
  const CommentTile({super.key, required this.username, required this.text, this.imageUrl});

  final String username;
  final String text;
  final String? imageUrl;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            UserAvatar(name: username, imageUrl: imageUrl, radius: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(username, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(text, style: const TextStyle(fontSize: 15, height: 1.35)),
                ],
              ),
            ),
          ],
        ),
      );
}

/// The comments panel's layout and movement, apart from where comments come
/// from. It sits above the keyboard and can be dragged to the full height.
class CommentsPanel extends StatefulWidget {
  const CommentsPanel({
    super.key,
    required this.count,
    required this.itemBuilder,
    required this.onSend,
    this.loading = false,
    this.failed = false,
  });

  final int count;
  final IndexedWidgetBuilder itemBuilder;
  final Future<void> Function(String text) onSend;
  final bool loading;
  final bool failed;

  @override
  State<CommentsPanel> createState() => _CommentsPanelState();
}

class _CommentsPanelState extends State<CommentsPanel> {
  static const _restingSize = 0.6;

  final _panel = DraggableScrollableController();
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _sending = false;
  String? _error;
  double _sizeBeforeTyping = _restingSize;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_makeRoomForTyping);
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    _panel.dispose();
    super.dispose();
  }

  /// The keyboard takes much of the screen, so use all that is left of it.
  void _makeRoomForTyping() {
    if (!_panel.isAttached) return;
    if (_focus.hasFocus) _sizeBeforeTyping = _panel.size;
    _panel.animateTo(
      _focus.hasFocus ? 1 : _sizeBeforeTyping.clamp(_restingSize, 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.onSend(text);
      if (!mounted) return;
      _text.clear();
      _focus.unfocus();
    } catch (e) {
      debugPrint('Comment failed: $e');
      // Leave the words in the box, so they are not lost.
      if (mounted) setState(() => _error = 'Could not send that. Please try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        controller: _panel,
        expand: false,
        initialChildSize: _restingSize,
        minChildSize: 0.25,
        maxChildSize: 1,
        snap: true,
        snapSizes: const [_restingSize],
        builder: (context, scroll) => Column(
          children: [
            Expanded(
              // The heading is part of the list, so dragging either one moves
              // the panel.
              child: CustomScrollView(
                controller: scroll,
                slivers: [
                  PinnedHeaderSliver(child: _heading(scheme)),
                  if (widget.count > 0)
                    SliverList.builder(
                      itemCount: widget.count,
                      itemBuilder: widget.itemBuilder,
                    )
                  else
                    SliverFillRemaining(hasScrollBody: false, child: _placeholder(scheme)),
                ],
              ),
            ),
            const Divider(),
            _composer(scheme),
          ],
        ),
      ),
    );
  }

  Widget _heading(ColorScheme scheme) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.only(top: 10, bottom: 10),
        child: Column(
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Semantics(
              header: true,
              child: const Text(
                'Comments',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );

  Widget _placeholder(ColorScheme scheme) => Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: widget.loading
              ? const OrbitLoader()
              : Text(
                  widget.failed ? 'Comments could not be loaded.' : 'Be the first to comment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                ),
        ),
      );

  Widget _composer(ColorScheme scheme) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  // Several lines wrap, but the keyboard's button still sends.
                  keyboardType: TextInputType.text,
                  textInputAction: TextInputAction.send,
                  onEditingComplete: _send,
                  decoration: InputDecoration(
                    hintText: 'Add a comment',
                    errorText: _error,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: _text,
                builder: (context, _) => IconButton(
                  tooltip: 'Send comment',
                  color: scheme.primary,
                  onPressed: _sending || _text.text.trim().isEmpty ? null : _send,
                  icon: _sending ? const OrbitLoader(size: 22) : const Icon(Icons.send),
                ),
              ),
            ],
          ),
        ),
      );
}
