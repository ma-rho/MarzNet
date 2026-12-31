import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:myapp/widgets/creators.dart';

/// Turns the @names in some words into links to the people they mean.
///
/// Only names in the given map are links: the server leaves out people who do
/// not let the writer mention them.
mixin MentionLinks<T extends StatefulWidget> on State<T> {
  static final _names = RegExp(r'(?<![\w.@])@([a-zA-Z0-9][a-zA-Z0-9._]{0,19})');
  final Map<String, TapGestureRecognizer> _taps = {};

  @override
  void dispose() {
    for (final tap in _taps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _tap(String uid) => _taps.putIfAbsent(
        uid,
        () => TapGestureRecognizer()..onTap = () => openProfile(context, uid),
      );

  List<InlineSpan> linked(String text, Map<String, String> mentions) {
    if (mentions.isEmpty) return [TextSpan(text: text)];
    final spans = <InlineSpan>[];
    var done = 0;
    for (final found in _names.allMatches(text)) {
      // A full stop after a name ends the sentence, unless the name has it too.
      var name = found[1]!.toLowerCase();
      while (!mentions.containsKey(name) && name.endsWith('.')) {
        name = name.substring(0, name.length - 1);
      }
      final uid = mentions[name];
      if (uid == null) continue;
      final end = found.start + 1 + name.length;
      spans
        ..add(TextSpan(text: text.substring(done, found.start)))
        ..add(
          TextSpan(
            text: text.substring(found.start, end),
            style: const TextStyle(fontWeight: FontWeight.w600),
            recognizer: _tap(uid),
          ),
        );
      done = end;
    }
    return [...spans, TextSpan(text: text.substring(done))];
  }
}

/// Words with links to the people they mention.
class MentionText extends StatefulWidget {
  const MentionText({super.key, required this.text, this.mentions = const {}, this.style});

  final String text;
  final Map<String, String> mentions;
  final TextStyle? style;

  @override
  State<MentionText> createState() => _MentionTextState();
}

class _MentionTextState extends State<MentionText> with MentionLinks {
  @override
  Widget build(BuildContext context) =>
      Text.rich(TextSpan(children: linked(widget.text, widget.mentions)), style: widget.style);
}
