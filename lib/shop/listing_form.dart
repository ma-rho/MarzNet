import 'package:flutter/material.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/shop/shop_filters.dart';
import 'package:myapp/widgets/form_controls.dart';

/// What a seller has filled in so far, and what is still wrong with it.
class ListingForm extends ChangeNotifier {
  ListingForm();

  /// Starts from an item that is already listed.
  ListingForm.of(FeedPost post)
      : category = post.category,
        condition = post.condition,
        parcel = post.parcel,
        weightKg = post.weightKg,
        size = post.itemSize,
        stock = post.stock {
    name.text = post.data['productName'] is String ? post.data['productName'] as String : '';
    description.text = post.itemDescription;
    brand.text = post.brand;
    colour.text = post.colour;
    if (post.pence case final pence?) price.text = (pence / 100).toStringAsFixed(2);
  }

  /// The same limits as the server.
  static const lowestPence = 100;
  static const highestPence = 500000;

  final name = TextEditingController();
  final price = TextEditingController();
  final description = TextEditingController();
  final brand = TextEditingController();
  final colour = TextEditingController();
  ItemCategory? category;
  ItemCondition? condition;
  ParcelSize? parcel;
  int? weightKg;
  String size = '';
  int stock = 1;

  String? nameError;
  String? priceError;
  String? categoryError;
  String? sizeError;
  String? conditionError;
  String? parcelError;
  String? weightError;

  List<TextEditingController> get _fields => [name, price, description, brand, colour];

  bool get started =>
      category != null ||
      condition != null ||
      parcel != null ||
      _fields.any((field) => field.text.trim().isNotEmpty);

  void choose(VoidCallback change) {
    change();
    notifyListeners();
  }

  /// Everything about the item, or null after marking what is missing.
  ItemDetails? read() {
    final pence = readPence(price.text);
    nameError = name.text.trim().isEmpty ? 'Say what you are selling.' : null;
    priceError = pence == null
        ? 'Enter a price, like 12.50.'
        : pence < lowestPence || pence > highestPence
            ? 'Set a price between £1 and £5,000.'
            : null;
    categoryError = category == null ? 'Choose a category.' : null;
    sizeError = (category?.sizes.isNotEmpty ?? false) && size.isEmpty ? 'Choose a size.' : null;
    conditionError = condition == null ? 'Say what condition it is in.' : null;
    parcelError = parcel == null ? 'Choose a parcel size.' : null;
    final weights = parcel?.weights ?? const <int>[];
    weightError = weights.isNotEmpty && !weights.contains(weightKg)
        ? 'Say how much it weighs once it is packed.'
        : null;
    notifyListeners();
    if ([
      nameError, priceError, categoryError, sizeError, conditionError, parcelError, weightError, //
    ].any((error) => error != null)) {
      return null;
    }
    return ItemDetails(
      name: name.text.trim(),
      description: description.text.trim(),
      pence: pence!,
      category: category!,
      condition: condition!,
      parcel: parcel!,
      weightKg: weights.isEmpty ? null : weightKg,
      size: size,
      brand: brand.text.trim(),
      colour: colour.text.trim(),
      stock: stock,
    );
  }

  void clear() {
    for (final field in _fields) {
      field.clear();
    }
    category = null;
    condition = null;
    parcel = null;
    weightKg = null;
    size = '';
    stock = 1;
    nameError = priceError = categoryError = sizeError = conditionError = null;
    parcelError = weightError = null;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }
}

/// The form for an item, apart from its photos.
class ListingFields extends StatelessWidget {
  const ListingFields({super.key, required this.form});

  final ListingForm form;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: form,
        builder: (context, _) {
          final sizes = form.category?.sizes ?? const <String>[];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WordsField(
                label: 'What are you selling?',
                controller: form.name,
                limit: 120,
                error: form.nameError,
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: WordsField(
                      label: 'Price in pounds',
                      controller: form.price,
                      limit: 10,
                      error: form.priceError,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    ),
                  ),
                  const SizedBox(width: 16),
                  _Stock(stock: form.stock, onChanged: (n) => form.choose(() => form.stock = n)),
                ],
              ),
              ValueListenableBuilder(
                valueListenable: form.price,
                builder: (context, typed, _) {
                  final pence = readPence(typed.text);
                  if (pence == null || pence < ListingForm.lowestPence) return const SizedBox();
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'You get ${pounds(pence)}. Buyers see ${pounds(Fees.current.shown(pence))}, '
                      'which includes MarzNet\u2019s fee'
                      '${Fees.current.small(pence) > 0 ? ' and a small order fee' : ''}.',
                      style: TextStyle(
                        fontSize: 14,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 18),
              _Picker(
                'Category',
                error: form.categoryError,
                child: ChoiceChips<ItemCategory>(
                  options: ItemCategory.values,
                  label: (category) => category.label,
                  selected: {if (form.category case final category?) category},
                  onTap: (category) => form.choose(() {
                    if (form.category != category) form.size = '';
                    form
                      ..category = category
                      ..categoryError = null
                      ..sizeError = null;
                  }),
                ),
              ),
              if (sizes.isNotEmpty)
                _Picker(
                  form.category == ItemCategory.shoes ? 'UK size' : 'Size',
                  error: form.sizeError,
                  child: ChoiceChips<String>(
                    options: sizes,
                    label: (size) => size,
                    selected: {form.size},
                    onTap: (size) => form.choose(() {
                      form
                        ..size = size
                        ..sizeError = null;
                    }),
                  ),
                ),
              _Picker(
                'Condition',
                error: form.conditionError,
                child: ChoiceChips<ItemCondition>(
                  options: ItemCondition.values,
                  label: (condition) => condition.label,
                  selected: {if (form.condition case final condition?) condition},
                  onTap: (condition) => form.choose(() {
                    form
                      ..condition = condition
                      ..conditionError = null;
                  }),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: WordsField(label: 'Brand, if any', controller: form.brand, limit: 60),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: WordsField(label: 'Colour', controller: form.colour, limit: 30),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              WordsField(
                label: 'Description',
                controller: form.description,
                limit: 5000,
                lines: 4,
              ),
              const SizedBox(height: 18),
              _Picker(
                'Parcel size, once it is packed',
                error: form.parcelError,
                child: ChoiceChips<ParcelSize>(
                  options: ParcelSize.values,
                  label: (parcel) => parcel.label,
                  selected: {if (form.parcel case final parcel?) parcel},
                  onTap: (parcel) => form.choose(() {
                    form
                      ..parcel = parcel
                      ..parcelError = null
                      ..weightError = null;
                  }),
                ),
              ),
              if (form.parcel case final parcel?)
                Text(
                  parcel.note,
                  style: TextStyle(
                    fontSize: 14,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              if (form.parcel case ParcelSize(:final weights) when weights.isNotEmpty) ...[
                const SizedBox(height: 16),
                _Picker(
                  'Weight, once it is packed',
                  error: form.weightError,
                  child: ChoiceChips<int>(
                    options: weights,
                    label: (kg) => 'Up to $kg kg',
                    selected: {if (form.weightKg case final kg?) kg},
                    onTap: (kg) => form.choose(() {
                      form
                        ..weightKg = kg
                        ..weightError = null;
                    }),
                  ),
                ),
              ],
            ],
          );
        },
      );
}

class _Picker extends StatelessWidget {
  const _Picker(this.label, {required this.child, this.error});

  final String label;
  final String? error;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FieldLabel(label),
            child,
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ),
          ],
        ),
      );
}

class _Stock extends StatelessWidget {
  const _Stock({required this.stock, required this.onChanged});

  final int stock;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('How many?'),
          Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'One fewer',
                onPressed: stock > 1 ? () => onChanged(stock - 1) : null,
                icon: const Icon(Icons.remove, size: 20),
              ),
              Semantics(
                liveRegion: true,
                child: SizedBox(
                  width: 36,
                  child: Text(
                    '$stock',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'One more',
                onPressed: stock < 99 ? () => onChanged(stock + 1) : null,
                icon: const Icon(Icons.add, size: 20),
              ),
            ],
          ),
        ],
      );
}
