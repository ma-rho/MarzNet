import 'package:flutter/material.dart';
import 'package:myapp/widgets/mention_text.dart';

/// Someone's words under their post, cut to two lines until tapped.
class Caption extends StatefulWidget {
  const Caption({
    super.key,
    required this.author,
    required this.text,
    this.mentions = const {},
  });

  final String author;
  final String text;

  /// Who [text] mentions, by username.
  final Map<String, String> mentions;

  @override
  State<Caption> createState() => _CaptionState();
}

class _CaptionState extends State<Caption> with MentionLinks {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final quiet = Theme.of(context).colorScheme.onSurfaceVariant;
    final style = DefaultTextStyle.of(context).style.copyWith(fontSize: 15, height: 1.4);
    final words = TextSpan(
      style: style,
      children: [
        if (widget.author.isNotEmpty) TextSpan(
          text: '${widget.author} ',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        ...linked(widget.text, widget.mentions),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: words,
          maxLines: 2,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: long ? () => setState(() => _open = !_open) : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                words,
                maxLines: _open ? null : 2,
                overflow: _open ? TextOverflow.clip : TextOverflow.ellipsis,
              ),
              if (long && !_open) Text('more', style: TextStyle(fontSize: 14, color: quiet)),
            ],
          ),
        );
      },
    );
  }
}

/// How long ago, in as few letters as possible: now, 5m, 3h, 2d or 14 Nov.
String shortAge(DateTime time, {DateTime? now}) {
  final age = (now ?? DateTime.now()).difference(time);
  if (age.inMinutes < 1) return 'now';
  if (age.inHours < 1) return '${age.inMinutes}m';
  if (age.inDays < 1) return '${age.inHours}h';
  if (age.inDays < 7) return '${age.inDays}d';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
  ];
  return '${time.day} ${months[time.month - 1]}';
}
