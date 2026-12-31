import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/services/people.dart';
import 'package:myapp/services/profile_service.dart';
import 'package:myapp/services/reviews.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/settings/your_activity_page.dart' show ActivityList, NextPage, docPages;
import 'package:myapp/widgets/caption.dart';
import 'package:myapp/widgets/creators.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/report_sheet.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Some stars out of five, in a row.
class Stars extends StatelessWidget {
  const Stars(this.stars, {super.key, this.size = 18});

  final double stars;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${stars == stars.roundToDouble() ? stars.round() : stars.toStringAsFixed(1)} '
            'out of 5 stars',
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 1; i <= 5; i++)
              Icon(
                stars >= i - 0.25
                    ? Icons.star_rounded
                    : stars >= i - 0.75
                        ? Icons.star_half_rounded
                        : Icons.star_outline_rounded,
                size: size,
                color: Theme.of(context).colorScheme.tertiary,
              ),
          ],
        ),
      );
}

/// The average on a profile. Opens every review.
class RatingLine extends StatelessWidget {
  const RatingLine({super.key, required this.rating, required this.onTap, this.asBuyer = false});

  final Rating rating;
  final VoidCallback onTap;
  final bool asBuyer;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '${rating.label} out of 5 stars from ${rating.count} '
            '${rating.count == 1 ? 'review' : 'reviews'}. See them.',
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                Stars(rating.average),
                Text(
                  rating.label,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                Text(
                  '${rating.count} ${rating.count == 1 ? 'review' : 'reviews'}'
                  '${asBuyer ? ' as a buyer' : ''}',
                  style: TextStyle(
                    fontSize: 15,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

typedef OpenReviews = NextPage<Review> Function(ReviewRole role, int? stars, ReviewTopic? topic);

void openReviews(BuildContext context, String uid, {required Map<ReviewRole, Rating> ratings}) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReviewsPage(
          ratings: ratings,
          open: (role, stars, topic) {
            final next = docPages(reviewsOf(uid, role, stars: stars, topic: topic));
            return () async {
              final page = await next();
              return (
                found: [
                  for (final doc in page.found)
                    if (Review.of(doc.id, doc.data()) case final review
                        when !blockedPeople.value.contains(review.by))
                      review,
                ],
                done: page.done,
              );
            };
          },
        ),
      ),
    );

/// Someone's own reviews, from an alert.
Future<void> openMyReviews(BuildContext context) async {
  final me = FirebaseAuth.instance.currentUser?.uid;
  if (me == null) return;
  try {
    final profile = await ProfileService.watch(me).first;
    if (profile != null && context.mounted) openReviews(context, me, ratings: profile.ratings);
  } catch (e) {
    debugPrint('Could not open reviews: $e');
  }
}

/// Every review of someone, by role, stars or what it is about.
class ReviewsPage extends StatefulWidget {
  const ReviewsPage({super.key, required this.ratings, required this.open, this.loadPerson});

  final Map<ReviewRole, Rating> ratings;
  final OpenReviews open;
  final Future<Person> Function(String uid)? loadPerson;

  @override
  State<ReviewsPage> createState() => _ReviewsPageState();
}

class _ReviewsPageState extends State<ReviewsPage> {
  late ReviewRole _role =
      _of(ReviewRole.seller).isEmpty && !_of(ReviewRole.buyer).isEmpty
          ? ReviewRole.buyer
          : ReviewRole.seller;
  int? _stars;
  ReviewTopic? _topic;

  Rating _of(ReviewRole role) => widget.ratings[role] ?? const Rating();

  @override
  Widget build(BuildContext context) {
    final rating = _of(_role);
    return Scaffold(
      appBar: AppBar(title: const Text('Reviews')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            flex: 0,
            child: ConstrainedBox(
              // Large text must leave room for the reviews themselves.
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (ReviewRole.values.every((role) => !_of(role).isEmpty)) ...[
                      SegmentedButton<ReviewRole>(
                        segments: [
                          for (final role in ReviewRole.values)
                            ButtonSegment(value: role, label: Text(role.label)),
                        ],
                        selected: {_role},
                        onSelectionChanged: (chosen) => setState(() {
                          _role = chosen.single;
                          _stars = null;
                          _topic = null;
                        }),
                      ),
                      const SizedBox(height: 12),
                    ],
                    _summary(rating),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final topic in ReviewTopic.about(_role))
                          FilterChip(
                            label: Text(topic.label),
                            selected: _topic == topic,
                            onSelected: (on) => setState(() {
                              _topic = on ? topic : null;
                              _stars = null;
                            }),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ActivityList<Review>(
              key: ValueKey((_role, _stars, _topic)),
              open: () => widget.open(_role, _stars, _topic),
              emptyTitle: 'No reviews here',
              emptyMessage: _stars == null && _topic == null
                  ? 'Reviews show up after an order is delivered.'
                  : 'Choose something else above.',
              row: (context, review, _) => ReviewRow(
                review: review,
                loadPerson: widget.loadPerson,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _summary(Rating rating) {
    final average = Column(
      children: [
        Text(
          rating.isEmpty ? '–' : rating.label,
          style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, height: 1.1),
        ),
        Stars(rating.average, size: 16),
        const SizedBox(height: 2),
        Text('${rating.count} ${rating.count == 1 ? 'review' : 'reviews'}'),
      ],
    );
    final bars = Column(
      children: [for (var stars = 5; stars >= 1; stars--) _bar(rating, stars)],
    );
    // Large text leaves no room for both side by side.
    if (MediaQuery.textScalerOf(context).scale(10) > 13) {
      return Column(children: [average, const SizedBox(height: 8), bars]);
    }
    return Row(children: [average, const SizedBox(width: 16), Expanded(child: bars)]);
  }

  /// How many gave [stars]. A tap shows only those.
  Widget _bar(Rating rating, int stars) {
    final scheme = Theme.of(context).colorScheme;
    final count = rating.each[stars] ?? 0;
    final chosen = _stars == stars;
    void choose() => setState(() {
          _stars = chosen ? null : stars;
          _topic = null;
        });
    return Semantics(
      button: true,
      selected: chosen,
      label: '$stars ${stars == 1 ? 'star' : 'stars'}, $count',
      excludeSemantics: true,
      onTap: choose,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: choose,
        child: Container(
          constraints: const BoxConstraints(minHeight: 28),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            color: chosen ? scheme.primaryContainer : null,
          ),
          child: Row(
            children: [
              Text('$stars', style: const TextStyle(fontWeight: FontWeight.w600)),
              Icon(Icons.star_rounded, size: 14, color: scheme.tertiary),
              const SizedBox(width: 8),
              Expanded(
                child: LinearProgressIndicator(
                  value: rating.count == 0 ? 0 : count / rating.count,
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                  color: scheme.tertiary,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
              const SizedBox(width: 8),
              Text('$count'),
            ],
          ),
        ),
      ),
    );
  }
}

class ReviewRow extends StatefulWidget {
  const ReviewRow({super.key, required this.review, this.loadPerson});

  final Review review;
  final Future<Person> Function(String uid)? loadPerson;

  @override
  State<ReviewRow> createState() => _ReviewRowState();
}

class _ReviewRowState extends State<ReviewRow> {
  late final Future<Person>? _person = widget.review.by.isEmpty
      ? null
      : (widget.loadPerson ?? People.instance.load)(widget.review.by);

  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    final quiet = Theme.of(context).colorScheme.onSurfaceVariant;
    return FutureBuilder(
      future: _person,
      builder: (context, snapshot) {
        final person = snapshot.data;
        final name = review.by.isEmpty ? 'Someone who left MarzNet' : person?.name ?? '';
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: review.by.isEmpty ? null : () => openProfile(context, review.by),
                child: UserAvatar(name: name, imageUrl: person?.imageUrl, radius: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: name,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                        children: [
                          TextSpan(
                            text: '  ·  ${shortAge(review.at)}',
                            style: TextStyle(fontWeight: FontWeight.w400, color: quiet),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Stars(review.stars.toDouble(), size: 16),
                    if (review.words.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          review.words,
                          style: const TextStyle(fontSize: 15, height: 1.4),
                        ),
                      ),
                    if (review.topics.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          [for (final topic in review.topics) topic.label].join(' · '),
                          style: TextStyle(fontSize: 13, color: quiet),
                        ),
                      ),
                  ],
                ),
              ),
              PopupMenuButton<int>(
                tooltip: 'More',
                icon: Icon(Icons.more_vert, size: 20, color: quiet),
                onSelected: (_) => reportThing(context, kind: 'review', id: review.id),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 0, child: Text('Report')),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

typedef SendReview = Future<void> Function(
  String orderId, {
  required int stars,
  required List<String> topics,
  required String words,
});

/// Leaves stars for the other person in an order. Pops true once it is sent.
class LeaveReviewPage extends StatefulWidget {
  const LeaveReviewPage({
    super.key,
    required this.orderId,
    required this.about,
    this.send = Server.leaveReview,
  });

  final String orderId;

  /// What the other person did.
  final ReviewRole about;
  final SendReview send;

  @override
  State<LeaveReviewPage> createState() => _LeaveReviewPageState();
}

class _LeaveReviewPageState extends State<LeaveReviewPage> {
  final _words = TextEditingController();
  final Set<ReviewTopic> _topics = {};
  int _stars = 0;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_stars == 0) return setState(() => _error = 'Choose from 1 to 5 stars.');
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.send(
        widget.orderId,
        stars: _stars,
        topics: [for (final topic in _topics) topic.name],
        words: _words.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Could not send a review: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ServerException ? e.message : 'That did not work. Please try again.';
      });
    }
  }

  static const _meanings = ['', 'Bad', 'Poor', 'OK', 'Good', 'Excellent'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.about == ReviewRole.seller ? 'Review the seller' : 'Review the buyer',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (var stars = 1; stars <= 5; stars++)
                IconButton(
                  tooltip: '$stars ${stars == 1 ? 'star' : 'stars'}',
                  isSelected: _stars == stars,
                  iconSize: 40,
                  color: scheme.tertiary,
                  icon: Icon(
                    stars <= _stars ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: scheme.tertiary,
                  ),
                  onPressed: _busy ? null : () => setState(() => _stars = stars),
                ),
            ],
          ),
          Text(
            _meanings[_stars],
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 20),
          const Text('What is it about?', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final topic in ReviewTopic.about(widget.about))
                FilterChip(
                  label: Text(topic.label),
                  selected: _topics.contains(topic),
                  onSelected: _busy
                      ? null
                      : (on) => setState(() => on ? _topics.add(topic) : _topics.remove(topic)),
                ),
            ],
          ),
          const SizedBox(height: 20),
          WordsField(label: 'Your review, if you like', controller: _words, limit: 500, lines: 4),
          const SizedBox(height: 8),
          Text(
            'Everyone can see this with your username. It cannot be changed afterwards. Leave out '
            'addresses, phone numbers and other private details.',
            style: TextStyle(fontSize: 14, height: 1.4, color: scheme.onSurfaceVariant),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(error, style: TextStyle(fontSize: 15, color: scheme.error)),
              ),
            ),
          const SizedBox(height: 16),
          PrimaryButton(label: 'Send review', busy: _busy, onPressed: _send),
        ],
      ),
    );
  }
}
