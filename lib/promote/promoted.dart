import 'dart:async';

import 'package:flutter/material.dart';
import 'package:myapp/promote/promotions.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/user_avatar.dart';
import 'package:myapp/widgets/when_watched.dart';

/// Says that something shows because someone promoted it.
class PromotedLabel extends StatelessWidget {
  const PromotedLabel({super.key, this.overVideo = false});

  final bool overVideo;

  @override
  Widget build(BuildContext context) {
    final color = overVideo ? Colors.white : Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: Icon(Icons.campaign_outlined, size: 16, color: color)),
        const SizedBox(width: 5),
        Text(
          'Promoted',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: color,
            shadows: overVideo ? const [Shadow(blurRadius: 8, color: Color(0x99000000))] : null,
          ),
        ),
      ],
    );
  }
}

/// Counts a boost as seen once someone looked at it for a second.
class SeenBoost extends StatefulWidget {
  const SeenBoost({super.key, required this.boostId, required this.child, this.onSeen});

  /// Null for a post in its own right, which is not counted.
  final String? boostId;
  final Widget child;
  final ValueChanged<String>? onSeen;

  @override
  State<SeenBoost> createState() => _SeenBoostState();
}

class _SeenBoostState extends State<SeenBoost> {
  Timer? _looking;

  @override
  void dispose() {
    _looking?.cancel();
    super.dispose();
  }

  void _watched(bool watched) {
    _looking?.cancel();
    if (!watched) return;
    _looking = Timer(
      const Duration(seconds: 1),
      () => (widget.onSeen ?? Promotions.instance.seen)(widget.boostId!),
    );
  }

  @override
  Widget build(BuildContext context) => widget.boostId == null
      ? widget.child
      : WhenWatched(onChanged: _watched, child: widget.child);
}

/// Someone's profile or shop, promoted between the posts.
class PromotedProfileCard extends StatefulWidget {
  const PromotedProfileCard({super.key, required this.uid, required this.boostId, this.load});

  final String uid;
  final String boostId;
  final Future<Profile?> Function(String uid)? load;

  @override
  State<PromotedProfileCard> createState() => _PromotedProfileCardState();
}

class _PromotedProfileCardState extends State<PromotedProfileCard> {
  late final Future<Profile?> _profile =
      (widget.load ?? (uid) => ProfileService.watch(uid).first)(widget.uid);

  void _open() {
    Promotions.instance.seen(widget.boostId, opened: true);
    openProfile(context, widget.uid);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _profile,
        builder: (context, snapshot) {
          final profile = snapshot.data;
          if (profile == null || profile.isPrivate) return const SizedBox.shrink();
          final scheme = Theme.of(context).colorScheme;
          return SeenBoost(
            boostId: widget.boostId,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PromotedLabel(),
                  const SizedBox(height: 8),
                  Material(
                    color: scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _open,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            UserAvatar(
                              name: profile.username,
                              imageUrl: profile.imageUrl,
                              radius: 28,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    profile.username,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (profile.bio.isNotEmpty)
                                    Text(
                                      profile.bio,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        height: 1.35,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            MarzIcon(MarzIcons.person, size: 22, color: scheme.onSurface),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
}
