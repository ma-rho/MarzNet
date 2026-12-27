import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/studio/studio_history.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';

/// The frame around every MarzNet Studio editor: a large preview with the
/// tools below it. Always dark, so colours are easy to judge.
class StudioShell extends StatelessWidget {
  const StudioShell({
    super.key,
    required this.preview,
    required this.tray,
    required this.onClose,
    required this.onDone,
    this.actions = const [],
    this.menu = const [],
    this.strip,
    this.panel,
    this.busy,
    this.onStop,
  });

  final Widget preview;
  final Widget tray;
  final VoidCallback onClose;

  /// Null until there is something to finish.
  final VoidCallback? onDone;

  /// Undo, redo and anything else for the top bar.
  final List<Widget> actions;
  final List<(String, VoidCallback?)> menu;

  /// The photos, clips or timeline, between the preview and the tools.
  final Widget? strip;

  /// The open tool's options.
  final Widget? panel;

  /// What it is doing, while nothing can be touched.
  final String? busy;

  /// Gives up on what it is doing, when that can take a while.
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) => Theme(
        data: buildAppTheme(Brightness.dark),
        child: Builder(builder: _build),
      );

  Widget _build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) onClose();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: scheme.surface,
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              SafeArea(
                child: Column(
                  children: [
                    _bar(scheme),
                    Expanded(child: ClipRect(child: preview)),
                    if (strip != null) strip!,
                    AnimatedSize(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      alignment: Alignment.topCenter,
                      child: SizedBox(width: double.infinity, child: panel),
                    ),
                    tray,
                  ],
                ),
              ),
              if (busy != null)
                Positioned.fill(
                  child: ColoredBox(
                    color: const Color(0xB3000000),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const OrbitLoader(size: 52, color: Colors.white),
                          const SizedBox(height: 16),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              busy!,
                              style: const TextStyle(color: Colors.white, fontSize: 16),
                            ),
                          ),
                          if (onStop != null)
                            TextButton(
                              style: TextButton.styleFrom(foregroundColor: Colors.white),
                              onPressed: onStop,
                              child: const Text('Cancel'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bar(ColorScheme scheme) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 10, 6),
        child: Row(
          children: [
            StudioAction(icon: MarzIcons.close, label: 'Close', size: 20, onPressed: onClose),
            const Spacer(),
            ...actions,
            if (menu.isNotEmpty)
              PopupMenuButton<VoidCallback>(
                tooltip: 'More',
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  minimumSize: const Size(42, 44),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.more_horiz, color: Colors.white),
                onSelected: (action) => action(),
                itemBuilder: (_) => [
                  for (final (label, action) in menu)
                    PopupMenuItem(value: action, enabled: action != null, child: Text(label)),
                ],
              ),
            const Spacer(),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.coral,
                foregroundColor: AppColors.crater,
                disabledBackgroundColor: scheme.surfaceContainerHighest,
                minimumSize: const Size(64, 40),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: onDone,
              child: const Text('Done'),
            ),
          ],
        ),
      );
}

class StudioAction extends StatelessWidget {
  const StudioAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.size = 23,
  });

  final MarzIcons icon;
  final String label;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: label,
        // Side by side, these leave room for Done on the smallest phones.
        style: IconButton.styleFrom(
          minimumSize: const Size(42, 44),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: onPressed,
        icon: MarzIcon(
          icon,
          size: size,
          on: onPressed != null,
          color: onPressed == null ? const Color(0x59FFFFFF) : Colors.white,
        ),
      );
}

/// Undo, redo, and a button to hold to see it as it was.
List<Widget> historyActions(
  StudioHistory<Object> history, {
  required bool comparing,
  required ValueChanged<bool> onCompare,
}) =>
    [
      StudioAction(
        icon: MarzIcons.undo,
        label: 'Undo',
        onPressed: history.canUndo ? history.undo : null,
      ),
      StudioAction(
        icon: MarzIcons.redo,
        label: 'Redo',
        onPressed: history.canRedo ? history.redo : null,
      ),
      Semantics(
        button: true,
        label: 'Hold to see it before',
        child: Listener(
          onPointerDown: (_) => onCompare(true),
          onPointerUp: (_) => onCompare(false),
          onPointerCancel: (_) => onCompare(false),
          child: SizedBox.square(
            dimension: 42,
            child: Center(
              child: MarzIcon(MarzIcons.compare, on: comparing, size: 23, color: Colors.white),
            ),
          ),
        ),
      ),
    ];

/// The row of tools at the bottom.
class StudioTray extends StatelessWidget {
  const StudioTray({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 72,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              // Spread out when they fit, and scroll when they do not.
              constraints: BoxConstraints(minWidth: box.maxWidth),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: children,
              ),
            ),
          ),
        ),
      );
}

class StudioTrayButton extends StatelessWidget {
  const StudioTrayButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final MarzIcons icon;
  final String label;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              MarzIcon(
                icon,
                on: selected,
                size: 25,
                color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 5),
              Text(
                label,
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// True when it is fine to lose the changes.
Future<bool> askToLeave(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave these edits?'),
        content: const Text('Your original stays as it was, but the changes here will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    ) ??
    false;
