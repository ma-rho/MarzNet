import 'package:flutter/material.dart';
import 'package:myapp/services/comment_service.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/services/people.dart';
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/mention_text.dart';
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
  late final _service = CommentService(widget.postId);
  // Kept here so typing or dragging does not load everything again.
  late final Stream<List<Comment>> _comments = _service.latest();
  final _replyTo = ValueNotifier<ReplyTarget?>(null);

  @override
  void dispose() {
    _replyTo.dispose();
    super.dispose();
  }

  Future<void> _send(String text) =>
      _service.add(text, uid: widget.currentUserId, parentId: _replyTo.value?.threadId);

  Future<void> _delete(Comment comment) async {
    final messenger = ScaffoldMessenger.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this comment?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await _service.delete(comment.id);
    } catch (e) {
      debugPrint('Could not delete a comment: $e');
      messenger.showSnackBar(
        const SnackBar(content: Text('That could not be deleted. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
        stream: _comments,
        builder: (context, snapshot) {
          final threads = threadComments([
            for (final comment in snapshot.data ?? const <Comment>[])
              if (!blockedPeople.value.contains(comment.authorId)) comment,
          ]);
          return CommentsPanel(
            loading: !snapshot.hasData && !snapshot.hasError,
            failed: snapshot.hasError,
            count: threads.length,
            replyTo: _replyTo,
            itemBuilder: (context, index) => CommentThreadView(
              key: ValueKey(threads[index].id),
              thread: threads[index],
              currentUserId: widget.currentUserId,
              loadPerson: People.instance.load,
              onReply: (target) => _replyTo.value = target,
              onDelete: _delete,
            ),
            onSend: _send,
          );
        },
      );
}

/// The conversation a reply goes to, and who is being answered.
class ReplyTarget {
  const ReplyTarget({required this.threadId, required this.name, this.toReply = false});

  final String threadId;
  final String name;

  /// Answering someone inside the conversation, so their name goes first.
  final bool toReply;
}

/// A comment with its replies. Long conversations start folded.
class CommentThreadView extends StatefulWidget {
  const CommentThreadView({
    super.key,
    required this.thread,
    required this.currentUserId,
    required this.loadPerson,
    required this.onReply,
    required this.onDelete,
  });

  final CommentThread thread;
  final String currentUserId;
  final Future<Person> Function(String uid) loadPerson;
  final ValueChanged<ReplyTarget> onReply;
  final ValueChanged<Comment> onDelete;

  @override
  State<CommentThreadView> createState() => _CommentThreadViewState();
}

class _CommentThreadViewState extends State<CommentThreadView> {
  static const _folded = 2;
  bool _open = false;

  Widget _tile(Comment comment, {bool reply = false}) => FutureBuilder(
        key: ValueKey(comment.id),
        future: comment.authorId.isEmpty ? null : widget.loadPerson(comment.authorId),
        builder: (context, snapshot) {
          final name = snapshot.data?.name ?? '';
          return CommentTile(
            username: name,
            imageUrl: snapshot.data?.imageUrl,
            text: comment.text,
            mentions: comment.mentions,
            age: shortAge(comment.postedAt),
            indented: reply,
            onReply: () => widget.onReply(
              ReplyTarget(threadId: widget.thread.id, name: name, toReply: reply),
            ),
            onDelete:
                comment.authorId == widget.currentUserId ? () => widget.onDelete(comment) : null,
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final (id: _, :comment, :replies) = widget.thread;
    // The latest replies stay in view, so your own never lands out of sight.
    final hidden = _open || replies.length <= _folded + 1 ? 0 : replies.length - _folded;
    final quiet = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (comment != null)
          _tile(comment)
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(64, 10, 16, 6),
            child: Text(
              'This comment is no longer here.',
              style: TextStyle(fontSize: 15, color: quiet),
            ),
          ),
        if (hidden > 0)
          Padding(
            padding: const EdgeInsets.only(left: 56),
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: quiet),
              onPressed: () => setState(() => _open = true),
              child: Text('View $hidden earlier replies'),
            ),
          ),
        for (final reply in replies.skip(hidden)) _tile(reply, reply: true),
      ],
    );
  }
}

class CommentTile extends StatelessWidget {
  const CommentTile({
    super.key,
    required this.username,
    required this.text,
    this.imageUrl,
    this.mentions = const {},
    this.age,
    this.indented = false,
    this.onReply,
    this.onDelete,
  });

  final String username;
  final String text;
  final String? imageUrl;

  /// Who [text] mentions, by username.
  final Map<String, String> mentions;
  final String? age;
  final bool indented;
  final VoidCallback? onReply;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final quiet = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget action(String label, VoidCallback onPressed) => TextButton(
          style: TextButton.styleFrom(
            foregroundColor: quiet,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(44, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: onPressed,
          child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(indented ? 64 : 16, indented ? 4 : 10, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UserAvatar(name: username, imageUrl: imageUrl, radius: indented ? 14 : 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        username,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (age != null)
                      Text('  ·  $age', style: TextStyle(fontSize: 13, color: quiet)),
                  ],
                ),
                const SizedBox(height: 2),
                MentionText(
                  text: text,
                  mentions: mentions,
                  style: const TextStyle(fontSize: 15, height: 1.35),
                ),
                if (onReply != null || onDelete != null)
                  Transform.translate(
                    // Lines the words up with the comment above them.
                    offset: const Offset(-8, 0),
                    child: Row(
                      children: [
                        if (onReply != null) action('Reply', onReply!),
                        if (onDelete != null) action('Delete', onDelete!),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The comments panel's layout and movement, apart from where comments come
/// from. It sits above the keyboard and can be dragged to the full height.
class CommentsPanel extends StatefulWidget {
  const CommentsPanel({
    super.key,
    required this.count,
    required this.itemBuilder,
    required this.onSend,
    this.replyTo,
    this.loading = false,
    this.failed = false,
  });

  final int count;
  final IndexedWidgetBuilder itemBuilder;
  final Future<void> Function(String text) onSend;

  /// Who the next comment answers, if anyone. Cleared once it is sent.
  final ValueNotifier<ReplyTarget?>? replyTo;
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
    widget.replyTo?.addListener(_startReply);
  }

  void _startReply() {
    final target = widget.replyTo!.value;
    if (target == null) {
      setState(() {});
      return;
    }
    // Keep what was being typed, apart from another name at its start.
    final words = _text.text.replaceFirst(RegExp(r'^@\S+ '), '');
    final text = target.toReply && target.name.isNotEmpty ? '@${target.name} $words' : words;
    setState(() {
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    });
    _focus.requestFocus();
  }

  @override
  void dispose() {
    widget.replyTo?.removeListener(_startReply);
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
      widget.replyTo?.value = null;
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
            if (widget.replyTo?.value case final target?) _replying(target, scheme),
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

  Widget _replying(ReplyTarget target, ColorScheme scheme) => Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                target.name.isEmpty ? 'Replying' : 'Replying to ${target.name}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
              ),
            ),
            IconButton(
              tooltip: 'Stop replying',
              icon: const Icon(Icons.close, size: 18),
              onPressed: _sending ? null : () => widget.replyTo!.value = null,
            ),
          ],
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
