import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/studio/photo_edit.dart';
import 'package:myapp/widgets/marz_icon.dart';

/// The colours for text and drawing.
const studioColours = [
  Color(0xFFFFFFFF),
  Color(0xFF0F0E0E),
  AppColors.coral,
  Color(0xFFFFB03B),
  Color(0xFFFFE45C),
  Color(0xFF58C96B),
  Color(0xFF4CC9B8),
  Color(0xFF4A90E2),
  Color(0xFF8B6CF0),
  Color(0xFFF27AB8),
  AppColors.crater,
];

/// A slider with its name and value. [finished] is true once it is let go.
class StudioSlider extends StatelessWidget {
  const StudioSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.read,
    required this.onChanged,
    this.rest = 0,
  });

  final String label;
  final double value;
  final double min;
  final double max;

  /// Where it snaps to, and what a double tap goes back to.
  final double rest;
  final String Function(double value) read;
  final void Function(double value, {required bool finished}) onChanged;

  double _snapped(double to) => (to - rest).abs() < (max - min) * 0.015 ? rest : to;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                onDoubleTap: () => onChanged(rest, finished: true),
                child: SliderTheme(
                  data: const SliderThemeData(
                    trackHeight: 3,
                    activeTrackColor: AppColors.coral,
                    inactiveTrackColor: Color(0xFF3A4744),
                    thumbColor: Colors.white,
                    overlayColor: Color(0x33FC5343),
                  ),
                  child: Semantics(
                    label: label,
                    child: Slider(
                      value: value.clamp(min, max),
                      min: min,
                      max: max,
                      semanticFormatterCallback: read,
                      onChanged: (to) => onChanged(_snapped(to), finished: false),
                      onChangeEnd: (to) => onChanged(_snapped(to), finished: true),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 44,
              child: Text(
                read(value),
                textAlign: TextAlign.end,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      );
}

String _hundred(double value) => '${(value * 100).round()}';

/// A choice in a row, such as a crop shape or a brush.
class StudioChip extends StatelessWidget {
  const StudioChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.changed = false,
    this.style,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  /// Puts a coral dot by it, for something that has been altered.
  final bool changed;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.onSurface : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            HapticFeedback.selectionClick();
            onPressed();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 38),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: selected ? scheme.surface : scheme.onSurface,
                  ).merge(style),
                ),
                if (changed)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(left: 6),
                    decoration:
                        const BoxDecoration(color: AppColors.coral, shape: BoxShape.circle),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.children, this.height = 48});

  final List<Widget> children;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5).scale(height),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          itemCount: children.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, index) => children[index],
        ),
      );
}

class _Swatches extends StatelessWidget {
  const _Swatches({required this.selected, required this.onChosen});

  final Color? selected;
  final ValueChanged<Color> onChosen;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          children: [
            for (final (index, colour) in studioColours.indexed)
              Semantics(
                button: true,
                selected: colour == selected,
                label: 'Colour ${index + 1}',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onChosen(colour);
                  },
                  child: SizedBox(
                    width: 42,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: colour == selected ? 34 : 26,
                        height: colour == selected ? 34 : 26,
                        decoration: BoxDecoration(
                          color: colour,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colour == selected ? Colors.white : const Color(0x66FFFFFF),
                            width: colour == selected ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}

class CropPanel extends StatelessWidget {
  const CropPanel({
    super.key,
    required this.crop,
    required this.onChanged,
    this.canStraighten = true,
  });

  final PhotoCrop crop;
  final void Function(PhotoCrop crop, {bool finished}) onChanged;

  /// Videos only turn a quarter at a time.
  final bool canStraighten;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          if (canStraighten)
            StudioSlider(
              label: 'Straighten',
              value: crop.straighten * 180 / math.pi,
              min: -30,
              max: 30,
              read: (value) => '${value.round()}°',
              onChanged: (degrees, {required finished}) =>
                  onChanged(crop.copyWith(straighten: degrees * math.pi / 180), finished: finished),
            ),
          Row(
            children: [
              Expanded(
                child: _Row(
                  children: [
                    for (final shape in CropShape.values)
                      StudioChip(
                        label: shape.label,
                        selected: crop.shape == shape,
                        onPressed: () => onChanged(crop.copyWith(shape: shape)),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Turn',
                onPressed: () => onChanged(
                  // Mirrored photos turn the same way as they look.
                  crop.copyWith(quarterTurns: crop.quarterTurns + (crop.flipped ? 3 : 1)),
                ),
                icon: const MarzIcon(MarzIcons.rotate, color: Colors.white),
              ),
              IconButton(
                tooltip: 'Mirror',
                onPressed: () => onChanged(crop.copyWith(flipped: !crop.flipped)),
                icon: const MarzIcon(MarzIcons.flip, color: Colors.white),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ],
      );
}

class AdjustPanel extends StatefulWidget {
  const AdjustPanel({
    super.key,
    required this.look,
    required this.onChanged,
    this.kinds = Adjustment.values,
  });

  final PhotoLook look;
  final void Function(PhotoLook look, {required bool finished}) onChanged;
  final List<Adjustment> kinds;

  @override
  State<AdjustPanel> createState() => _AdjustPanelState();
}

class _AdjustPanelState extends State<AdjustPanel> {
  Adjustment _kind = Adjustment.brightness;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          StudioSlider(
            label: _kind.label,
            value: widget.look.of(_kind),
            min: _kind.least,
            max: 1,
            read: _hundred,
            onChanged: (value, {required finished}) =>
                widget.onChanged(widget.look.adjusted(_kind, value), finished: finished),
          ),
          _Row(
            children: [
              for (final kind in widget.kinds)
                StudioChip(
                  label: kind.label,
                  selected: kind == _kind,
                  changed: widget.look.of(kind) != 0,
                  onPressed: () => setState(() => _kind = kind),
                ),
            ],
          ),
        ],
      );
}

class FilterPanel extends StatelessWidget {
  const FilterPanel({
    super.key,
    required this.look,
    required this.onChanged,
    required this.sample,
  });

  final PhotoLook look;
  final void Function(PhotoLook look, {required bool finished}) onChanged;

  /// This photo with a filter on it.
  final Widget Function(PhotoFilter filter) sample;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        if (look.filter != PhotoFilter.none)
          StudioSlider(
            label: '${look.filter.label} strength',
            value: look.intensity,
            min: 0,
            max: 1,
            rest: 1,
            read: _hundred,
            onChanged: (value, {required finished}) =>
                onChanged(look.filtered(look.filter, intensity: value), finished: finished),
          ),
        _Row(
          height: 98,
          children: [
            for (final filter in PhotoFilter.values)
              Semantics(
                button: true,
                selected: filter == look.filter,
                label: '${filter.label} filter',
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onChanged(look.filtered(filter), finished: true);
                  },
                  child: Column(
                    children: [
                      Expanded(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                width: 2,
                                color:
                                    filter == look.filter ? AppColors.coral : Colors.transparent,
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox.expand(child: sample(filter)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        filter.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color:
                              filter == look.filter ? scheme.onSurface : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class TextPanel extends StatelessWidget {
  const TextPanel({
    super.key,
    required this.text,
    required this.onAdd,
    required this.onEdit,
    required this.onRemove,
    required this.onChanged,
  });

  /// The words that are picked, if any.
  final TextOverlay? text;
  final VoidCallback onAdd;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final ValueChanged<TextOverlay> onChanged;

  static const _aligns = [
    (TextAlign.left, Icons.format_align_left, 'Left'),
    (TextAlign.center, Icons.format_align_center, 'Centre'),
    (TextAlign.right, Icons.format_align_right, 'Right'),
  ];

  @override
  Widget build(BuildContext context) {
    final text = this.text;
    if (text == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: OutlinedButton(onPressed: onAdd, child: const Text('Add text')),
      );
    }
    final align = _aligns.indexWhere((choice) => choice.$1 == text.align);
    return Column(
      children: [
        _Swatches(
          selected: text.colour,
          onChosen: (colour) => onChanged(text.copyWith(colour: colour)),
        ),
        _Row(
          children: [
            for (final face in TextFace.values)
              StudioChip(
                label: face.label,
                selected: face == text.face,
                style: TextStyle(fontFamily: face.family, fontFamilyFallback: face.fallbacks),
                onPressed: () => onChanged(text.copyWith(face: face)),
              ),
          ],
        ),
        Row(
          children: [
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Line up: ${_aligns[align < 0 ? 1 : align].$3}',
              onPressed: () =>
                  onChanged(text.copyWith(align: _aligns[(align + 1) % _aligns.length].$1)),
              icon: Icon(_aligns[align < 0 ? 1 : align].$2, color: Colors.white),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () => onChanged(
                text.copyWith(
                  backing: TextBacking.values[(text.backing.index + 1) % TextBacking.values.length],
                ),
              ),
              child: Text(text.backing.label),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Add more text',
              onPressed: onAdd,
              icon: const MarzIcon(MarzIcons.add, color: Colors.white),
            ),
            IconButton(
              tooltip: 'Change the words',
              onPressed: onEdit,
              icon: const MarzIcon(MarzIcons.draw, color: Colors.white),
            ),
            IconButton(
              tooltip: 'Remove text',
              onPressed: onRemove,
              icon: const MarzIcon(MarzIcons.bin, color: Colors.white),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ],
    );
  }
}

class DrawPanel extends StatelessWidget {
  const DrawPanel({
    super.key,
    required this.brush,
    required this.colour,
    required this.width,
    required this.onBrush,
    required this.onColour,
    required this.onWidth,
  });

  final Brush brush;
  final Color colour;
  final double width;
  final ValueChanged<Brush> onBrush;
  final ValueChanged<Color> onColour;
  final ValueChanged<double> onWidth;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          _Swatches(selected: brush == Brush.eraser ? null : colour, onChosen: onColour),
          StudioSlider(
            label: 'Brush size',
            value: width,
            min: 0.004,
            max: 0.05,
            rest: 0.014,
            read: (value) => '${(value * 1000).round()}',
            onChanged: (value, {required finished}) => onWidth(value),
          ),
          _Row(
            children: [
              for (final kind in Brush.values)
                StudioChip(
                  label: kind.label,
                  selected: kind == brush,
                  onPressed: () => onBrush(kind),
                ),
            ],
          ),
        ],
      );
}

class StickerPanel extends StatelessWidget {
  const StickerPanel({
    super.key,
    required this.onEmoji,
    required this.onIcon,
    required this.onRemove,
  });

  final ValueChanged<String> onEmoji;

  /// Null for the MarzNet planet.
  final ValueChanged<MarzIcons?> onIcon;

  /// Null when no sticker is picked.
  final VoidCallback? onRemove;

  static const _icons = [
    MarzIcons.heart,
    MarzIcons.bag,
    MarzIcons.tag,
    MarzIcons.music,
    MarzIcons.camera,
    MarzIcons.videos,
    MarzIcons.chat,
  ];

  static const _emoji = [
    '😀', '😂', '🥹', '😍', '😎', '🤩', '😜', '🤔', '😴', '😭', '😡', '🤯', '🥳', '😇', '🤠', '👀',
    '👍', '👏', '🙌', '🙏', '💪', '✌️', '🤞', '👋', '🫶', '❤️', '🧡', '💛', '💚', '💙', '💜', '🖤',
    '🔥', '✨', '⭐', '🌟', '💯', '💥', '🎉', '🎈', '🎁', '🏆', '👑', '💎', '🚀', '🪐', '🌍', '🌙',
    '☀️', '🌈', '⚡', '❄️', '🌸', '🌿', '🍕', '🍔', '🍩', '☕', '🎵', '🎧', '🎨', '📸', '👟', '👜',
  ];

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 214,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _Row(
                    height: 58,
                    children: [
                      _Sticker(label: 'Planet', onTap: () => onIcon(null), paint: paintPlanet),
                      for (final icon in _icons)
                        _Sticker(
                          label: icon.name,
                          onTap: () => onIcon(icon),
                          paint: (canvas, side) => paintIconSticker(canvas, icon, side),
                        ),
                    ],
                  ),
                ),
                if (onRemove != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: IconButton(
                      tooltip: 'Remove sticker',
                      onPressed: onRemove,
                      icon: const MarzIcon(MarzIcons.bin, color: Colors.white),
                    ),
                  ),
              ],
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                gridDelegate:
                    const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 50),
                itemCount: _emoji.length,
                itemBuilder: (context, index) => InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onEmoji(_emoji[index]),
                  child: Center(
                    child: Text(
                      _emoji[index],
                      textScaler: TextScaler.noScaling,
                      style: const TextStyle(fontSize: 28),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

class _Sticker extends StatelessWidget {
  const _Sticker({required this.label, required this.onTap, required this.paint});

  final String label;
  final VoidCallback onTap;
  final void Function(Canvas canvas, double side) paint;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '$label sticker',
        child: GestureDetector(
          onTap: onTap,
          child: AspectRatio(
            aspectRatio: 1,
            child: CustomPaint(painter: _StickerPainter(paint)),
          ),
        ),
      );
}

class _StickerPainter extends CustomPainter {
  const _StickerPainter(this.draw);

  final void Function(Canvas canvas, double side) draw;

  @override
  void paint(Canvas canvas, Size size) => draw(canvas, size.shortestSide);

  @override
  bool shouldRepaint(_StickerPainter old) => false;
}

/// Asks for words over the photo. Null when they were left as they were.
Future<String?> writeText(BuildContext context, {String start = ''}) =>
    Navigator.of(context).push<String>(
      PageRouteBuilder(
        opaque: false,
        barrierColor: const Color(0xCC000000),
        transitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, __, ___) => _WritePage(start: start),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );

class _WritePage extends StatefulWidget {
  const _WritePage({required this.start});

  final String start;

  @override
  State<_WritePage> createState() => _WritePageState();
}

class _WritePageState extends State<_WritePage> {
  late final _text = TextEditingController(text: widget.start);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
        data: buildAppTheme(Brightness.dark),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(context, _text.text.trim()),
                      child: const Text('Use'),
                    ),
                  ],
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: TextField(
                        controller: _text,
                        autofocus: true,
                        minLines: 1,
                        maxLines: 8,
                        textAlign: TextAlign.center,
                        cursorColor: AppColors.coral,
                        textCapitalization: TextCapitalization.sentences,
                        inputFormatters: [LengthLimitingTextInputFormatter(280)],
                        style: AppText.display(size: 30, color: Colors.white),
                        decoration: const InputDecoration(
                          hintText: 'Say something',
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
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
