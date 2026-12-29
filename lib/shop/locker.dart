import 'package:flutter/material.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// An InPost locker.
class Locker {
  const Locker({required this.id, required this.name, required this.place, this.metres});

  factory Locker.read(Map<Object?, Object?> data) => Locker(
        id: '${data['id']}',
        name: '${data['name']}',
        place: '${data['place']}',
        metres: data['metres'] is num ? (data['metres']! as num).toInt() : null,
      );

  final String id;
  final String name;
  final String place;
  final int? metres;

  /// "0.3 miles away", in a straight line.
  String? get distance {
    if (metres == null) return null;
    final miles = metres! / 1609.344;
    return miles < 0.1 ? 'Less than 0.1 miles away' : '${miles.toStringAsFixed(1)} miles away';
  }
}

/// Where a parcel waits, and the mobile that gets the code to open it.
typedef LockerChoice = ({Locker locker, String mobile});

/// "+44 7700 900123" as "07700900123", or null when it is no UK mobile.
String? tidyMobile(String typed) {
  final digits =
      typed.replaceAll(RegExp(r'[\s()-]'), '').replaceFirst(RegExp(r'^(\+44|0044)0?'), '0');
  return RegExp(r'^07[1-9]\d{8}$').hasMatch(digits) ? digits : null;
}

/// Chooses a locker near the buyer. Returns a [LockerChoice].
class LockerPage extends StatefulWidget {
  const LockerPage({super.key, required this.find, this.chosen, this.mobile});

  final Future<List<Locker>> Function() find;
  final LockerChoice? chosen;

  /// The number on the person's account, to start with.
  final String? mobile;

  @override
  State<LockerPage> createState() => _LockerPageState();
}

class _LockerPageState extends State<LockerPage> {
  late final _mobile = TextEditingController(text: widget.chosen?.mobile ?? widget.mobile);
  late Future<List<Locker>> _lockers = widget.find();
  late Locker? _locker = widget.chosen?.locker;
  bool _tried = false;

  @override
  void dispose() {
    _mobile.dispose();
    super.dispose();
  }

  void _done() {
    final mobile = tidyMobile(_mobile.text);
    setState(() => _tried = true);
    if (mobile != null && _locker != null) Navigator.pop(context, (locker: _locker!, mobile: mobile));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Choose a locker')),
        body: FutureBuilder(
          future: _lockers,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: OrbitLoader(size: 48));
            }
            final lockers = snapshot.data;
            if (lockers == null) {
              final error = snapshot.error;
              return EmptyState(
                title: 'No lockers to show',
                message: error is ServerException ? error.message : 'Please try again.',
                actionLabel: 'Try again',
                onAction: () => setState(() => _lockers = widget.find()),
              );
            }
            if (lockers.isEmpty) {
              return const EmptyState(
                title: 'No lockers near you',
                message: 'Go back and choose another way to get it.',
              );
            }
            return FormBody(
              busy: false,
              error: _tried && _locker == null ? 'Choose a locker.' : null,
              button: 'Use this locker',
              onDone: _done,
              children: [
                WordsField(
                  label: 'Your mobile number',
                  controller: _mobile,
                  limit: 20,
                  keyboardType: TextInputType.phone,
                  error: _tried && tidyMobile(_mobile.text) == null
                      ? 'Enter a UK mobile number, like 07700 900123.'
                      : null,
                ),
                Text(
                  'InPost sends the code that opens the locker to this number and your email. The '
                  'seller does not see either. You have 3 days to collect it.',
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                RadioGroup<String>(
                  groupValue: _locker?.id,
                  onChanged: (id) => setState(
                    () => _locker = lockers.where((one) => one.id == id).firstOrNull,
                  ),
                  child: Column(
                    children: [
                      for (final locker in lockers)
                        RadioListTile<String>(
                          contentPadding: EdgeInsets.zero,
                          value: locker.id,
                          title: Text(locker.name),
                          subtitle: Text([locker.place, ?locker.distance].join('\n')),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
}
