import 'package:flutter/material.dart';
import 'package:myapp/ads/admob.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/services/feed.dart';

/// An advert that is ready to show, and how tall it is.
class LoadedAdvert {
  const LoadedAdvert({required this.view, required this.height, required this.dispose});

  final Widget view;
  final double height;
  final VoidCallback dispose;
}

/// Where adverts from other companies come from.
abstract class AdvertSource {
  /// Asks for permission first, where the law wants it. Null when there is
  /// nothing to show, or no permission.
  Future<LoadedAdvert?> load({required bool dark});

  /// Whether someone can change what they agreed to.
  Future<bool> get hasChoices;
  Future<void> openChoices();
}

/// Whether adverts may show at all: they are switched on, and this person does
/// not have MarzNet Plus. Off is the answer while either is unknown.
///
/// They have a place in Home and Discover only. Signing in, messages, paying,
/// orders, deliveries and settings never have one.
abstract final class Adverts {
  static AdvertSource source = AdMobSource.instance;

  static bool get allowed => Promotions.instance.settings.value.adsOn && !Plus.instance.active;
  static Listenable get changes => Listenable.merge([Promotions.instance.settings, Plus.instance]);
}

/// The place of an advert in a feed. It has no post behind it.
const advertPlace = 'advert';

/// Leaves places for adverts, one in every [every] posts and never beside
/// something promoted. [before] is how many posts are above this page.
List<FeedPost> withAdverts(List<FeedPost> page, {required int every, int before = 0}) {
  final mixed = <FeedPost>[];
  var due = false;
  for (final (index, post) in page.indexed) {
    // Between two ordinary posts, however long that takes.
    if (due && post.data.boostId == null && mixed.last.data.boostId == null) {
      mixed.add(FeedPost(id: 'advert ${before + index}', data: const {'type': advertPlace}));
      due = false;
    }
    mixed.add(post);
    if ((before + index + 1) % every == every ~/ 2) due = true;
  }
  return mixed;
}

/// Loads an advert when it is nearly in view, and lets go of it afterwards.
/// Until one is there, and when none comes, it takes no room at all.
class AdvertSlot extends StatefulWidget {
  const AdvertSlot({super.key, this.source, this.allowed});

  final AdvertSource? source;
  final bool? allowed;

  @override
  State<AdvertSlot> createState() => _AdvertSlotState();
}

class _AdvertSlotState extends State<AdvertSlot> {
  LoadedAdvert? _advert;
  bool _asked = false;

  bool get _allowed => widget.allowed ?? Adverts.allowed;

  @override
  void initState() {
    super.initState();
    Adverts.changes.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  Future<void> _load() async {
    if (_asked || !_allowed) return;
    _asked = true;
    final dark = Theme.of(context).brightness == Brightness.dark;
    LoadedAdvert? advert;
    try {
      advert = await (widget.source ?? Adverts.source).load(dark: dark);
    } catch (e) {
      debugPrint('No advert: $e');
    }
    if (!mounted || !_allowed) return advert?.dispose();
    if (advert != null) setState(() => _advert = advert);
  }

  /// Someone who just joined Plus should not have to look at one any longer.
  void _changed() {
    if (_allowed) {
      _load();
    } else if (_advert != null) {
      _advert!.dispose();
      setState(() => _advert = null);
    }
  }

  @override
  void dispose() {
    Adverts.changes.removeListener(_changed);
    _advert?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final advert = _advert;
    if (advert == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      // Clear of the posts around it, so nobody taps it by mistake.
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Advert from another company',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(16),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(height: advert.height, width: double.infinity, child: advert.view),
            ),
          ),
        ],
      ),
    );
  }
}
