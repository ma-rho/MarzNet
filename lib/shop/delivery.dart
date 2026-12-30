import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/listing.dart';

/// The ways a seller can get something to a buyer. The server has the same
/// list in functions/src/delivery.ts.
enum DeliveryMethod {
  royalMail('royal_mail', 'Royal Mail', Icons.markunread_mailbox_outlined),
  inpost('inpost', 'InPost locker', Icons.grid_view_outlined),
  courier('courier', 'Your own courier', Icons.local_shipping_outlined),
  local('local', 'Local delivery', Icons.pedal_bike_outlined),
  collection('collection', 'Collection', Icons.storefront_outlined);

  const DeliveryMethod(this.id, this.label, this.icon);

  final String id;

  /// As the seller sees it.
  final String label;
  final IconData icon;

  /// MarzNet makes the label, at the carrier's own price.
  bool get isLive => this == royalMail || this == inpost;

  static DeliveryMethod? of(Object? id) => values.where((method) => method.id == id).firstOrNull;
}

/// "Tue 29 Dec", or "Tue 29 – Thu 31 Dec", with any hours.
String arrival(DateTime earliest, DateTime latest, {String? from, String? to}) {
  final day = DateFormat('EEE d MMM');
  final days = earliest == latest
      ? day.format(latest)
      : '${DateFormat(earliest.month == latest.month ? 'EEE d' : 'EEE d MMM').format(earliest)}'
          ' \u2013 ${day.format(latest)}';
  return from == null || to == null ? days : '$days, $from to $to';
}

/// One way to get an order, priced by the server for one address.
class DeliveryOption {
  const DeliveryOption({
    required this.method,
    required this.pence,
    required this.earliest,
    required this.latest,
    this.name = '',
    this.from,
    this.to,
    this.district,
  });

  static DeliveryOption? read(Object? data) {
    if (data is! Map) return null;
    final method = DeliveryMethod.of(data['method']);
    final earliest = DateTime.tryParse('${data['earliest']}');
    final latest = DateTime.tryParse('${data['latest']}');
    if (method == null || earliest == null || latest == null || data['pence'] is! num) return null;
    String? said(String field) => data[field] is String ? data[field] as String : null;
    return DeliveryOption(
      method: method,
      pence: (data['pence'] as num).toInt(),
      earliest: earliest,
      latest: latest,
      name: said('name') ?? '',
      from: said('from'),
      to: said('to'),
      district: said('district'),
    );
  }

  final DeliveryMethod method;
  final int pence;
  final DateTime earliest;
  final DateTime latest;

  /// The courier's name, for a seller's own courier.
  final String name;
  final String? from;
  final String? to;
  final String? district;

  String get label => switch (method) {
        DeliveryMethod.courier => name.isEmpty ? 'Courier' : name,
        DeliveryMethod.local => 'Delivered by the seller',
        DeliveryMethod.collection => 'Collect from $district',
        _ => method.label,
      };

  String get price => pence == 0 ? 'Free' : pounds(pence);

  String get when {
    final time = arrival(earliest, latest, from: from, to: to);
    return method == DeliveryMethod.collection ? 'From $time' : 'Estimated $time';
  }
}

typedef QuotedItem = ({String id, String name, int pence});

/// What one seller's part of a basket costs, and how it can arrive.
class SellerQuote {
  const SellerQuote({
    required this.sellerId,
    required this.items,
    required this.itemsPence,
    required this.feePence,
    this.smallPence = 0,
    required this.options,
    this.refusals = const [],
  });

  factory SellerQuote.read(Map<Object?, Object?> data) {
    Iterable<Map<Object?, Object?>> maps(Object? list) =>
        list is List ? list.whereType<Map<Object?, Object?>>() : const [];
    return SellerQuote(
      sellerId: '${data['sellerId']}',
      items: [
        for (final item in maps(data['items']))
          (id: '${item['id']}', name: '${item['name']}', pence: (item['pence']! as num).toInt()),
      ],
      itemsPence: (data['itemsPence']! as num).toInt(),
      feePence: (data['feePence']! as num).toInt(),
      smallPence: (data['smallPence'] as num?)?.toInt() ?? 0,
      options: [for (final one in maps(data['options'])) ?DeliveryOption.read(one)],
      refusals: [for (final one in maps(data['refusals'])) '${one['reason']}'],
    );
  }

  final String sellerId;
  final List<QuotedItem> items;
  final int itemsPence;
  final int feePence;

  /// The part of the fee that is for a small order.
  final int smallPence;

  /// Cheapest first.
  final List<DeliveryOption> options;

  /// Why some of this seller's methods do not fit.
  final List<String> refusals;
}

/// A basket, priced by the server.
class Quote {
  const Quote({required this.sellers, this.unavailable = const {}, this.publicKey = ''});

  factory Quote.read(Map<String, dynamic> data) => Quote(
        sellers: [
          for (final part in data['sellers'] as List)
            SellerQuote.read(part as Map<Object?, Object?>),
        ],
        unavailable: {
          for (final item in data['unavailable'] as List)
            '${(item as Map)['id']}': '${item['reason']}',
        },
        publicKey: data['publicKey'] is String ? data['publicKey'] as String : '',
      );

  final List<SellerQuote> sellers;

  /// Items that cannot be bought, and why.
  final Map<String, String> unavailable;

  /// What Stripe knows MarzNet by, to ask whether this phone has Apple Pay.
  final String publicKey;
}

/// The public part of how a seller delivers, for an item's page.
class DeliverySummary {
  const DeliverySummary(this._said, {this.canSell = true});

  static Future<DeliverySummary> load(String sellerId) async {
    final seller = await FirebaseFirestore.instance.collection('sellers').doc(sellerId).get();
    final said = seller.data()?['delivery'];
    return DeliverySummary(
      said is Map ? said : const {},
      canSell: seller.data()?['canSell'] == true,
    );
  }

  final Map<Object?, Object?> _said;

  /// Whether the seller finished signing up, so people can buy from them.
  final bool canSell;

  /// A line for each method that fits [parcel], cheapest first.
  List<({DeliveryMethod method, String label, String price})> lines(ParcelSize? parcel) {
    final found = <({DeliveryMethod method, String label, String price, int pence})>[];
    for (final MapEntry(:key, :value) in _said.entries) {
      final method = DeliveryMethod.of(key);
      if (method == null || value is! Map) continue;
      if (method.isLive) {
        // Too big for either. The server has the same limits.
        if (parcel == null || parcel == ParcelSize.large) continue;
        // After those with a price, as it depends on where the buyer is.
        found.add((
          method: method,
          label: method.label,
          price: 'Priced at checkout',
          pence: 1 << 30,
        ));
      } else if (method == DeliveryMethod.collection) {
        found.add((
          method: method,
          label: 'Collect from ${value['district']}',
          price: 'Free',
          pence: 0,
        ));
      } else if (method == DeliveryMethod.local) {
        final fee = value['feePence'];
        if (fee is! int) continue;
        final miles = value['miles'];
        final free = value['freeOverPence'];
        found.add((
          method: method,
          label: [
            'Delivered by the seller',
            if (miles is int) 'within $miles ${miles == 1 ? 'mile' : 'miles'}',
          ].join(' '),
          price: fee == 0
              ? 'Free'
              : free is int
                  ? '${pounds(fee)}, free over ${pounds(free)}'
                  : pounds(fee),
          pence: fee,
        ));
      } else {
        final prices = value['prices'];
        final pence = prices is Map ? prices[parcel?.name] : null;
        if (pence is! int) continue;
        final name = value['name'];
        found.add((
          method: method,
          label: method == DeliveryMethod.courier && name is String ? name : method.label,
          price: pence == 0 ? 'Free' : pounds(pence),
          pence: pence,
        ));
      }
    }
    found.sort((a, b) => a.pence.compareTo(b.pence));
    return [for (final line in found) (method: line.method, label: line.label, price: line.price)];
  }
}
