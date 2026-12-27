import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';

/// A text field with its label above it, an error below it and, for passwords,
/// a button that shows what was typed.
class LabelledField extends StatefulWidget {
  const LabelledField({
    super.key,
    required this.label,
    required this.controller,
    this.errorText,
    this.helperText,
    this.password = false,
    this.keyboardType,
    this.textInputAction = TextInputAction.next,
    this.autofillHints,
    this.textCapitalization = TextCapitalization.none,
    this.enabled = true,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final String? errorText;
  final String? helperText;
  final bool password;
  final TextInputType? keyboardType;
  final TextInputAction textInputAction;
  final Iterable<String>? autofillHints;
  final TextCapitalization textCapitalization;
  final bool enabled;
  final ValueChanged<String>? onSubmitted;

  @override
  State<LabelledField> createState() => _LabelledFieldState();
}

class _LabelledFieldState extends State<LabelledField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Semantics(
          label: widget.label,
          child: TextField(
            controller: widget.controller,
            enabled: widget.enabled,
            obscureText: widget.password && _hidden,
            autocorrect: false,
            enableSuggestions: !widget.password,
            keyboardType: widget.keyboardType,
            textInputAction: widget.textInputAction,
            autofillHints: widget.autofillHints,
            textCapitalization: widget.textCapitalization,
            onSubmitted: widget.onSubmitted,
            style: const TextStyle(fontSize: 16),
            decoration: InputDecoration(
              errorText: widget.errorText,
              helperText: widget.helperText,
              suffixIcon: widget.password
                  ? IconButton(
                      tooltip: _hidden ? 'Show password' : 'Hide password',
                      icon: Icon(
                        _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                        color: scheme.onSurfaceVariant,
                      ),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    )
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}

/// The main action on a screen. Shows the loader while it is working.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(double.infinity, 52),
        // Keep the brand colour while working, so it does not look switched off.
        disabledBackgroundColor: busy ? scheme.primary : null,
      ),
      onPressed: busy ? null : onPressed,
      child: busy ? OrbitLoader(size: 24, color: scheme.onPrimary) : Text(label),
    );
  }
}

/// Google's sign-in button, in the light and dark colours Google specifies.
class GoogleButton extends StatelessWidget {
  const GoogleButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(double.infinity, 52),
        backgroundColor: dark ? const Color(0xFF131314) : Colors.white,
        foregroundColor: dark ? const Color(0xFFE3E3E3) : const Color(0xFF1F1F1F),
        side: BorderSide(color: dark ? const Color(0xFF8E918F) : const Color(0xFF747775)),
      ),
      icon: Image.asset('assets/google/google.png', width: 18, height: 18, excludeFromSemantics: true),
      label: const Text('Continue with Google'),
    );
  }
}

/// The small label above a field.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
}

/// Text with a limit, over one or more lines.
class WordsField extends StatelessWidget {
  const WordsField({
    super.key,
    required this.label,
    required this.controller,
    required this.limit,
    this.lines = 1,
    this.error,
    this.keyboardType,
  });

  final String label;
  final TextEditingController controller;
  final int limit;
  final int lines;
  final String? error;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(child: FieldLabel(label)),
          Semantics(
            label: label,
            child: TextField(
              controller: controller,
              minLines: lines,
              maxLines: lines == 1 ? 1 : lines + 4,
              keyboardType: keyboardType,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [LengthLimitingTextInputFormatter(limit)],
              decoration: InputDecoration(errorText: error),
            ),
          ),
        ],
      );
}

/// An empty space with the ways to fill it.
class FileChoice extends StatelessWidget {
  const FileChoice({super.key, required this.note, required this.actions});

  final String note;
  final List<(String, MarzIcons, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (label, icon, onPressed) in actions)
                OutlinedButton.icon(
                  onPressed: onPressed,
                  style: OutlinedButton.styleFrom(backgroundColor: scheme.surface),
                  icon: MarzIcon(icon, size: 22),
                  label: Text(label),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            note,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// A video or track that has been chosen.
class ChosenFileTile extends StatelessWidget {
  const ChosenFileTile({
    super.key,
    required this.icon,
    required this.title,
    required this.note,
    required this.onRemove,
  });

  final MarzIcons icon;
  final String title;
  final String note;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
        leading: MarzIcon(icon, color: scheme.onSurface, size: 30),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(note),
        trailing: IconButton(
          tooltip: 'Remove',
          icon: const MarzIcon(MarzIcons.close, size: 20),
          onPressed: onRemove,
        ),
      ),
    );
  }
}

/// A page of fields that scrolls, with an error and one button kept below it.
class FormBody extends StatelessWidget {
  const FormBody({
    super.key,
    required this.children,
    required this.button,
    required this.onDone,
    this.busy = false,
    this.error,
  });

  final List<Widget> children;
  final String button;
  final VoidCallback? onDone;
  final bool busy;
  final String? error;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Expanded(
            child: AbsorbPointer(
              absorbing: busy,
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final child in children)
                          Padding(padding: const EdgeInsets.only(bottom: 14), child: child),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error!,
                          style: TextStyle(
                            fontSize: 15,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  PrimaryButton(label: button, busy: busy, onPressed: onDone),
                ],
              ),
            ),
          ),
        ],
      );
}
