import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/shop/address.dart';
import 'package:myapp/shop/delivery.dart';
import 'package:myapp/shop/fees.dart';
import 'package:myapp/shop/listing.dart';
import 'package:myapp/shop/pickup.dart';
import 'package:myapp/shop/shop_filters.dart' show ChoiceChips;
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

typedef SavedMethods = Map<DeliveryMethod, Map<String, dynamic>>;

/// How the signed-in person delivers what they sell.
class DeliverySettingsPage extends StatefulWidget {
  const DeliverySettingsPage({super.key, this.watch = _mine, this.pickup = watchPickup});

  final Stream<SavedMethods> Function() watch;
  final Stream<Pickup?> Function() pickup;

  static Stream<SavedMethods> _mine() => FirebaseFirestore.instance
      .collection('sellers')
      .doc(FirebaseAuth.instance.currentUser!.uid)
      .collection('deliveryMethods')
      .snapshots()
      .map((list) => {
            for (final doc in list.docs)
              if (DeliveryMethod.of(doc.id) case final method?) method: doc.data(),
          });

  @override
  State<DeliverySettingsPage> createState() => _DeliverySettingsPageState();
}

class _DeliverySettingsPageState extends State<DeliverySettingsPage> {
  late final _saved = widget.watch();
  late final _pickup = widget.pickup().asBroadcastStream();

  static String _summary(DeliveryMethod method, Map<String, dynamic>? saved) {
    if (saved == null) return 'Off';
    if (method == DeliveryMethod.collection) return 'On';
    if (method.isLive) return 'On, priced at checkout';
    if (method == DeliveryMethod.local) {
      final fee = saved['feePence'];
      return fee == 0 ? 'On, free' : 'On, ${fee is int ? pounds(fee) : ''}';
    }
    final prices = saved['prices'];
    final amounts = [if (prices is Map) ...prices.values.whereType<int>()]..sort();
    return amounts.isEmpty ? 'On' : 'On, from ${pounds(amounts.first)}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Delivery options')),
        body: StreamBuilder(
          stream: _saved,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const EmptyState(
                title: 'This could not be loaded',
                message: 'Check your connection, then open it again.',
              );
            }
            final saved = snapshot.data;
            if (saved == null) return const Center(child: OrbitLoader(size: 48));
            return ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Text(
                    'Turn on every way you can deliver. Buyers choose from the ones that fit their '
                    'address and order.',
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                StreamBuilder(
                  stream: _pickup,
                  builder: (context, pickup) => PickupTile(
                    pickup: pickup.data,
                    onTap: () => PickupPage.open(context, pickup.data),
                  ),
                ),
                const Divider(),
                for (final method in DeliveryMethod.values)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    leading: Icon(method.icon),
                    title: Text(method.label),
                    subtitle: Text(_summary(method, saved[method])),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DeliveryMethodPage(
                          method: method,
                          saved: saved[method],
                          pickup: widget.pickup,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      );
}

/// Sets up one way of delivering.
class DeliveryMethodPage extends StatefulWidget {
  const DeliveryMethodPage({
    super.key,
    required this.method,
    this.saved,
    this.save = Server.saveDeliveryMethod,
    this.pickup = watchPickup,
  });

  final DeliveryMethod method;

  /// What is stored now. Null while the method is off.
  final Map<String, dynamic>? saved;
  final Future<void> Function(Map<String, dynamic> change) save;
  final Stream<Pickup?> Function() pickup;

  @override
  State<DeliveryMethodPage> createState() => _DeliveryMethodPageState();
}

class _DeliveryMethodPageState extends State<DeliveryMethodPage> {
  static const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  late final _pickup = widget.method.isLive ? widget.pickup().asBroadcastStream() : null;
  late final Map<String, dynamic> _old = widget.saved ?? const {};

  TextEditingController _amount(Object? pence) => TextEditingController(
        text: pence is int ? (pence / 100).toStringAsFixed(2).replaceFirst(RegExp(r'\.00$'), '') : '',
      );
  TextEditingController _number(Object? value, [String empty = '']) =>
      TextEditingController(text: value is int ? '$value' : empty);

  late final _name = TextEditingController(text: _old['name'] is String ? _old['name'] as String : '');
  late final _prices = {
    for (final parcel in ParcelSize.values)
      parcel: _amount(_old['prices'] is Map ? (_old['prices'] as Map)[parcel.name] : null),
  };
  late final _minDays = _number(_old['minDays'], '2');
  late final _maxDays = _number(_old['maxDays'], '4');
  late final _postcode = TextEditingController(
    text: _old['origin'] is Map ? '${(_old['origin'] as Map)['postcode']}' : '',
  );
  late final _miles = _number(_old['miles'], widget.saved == null ? '3' : '');
  late final _districts = TextEditingController(
    text: _old['districts'] is List ? (_old['districts'] as List).join(', ') : '',
  );
  late final _fee = _amount(_old['feePence']);
  late final _minOrder = _amount(_old['minOrderPence'] == 0 ? null : _old['minOrderPence']);
  late final _freeOver = _amount(_old['freeOverPence']);
  late Set<int> _days = {
    if (_old['days'] is List) ...(_old['days'] as List).whereType<int>() else ...[1, 2, 3, 4, 5],
  };
  late String _from = _old['from'] is String ? _old['from'] as String : '10:00';
  late String _to = _old['to'] is String ? _old['to'] as String : '18:00';

  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final field in [
      _name, ..._prices.values, _minDays, _maxDays, _postcode, _miles, _districts, _fee, _minOrder,
      _freeOver,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  /// An amount, or null when the box is empty. Throws when it is no amount.
  static int? _pence(TextEditingController field, String what) {
    if (field.text.trim().isEmpty) return null;
    return readPence(field.text) ?? (throw ServerException('Check $what. Enter it like 3.50.'));
  }

  static int? _whole(TextEditingController field, String what) {
    if (field.text.trim().isEmpty) return null;
    return int.tryParse(field.text.trim()) ?? (throw ServerException('Check $what.'));
  }

  Map<String, dynamic> _read() {
    final method = widget.method;
    if (method.isLive) return const {};
    if (method == DeliveryMethod.courier) {
      return {
        'name': _name.text.trim(),
        'prices': {
          for (final MapEntry(:key, :value) in _prices.entries)
            if (_pence(value, 'the ${key.label.toLowerCase()} price') case final pence?) key.name: pence,
        },
        'minDays': _whole(_minDays, 'the number of days'),
        'maxDays': _whole(_maxDays, 'the number of days'),
      };
    }
    final postcode = tidyPostcode(_postcode.text);
    if (postcode == null) throw const ServerException('Enter your full postcode, like SE15 4QN.');
    return {
      'postcode': postcode,
      'days': _days.toList()..sort(),
      'from': _from,
      'to': _to,
      if (method == DeliveryMethod.local) ...{
        'miles': _whole(_miles, 'the number of miles'),
        'districts': [
          for (final one in _districts.text.split(RegExp(r'[\s,;]+')))
            if (one.isNotEmpty) one.toUpperCase(),
        ],
        'feePence': _pence(_fee, 'your fee') ?? 0,
        'minOrderPence': _pence(_minOrder, 'the smallest order') ?? 0,
        'freeOverPence': _pence(_freeOver, 'the free delivery amount'),
      },
    };
  }

  Future<void> _send(Map<String, dynamic> Function() read) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await widget.save({...read(), 'method': widget.method.id});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      debugPrint('Could not save a delivery method: $e');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is ServerException ? e.message : 'That did not work. Please try again.';
      });
    }
  }

  Future<void> _pickTime(String now, ValueChanged<String> chosen) async {
    final [hour, minute] = now.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(hour), minute: int.parse(minute)),
    );
    if (picked == null || !mounted) return;
    String two(int n) => '$n'.padLeft(2, '0');
    setState(() => chosen('${two(picked.hour)}:${two(picked.minute)}'));
  }

  Widget _money(String label, TextEditingController field) => WordsField(
        label: label,
        controller: field,
        limit: 8,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
      );

  Widget _count(String label, TextEditingController field) => WordsField(
        label: label,
        controller: field,
        limit: 2,
        keyboardType: TextInputType.number,
      );

  Widget _pair(Widget first, Widget second) => Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [Expanded(child: first), const SizedBox(width: 12), Expanded(child: second)],
      );

  Widget _note(String text) => Text(
        text,
        style: TextStyle(
          fontSize: 14,
          height: 1.4,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );

  Widget _time(String label, String value, ValueChanged<String> chosen) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FieldLabel(label),
          OutlinedButton(
            onPressed: () => _pickTime(value, chosen),
            child: Text(value, semanticsLabel: '$label $value. Change.'),
          ),
        ],
      );

  /// Turns it on, after asking for a pickup address if there is none.
  Future<void> _turnOnLive(Pickup? pickup) async {
    if (pickup == null && !await PickupPage.open(context, null)) return;
    if (mounted) await _send(_read);
  }

  Widget _liveBody() => StreamBuilder(
        stream: _pickup,
        builder: (context, snapshot) => FormBody(
          busy: _saving,
          error: _error,
          button: widget.saved == null ? 'Turn on' : 'Done',
          onDone: widget.saved == null
              ? () => _turnOnLive(snapshot.data)
              : () => Navigator.pop(context),
          children: [
            _note(
              'Buyers see today\u2019s price for your parcel at checkout, with MarzNet\u2019s postage '
              'fee in it, and pay it on top. ${widget.method == DeliveryMethod.inpost
                  ? 'The buyer chooses a locker near them. You drop the parcel at any InPost locker.'
                  : 'You drop it off, or Royal Mail collects it from your door for 30p.'}',
            ),
            PickupTile(
              inset: 0,
              pickup: snapshot.data,
              onTap: () => PickupPage.open(context, snapshot.data),
            ),
            _note(
              'When something sells, get its label from the order. MarzNet fills in where it goes, '
              'and that cannot be changed.',
            ),
          ],
        ),
      );

  List<Widget> get _courierFields => [
        WordsField(label: 'Which courier?', controller: _name, limit: 40),
        _note(
          'Set what the buyer pays for each parcel size. You buy the postage yourself for now. '
          'Leave a size empty if you do not offer it.',
        ),
        for (final MapEntry(:key, :value) in _prices.entries)
          _money('${key.label}, in pounds', value),
        _pair(
          _count('Quickest, in working days', _minDays),
          _count('Longest, in working days', _maxDays),
        ),
      ];

  List<Widget> get _localFields => [
        _money('Your delivery fee, in pounds', _fee),
        _note('Leave it empty to deliver free.'),
        _pair(_money('Smallest order', _minOrder), _money('Free over', _freeOver)),
        _count('How many miles you deliver', _miles),
        WordsField(
          label: 'Postcode areas you also deliver to, like SE1, SE15',
          controller: _districts,
          limit: 240,
        ),
      ];

  List<Widget> get _placeFields => [
        WordsField(
          label: widget.method == DeliveryMethod.local
              ? 'Postcode you deliver from'
              : 'Postcode to collect from',
          controller: _postcode,
          limit: 10,
        ),
        _note(
          widget.method == DeliveryMethod.local
              ? 'Buyers never see this postcode. It is only used to measure the distance.'
              : 'Buyers see only the first half, like SE15, until they have paid.',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const FieldLabel('Days'),
            ChoiceChips<int>(
              options: const [1, 2, 3, 4, 5, 6, 7],
              label: (day) => _dayNames[day - 1],
              selected: _days,
              onTap: (day) => setState(
                () => _days = _days.contains(day) ? _days.difference({day}) : {..._days, day},
              ),
            ),
          ],
        ),
        _pair(
          _time('From', _from, (time) => _from = time),
          _time('Until', _to, (time) => _to = time),
        ),
      ];

  @override
  Widget build(BuildContext context) => PopScope(
        // Leaving while it saves would close the page behind this one too.
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(
            title: Text(widget.method.label),
            actions: [
              if (widget.saved != null)
                TextButton(
                  onPressed: _saving ? null : () => _send(() => {'on': false}),
                  child: const Text('Turn off'),
                ),
            ],
          ),
          body: widget.method.isLive ? _liveBody() : FormBody(
            busy: _saving,
            error: _error,
            button: widget.saved == null ? 'Turn on' : 'Save changes',
            onDone: () => _send(_read),
            children: [
              if (widget.method == DeliveryMethod.courier) ..._courierFields,
              if (widget.method == DeliveryMethod.local) ..._localFields,
              if (widget.method != DeliveryMethod.courier) ..._placeFields,
            ],
          ),
        ),
      );
}
