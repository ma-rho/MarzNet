import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/listing.dart';

enum ShopSort {
  newest('Newest'),
  cheapest('Price, low to high'),
  dearest('Price, high to low');

  const ShopSort(this.label);

  final String label;
}

/// What someone is looking for in the shop.
@immutable
class ShopFilters {
  const ShopFilters({
    this.category,
    this.sort = ShopSort.newest,
    this.sizes = const {},
    this.conditions = const {},
    this.brand = '',
    this.minPence,
    this.maxPence,
    this.followedOnly = false,
  });

  final ItemCategory? category;
  final ShopSort sort;
  final Set<String> sizes;
  final Set<ItemCondition> conditions;
  final String brand;

  /// As shown to buyers, with the buyer fee.
  final int? minPence;
  final int? maxPence;

  /// Only from people they follow.
  final bool followedOnly;

  /// Another category starts with every size, as sizes differ.
  ShopFilters inCategory(ItemCategory? category) => ShopFilters(
        category: category,
        sort: sort,
        conditions: conditions,
        brand: brand,
        minPence: minPence,
        maxPence: maxPence,
        followedOnly: followedOnly,
      );

  /// How many choices are narrowing the shop, apart from its category.
  int get count => [
        sort != ShopSort.newest,
        sizes.isNotEmpty,
        conditions.isNotEmpty,
        brand.trim().isNotEmpty,
        minPence != null || maxPence != null,
        followedOnly,
      ].where((on) => on).length;

  bool matches(FeedPost post, {String query = '', Set<String> following = const {}}) {
    final pence = switch (post.pence) { final asked? => Fees.current.shown(asked), null => null };
    return post.isForSale &&
        pence != null &&
        (category == null || post.category == category) &&
        (sizes.isEmpty || sizes.contains(post.itemSize)) &&
        (conditions.isEmpty || conditions.contains(post.condition)) &&
        plainText(post.brand).contains(plainText(brand)) &&
        pence >= (minPence ?? 0) &&
        (maxPence == null || pence <= maxPence!) &&
        (!followedOnly || following.contains(post.authorId)) &&
        _mentions(post, query);
  }

  /// Every word must start a word somewhere in the item.
  static bool _mentions(FeedPost post, String query) {
    final typed = words(query);
    if (typed.isEmpty) return true;
    final said = words([
      post.data['productName'],
      post.brand,
      post.colour,
      post.category?.label,
      post.itemDescription,
    ].whereType<String>().join(' '));
    return typed.every((word) => said.any((other) => other.startsWith(word)));
  }

  static List<String> words(String query) =>
      [for (final word in plainText(query).split(' ')) if (word.isNotEmpty) word];

  /// The part the database can do. [matches] does the rest.
  PostSource source({String query = ''}) {
    // The longest word is the rarest, so it leaves the least to read.
    final typed = words(query)..sort((a, b) => b.length.compareTo(a.length));
    final word = typed.where((word) => word.length > 1).firstOrNull;
    final byPrice = word == null && sort != ShopSort.newest;
    return (after, limit) async {
      Query<Map<String, dynamic>> items =
          FirebaseFirestore.instance.collection('posts').where('type', isEqualTo: 'product');
      if (word != null) {
        items = items.where(
          'searchWords',
          arrayContains: String.fromCharCodes(word.runes.take(15)),
        );
      } else if (category != null) {
        items = items.where('category', isEqualTo: category!.name);
      }
      if (byPrice) {
        // The database holds sellers' prices. A few pence more either way is
        // left for [matches] to settle.
        double asked(int shown, int spare, {bool small = false}) =>
            (Fees.current.behind(shown, small: small) + spare) / 100;
        if (minPence != null) {
          items = items.where('price', isGreaterThanOrEqualTo: asked(minPence!, -2, small: true));
        }
        if (maxPence != null) {
          items = items.where('price', isLessThanOrEqualTo: asked(maxPence!, 2));
        }
        items = items.orderBy('price', descending: sort == ShopSort.dearest);
      } else {
        items = items.orderBy('timestamp', descending: true);
      }
      items = items.limit(limit);
      if (after?.cursor != null) items = items.startAfterDocument(after!.cursor!);
      return [for (final doc in (await items.get()).docs) FeedPost.of(doc)];
    };
  }

  /// Puts items in order. Search results come back newest first.
  List<FeedPost> arrange(List<FeedPost> posts) => switch (sort) {
        ShopSort.newest => posts,
        ShopSort.cheapest => [...posts]..sort((a, b) => (a.pence ?? 0).compareTo(b.pence ?? 0)),
        ShopSort.dearest => [...posts]..sort((a, b) => (b.pence ?? 0).compareTo(a.pence ?? 0)),
      };
}

/// Lower case, without accents or punctuation, as the server stores words.
String plainText(String text) {
  const accented = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿ';
  const plain = 'aaaaaaceeeeiiiinooooouuuuyy';
  final letters = StringBuffer();
  for (final letter in text.toLowerCase().split('')) {
    final index = accented.indexOf(letter);
    letters.write(index < 0 ? letter : plain[index]);
  }
  return '$letters'.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();
}

Future<ShopFilters?> chooseFilters(BuildContext context, ShopFilters filters) =>
    showModalBottomSheet<ShopFilters>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => FilterSheet(filters: filters),
    );

class FilterSheet extends StatefulWidget {
  const FilterSheet({super.key, required this.filters});

  final ShopFilters filters;

  @override
  State<FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<FilterSheet> {
  late ItemCategory? _category = widget.filters.category;
  late ShopSort _sort = widget.filters.sort;
  late Set<String> _sizes = widget.filters.sizes;
  late Set<ItemCondition> _conditions = widget.filters.conditions;
  late bool _followedOnly = widget.filters.followedOnly;
  late final _brand = TextEditingController(text: widget.filters.brand);
  late final _min = TextEditingController(text: _pounds(widget.filters.minPence));
  late final _max = TextEditingController(text: _pounds(widget.filters.maxPence));

  static String _pounds(int? pence) => pence == null
      ? ''
      : pence % 100 == 0
          ? '${pence ~/ 100}'
          : (pence / 100).toStringAsFixed(2);

  @override
  void dispose() {
    for (final field in [_brand, _min, _max]) {
      field.dispose();
    }
    super.dispose();
  }

  void _apply() {
    final prices = [readPence(_min.text), readPence(_max.text)];
    // Typed the wrong way round is still clear enough.
    if (prices[0] != null && prices[1] != null && prices[0]! > prices[1]!) {
      prices.setAll(0, prices.reversed.toList());
    }
    Navigator.pop(
      context,
      ShopFilters(
        category: _category,
        sort: _sort,
        sizes: _sizes,
        conditions: _conditions,
        brand: _brand.text.trim(),
        minPence: prices[0],
        maxPence: prices[1],
        followedOnly: _followedOnly,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Section(
                    'Sort by',
                    ChoiceChips<ShopSort>(
                      options: ShopSort.values,
                      label: (sort) => sort.label,
                      selected: {_sort},
                      onTap: (sort) => setState(() => _sort = sort),
                    ),
                  ),
                  _Section(
                    'Category',
                    ChoiceChips<ItemCategory?>(
                      options: const [null, ...ItemCategory.values],
                      label: (category) => category?.label ?? 'All',
                      selected: {_category},
                      onTap: (category) => setState(() {
                        if (category != _category) _sizes = const {};
                        _category = category;
                      }),
                    ),
                  ),
                  if (_category?.sizes case final sizes? when sizes.isNotEmpty)
                    _Section(
                      _category == ItemCategory.shoes ? 'UK size' : 'Size',
                      ChoiceChips<String>(
                        options: sizes,
                        label: (size) => size,
                        selected: _sizes,
                        onTap: (size) => setState(() => _sizes = _toggled(_sizes, size)),
                      ),
                    ),
                  _Section(
                    'Condition',
                    ChoiceChips<ItemCondition>(
                      options: ItemCondition.values,
                      label: (condition) => condition.label,
                      selected: _conditions,
                      onTap: (condition) =>
                          setState(() => _conditions = _toggled(_conditions, condition)),
                    ),
                  ),
                  _Section(
                    'Price',
                    Row(
                      children: [
                        Expanded(child: _price(_min, 'Lowest')),
                        const SizedBox(width: 12),
                        Expanded(child: _price(_max, 'Highest')),
                      ],
                    ),
                  ),
                  _Section(
                    'Brand',
                    TextField(
                      controller: _brand,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(hintText: 'Any brand'),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Only from people I follow'),
                    value: _followedOnly,
                    onChanged: (on) => setState(() => _followedOnly = on),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Digital items: coming soon',
                    style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                12 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, const ShopFilters()),
                    child: const Text('Clear all'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                      onPressed: _apply,
                      child: const Text('Show items'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );

  static Set<T> _toggled<T>(Set<T> set, T value) =>
      set.contains(value) ? set.difference({value}) : {...set, value};

  Widget _price(TextEditingController field, String hint) => TextField(
        controller: field,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(hintText: hint, prefixText: '£ '),
      );
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.child);

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      );
}

/// Options to tap, wrapped over as many lines as they need.
class ChoiceChips<T> extends StatelessWidget {
  const ChoiceChips({
    super.key,
    required this.options,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final List<T> options;
  final String Function(T option) label;
  final Set<T> selected;
  final ValueChanged<T> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final option in options)
          ChoiceChip(
            label: Text(label(option)),
            selected: selected.contains(option),
            onSelected: (_) => onTap(option),
            showCheckmark: false,
            labelStyle: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: selected.contains(option) ? scheme.onPrimary : scheme.onSurface,
            ),
            selectedColor: scheme.primary,
            backgroundColor: scheme.surfaceContainer,
            side: BorderSide.none,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
      ],
    );
  }
}
