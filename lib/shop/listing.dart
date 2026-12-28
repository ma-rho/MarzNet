import 'package:myapp/services/feed.dart';
import 'package:myapp/services/price.dart';

// The server has the same lists in functions/src/listing.ts, and refuses
// anything else.

enum ItemCategory {
  clothing('Clothing', ['XXS', 'XS', 'S', 'M', 'L', 'XL', 'XXL', '3XL', 'One size']),
  shoes('Shoes', ['2', '3', '4', '5', '6', '7', '8', '9', '10', '11', '12', '13']),
  accessories('Accessories'),
  jewellery('Jewellery'),
  art('Art'),
  prints('Photo prints'),
  home('Home'),
  tech('Tech'),
  books('Books and records'),
  other('Other');

  const ItemCategory(this.label, [this.sizes = const []]);

  final String label;

  /// Empty where a size makes no sense. Shoes are in UK sizes.
  final List<String> sizes;

  static ItemCategory? of(Object? id) => values.asNameMap()[id];
}

enum ItemCondition {
  newTags('new_tags', 'New with tags'),
  brandNew('new', 'New'),
  veryGood('very_good', 'Very good'),
  good('good', 'Good'),
  worn('worn', 'Worn');

  const ItemCondition(this.id, this.label);

  final String id;
  final String label;

  static ItemCondition? of(Object? id) => values.where((value) => value.id == id).firstOrNull;
}

enum ParcelSize {
  letter('Large letter', 'Fits through a letterbox, up to 750 g'),
  small('Small parcel', 'About a shoebox, up to 2 kg'),
  medium('Medium parcel', 'Up to 61 by 46 by 46 cm', [5, 10, 15, 20]),
  large(
    'Large parcel',
    'Anything bigger. Royal Mail and InPost do not take these.',
    [5, 10, 15, 20, 30],
  );

  const ParcelSize(this.label, this.note, [this.weights = const []]);

  final String label;
  final String note;

  /// The most it can weigh, in kilograms, for sellers to choose from. Carriers
  /// charge by it. Empty for sizes with a limit of their own.
  final List<int> weights;

  static ParcelSize? of(Object? id) => values.asNameMap()[id];
}

enum ItemStatus {
  active('For sale'),
  paused('Paused'),
  sold('Sold');

  const ItemStatus(this.label);

  final String label;

  /// Items from before statuses were added are for sale.
  static ItemStatus of(Object? id) => values.asNameMap()[id] ?? active;
}

/// What a seller says about an item, apart from its photos.
class ItemDetails {
  const ItemDetails({
    required this.name,
    required this.description,
    required this.pence,
    required this.category,
    required this.condition,
    required this.parcel,
    this.weightKg,
    this.size = '',
    this.brand = '',
    this.colour = '',
    this.stock = 1,
  });

  final String name;
  final String description;
  final int pence;
  final ItemCategory category;
  final ItemCondition condition;
  final ParcelSize parcel;

  /// Only for parcels with [ParcelSize.weights].
  final int? weightKg;
  final String size;
  final String brand;
  final String colour;
  final int stock;

  Map<String, dynamic> toMap() => {
        'name': name,
        'description': description,
        'pricePence': pence,
        'category': category.name,
        'condition': condition.id,
        'parcel': parcel.name,
        if (weightKg != null) 'weightKg': weightKg,
        'size': size,
        'brand': brand,
        'colour': colour,
        'stock': stock,
      };
}

/// Reads what a post says about the item it sells.
extension ListingPost on FeedPost {
  String _said(String field) => data[field] is String ? (data[field] as String).trim() : '';

  ItemCategory? get category => ItemCategory.of(data['category']);
  ItemCondition? get condition => ItemCondition.of(data['condition']);
  ParcelSize? get parcel => ParcelSize.of(data['parcel']);
  int? get weightKg => data['weightKg'] is int ? data['weightKg'] as int : null;
  String get itemSize => _said('size');
  String get brand => _said('brand');
  String get colour => _said('colour');
  String get itemDescription => _said('description');
  int get stock => data['stock'] is int ? data['stock'] as int : 1;

  /// What the seller asks for, before the buyer fee.
  int? get pence => Price.penceOf(data);
}

/// Reads "12", "12.5", "12,50", "£12.50" or "1,200" as pence. Null when it is
/// no price.
int? readPence(String typed) {
  final clean = typed.trim().replaceFirst(RegExp(r'^£\s*'), '');
  final match = RegExp(r'^(\d{1,3}(?:,\d{3})+|\d+)(?:[.,](\d{1,2}))?$').firstMatch(clean);
  if (match == null) return null;
  final pounds = int.tryParse(match[1]!.replaceAll(',', ''));
  if (pounds == null) return null;
  return pounds * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
}
