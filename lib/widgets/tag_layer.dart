import 'package:flutter/material.dart';
import 'package:myapp/pages/post_detail_page.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/services/playback.dart';
import 'package:myapp/services/post_tags.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/linked_item.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/tag_pages.dart';

/// Where a whole picture of [shape], its width over its height, is when it is
/// shown in [space] with [fit]. With cover its edges are outside.
Rect pictureIn(double? shape, Size space, BoxFit fit) {
  if (shape == null || shape <= 0 || space.isEmpty) return Offset.zero & space;
  final wider = shape > space.width / space.height;
  final size = wider == (fit == BoxFit.cover)
      ? Size(space.height * shape, space.height)
      : Size(space.width, space.width / shape);
  return Offset((space.width - size.width) / 2, (space.height - size.height) / 2) & size;
}

/// Half of what a finger needs, so a tag never hangs over the edge.
const _reach = 22.0;

/// The middle of [spot] on the screen. One that was cut off sits at the edge.
Offset spotIn(TagSpot spot, Rect picture, Size space) {
  final at = picture.topLeft + Offset(spot.x * picture.width, spot.y * picture.height);
  double within(double value, double most) =>
      most <= _reach * 2 ? most / 2 : value.clamp(_reach, most - _reach).toDouble();
  return Offset(within(at.dx, space.width), within(at.dy, space.height));
}

/// The small mark of a tag: round for a person, square for an item.
class TagMark extends StatelessWidget {
  const TagMark({super.key, required this.isPerson, this.selected = false});

  final bool isPerson;
  final bool selected;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: _reach * 2,
        child: Center(
          child: Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: const Color(0x8C0B1110),
              borderRadius: BorderRadius.circular(isPerson ? 13 : 7),
              border: Border.all(
                color: selected ? Colors.white : const Color(0xB3FFFFFF),
                width: selected ? 2 : 1,
              ),
            ),
            alignment: Alignment.center,
            child: MarzIcon(
              isPerson ? MarzIcons.person : MarzIcons.tag,
              size: 15,
              color: Colors.white,
            ),
          ),
        ),
      );
}

/// The tags that sit on a photo or a video. A person opens their profile, and
/// an item opens its listing.
class TagLayer extends StatelessWidget {
  const TagLayer({super.key, required this.spots, required this.place, this.clip});

  final List<TagSpot> spots;

  /// Where the whole picture is in the space this has.
  final Rect Function(Size space) place;

  /// The video it is on, for tags that come and go.
  final ClipController? clip;

  @override
  Widget build(BuildContext context) {
    final clip = this.clip;
    if (clip == null || spots.every((spot) => spot.from == null && spot.to == null)) {
      return _marks(null);
    }
    return ListenableBuilder(
      listenable: clip,
      builder: (context, _) => _marks(clip.position),
    );
  }

  Widget _marks(Duration? at) => LayoutBuilder(
        builder: (context, box) {
          final picture = place(box.biggest);
          return Stack(
            children: [
              for (final spot in spots)
                if (spot.isShown(at))
                  Positioned(
                    key: ValueKey(spot.id),
                    left: spotIn(spot, picture, box.biggest).dx - _reach,
                    top: spotIn(spot, picture, box.biggest).dy - _reach,
                    child: spot.isPerson ? _PersonMark(uid: spot.id) : _ItemMark(id: spot.id),
                  ),
            ],
          );
        },
      );
}

class _PersonMark extends StatefulWidget {
  const _PersonMark({required this.uid});

  final String uid;

  @override
  State<_PersonMark> createState() => _PersonMarkState();
}

class _PersonMarkState extends State<_PersonMark> {
  late final Future<Person> _person = People.instance.load(widget.uid);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _person,
        builder: (context, snapshot) => _Touch(
          label: 'Tagged: ${snapshot.data?.name ?? 'a person'}. Opens their profile.',
          onTap: () => openProfile(context, widget.uid),
          child: const TagMark(isPerson: true),
        ),
      );
}

/// Shows nothing once the item is sold, paused or gone.
class _ItemMark extends StatefulWidget {
  const _ItemMark({required this.id});

  final String id;

  @override
  State<_ItemMark> createState() => _ItemMarkState();
}

class _ItemMarkState extends State<_ItemMark> {
  late final Future<FeedPost?> _item = LinkedItems.instance.load(widget.id);

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _item,
        builder: (context, snapshot) {
          final item = snapshot.data;
          if (item == null) return const SizedBox.shrink();
          return _Touch(
            label: 'For sale: ${itemName(item)}. Opens the item.',
            onTap: () => openPost(context, item),
            child: const TagMark(isPerson: false),
          );
        },
      );
}

class _Touch extends StatelessWidget {
  const _Touch({required this.label, required this.onTap, required this.child});

  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
      );
}

/// Opens everyone who is tagged in a post.
class TaggedPeopleButton extends StatelessWidget {
  const TaggedPeopleButton({super.key, required this.uids});

  final List<String> uids;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: uids.length == 1 ? 'See who is tagged' : 'See all ${uids.length} people tagged',
        style: IconButton.styleFrom(
          backgroundColor: const Color(0x80000000),
          foregroundColor: Colors.white,
        ),
        icon: const MarzIcon(MarzIcons.people, size: 18),
        onPressed: () => showTaggedPeople(context, uids),
      );
}
