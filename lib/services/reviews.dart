import 'package:cloud_firestore/cloud_firestore.dart';

/// What a review is about. The server has the same words in
/// functions/src/reviews.ts.
enum ReviewTopic {
  described('As described', forSeller: true),
  delivery('Delivery', forSeller: true),
  talking('Communication', forSeller: true, forBuyer: true),
  packing('Packing', forSeller: true),
  value('Value', forSeller: true),
  payment('Payment', forBuyer: true),
  handover('Handover', forBuyer: true);

  const ReviewTopic(this.label, {this.forSeller = false, this.forBuyer = false});

  final String label;
  final bool forSeller;
  final bool forBuyer;

  static List<ReviewTopic> about(ReviewRole role) => [
        for (final topic in values)
          if (role == ReviewRole.seller ? topic.forSeller : topic.forBuyer) topic,
      ];
}

/// What someone did in the order that a review is about.
enum ReviewRole {
  seller('As a seller'),
  buyer('As a buyer');

  const ReviewRole(this.label);

  final String label;
}

/// Everyone's stars for one person together. The server keeps it.
class Rating {
  const Rating({this.count = 0, this.total = 0, this.each = const {}});

  factory Rating.of(Object? value) {
    int number(Object? key) => value is Map && value[key] is num ? (value[key] as num).toInt() : 0;
    return Rating(
      count: number('count'),
      total: number('total'),
      each: {for (var stars = 1; stars <= 5; stars++) stars: number('stars$stars')},
    );
  }

  final int count;
  final int total;

  /// How many gave 1, 2, 3, 4 and 5.
  final Map<int, int> each;

  bool get isEmpty => count == 0;
  double get average => count == 0 ? 0 : total / count;

  /// With one decimal, such as 4.8.
  String get label => average.toStringAsFixed(1);
}

class Review {
  const Review({
    required this.id,
    required this.by,
    required this.stars,
    required this.at,
    this.words = '',
    this.topics = const [],
  });

  factory Review.of(String id, Map<String, dynamic> data) => Review(
        id: id,
        by: data['by'] is String ? data['by'] as String : '',
        stars: data['stars'] is num ? (data['stars'] as num).toInt().clamp(1, 5) : 1,
        at: data['at'] is Timestamp ? (data['at'] as Timestamp).toDate() : DateTime.now(),
        words: data['words'] is String ? data['words'] as String : '',
        topics: [
          if (data['topics'] case final List<Object?> names)
            for (final topic in ReviewTopic.values)
              if (names.contains(topic.name)) topic,
        ],
      );

  final String id;

  /// Empty once they left MarzNet.
  final String by;
  final int stars;
  final DateTime at;
  final String words;
  final List<ReviewTopic> topics;
}

/// Reviews of [uid] in one [role], newest first: all of them, those with some
/// [stars], or those about a [topic].
Query<Map<String, dynamic>> reviewsOf(
  String uid,
  ReviewRole role, {
  int? stars,
  ReviewTopic? topic,
}) {
  var reviews = FirebaseFirestore.instance
      .collection('reviews')
      .where('about', isEqualTo: uid)
      .where('role', isEqualTo: role.name);
  if (stars != null) reviews = reviews.where('stars', isEqualTo: stars);
  if (topic != null) reviews = reviews.where('topics', arrayContains: topic.name);
  return reviews.orderBy('at', descending: true);
}
