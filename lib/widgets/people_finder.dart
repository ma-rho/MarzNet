import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/feed.dart' show blockedPeople;
import 'package:myapp/services/people.dart';
import 'package:myapp/widgets/marz_icon.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:myapp/widgets/user_avatar.dart';

/// Names keep their capitals in the database and it only matches exact starts,
/// so look for the likely spellings of what was typed.
Set<String> usernameSpellings(String query) {
  final typed = query.trim();
  if (typed.isEmpty) return const {};
  final lower = typed.toLowerCase();
  return {typed, lower, typed.toUpperCase(), lower[0].toUpperCase() + lower.substring(1)};
}

/// People whose username, or name, starts with [query].
Future<Map<String, Person>> findPeople(String query) async {
  final users = FirebaseFirestore.instance.collection('users');
  // Usernames never start with @, but people type it.
  final typed = query.trim().replaceFirst(RegExp('^@'), '');
  final found = await Future.wait([
    for (final field in ['username', 'name'])
      for (final spelling in usernameSpellings(typed))
        users
            .where(field, isGreaterThanOrEqualTo: spelling)
            .where(field, isLessThanOrEqualTo: '$spelling\uf8ff')
            .limit(10)
            .get(),
  ]);
  return {
    for (final result in found)
      for (final user in result.docs) user.id: People.fromUser(user.data()),
  };
}

/// A search for people, over whatever is shown until someone types.
class PeopleFinder extends StatefulWidget {
  const PeopleFinder({
    super.key,
    required this.hint,
    required this.onChosen,
    required this.child,
    this.me,
    this.find = findPeople,
    this.autofocus = false,
    this.chosen = const {},
  });

  final String hint;
  final void Function(String uid, Person person) onChosen;

  /// Shown while nothing is typed.
  final Widget child;

  /// Left out of the results.
  final String? me;
  final Future<Map<String, Person>> Function(String query) find;
  final bool autofocus;

  /// Shown with a tick.
  final Set<String> chosen;

  @override
  State<PeopleFinder> createState() => _PeopleFinderState();
}

class _PeopleFinderState extends State<PeopleFinder> {
  final _search = TextEditingController();
  Timer? _typing;
  String _query = '';

  /// Null while looking.
  Map<String, Person>? _found;
  bool _failed = false;

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _typing?.cancel();
    setState(() {
      _query = text.trim();
      _found = null;
      _failed = false;
    });
    if (_query.isNotEmpty) _typing = Timer(const Duration(milliseconds: 300), _find);
  }

  Future<void> _find() async {
    final query = _query;
    Map<String, Person>? found;
    try {
      found = await widget.find(query);
    } catch (e) {
      debugPrint('Could not search people: $e');
    }
    if (!mounted || query != _query) return;
    setState(() {
      _failed = found == null;
      _found = found;
    });
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _search,
              autofocus: widget.autofocus,
              onChanged: _typed,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: widget.hint,
                prefixIcon: const Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: MarzIcon(MarzIcons.search, size: 22),
                  ),
                ),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () {
                          _search.clear();
                          _typed('');
                        },
                      ),
                contentPadding: const EdgeInsets.symmetric(vertical: 11),
              ),
            ),
          ),
          Expanded(child: _query.isEmpty ? widget.child : _results()),
        ],
      );

  Widget _results() {
    if (_failed) {
      return EmptyState(
        title: 'That search did not work',
        message: 'Check your connection, then try again.',
        actionLabel: 'Try again',
        onAction: () => _typed(_search.text),
      );
    }
    final found = _found;
    if (found == null) return const Center(child: OrbitLoader(size: 44));
    final people = [
      for (final entry in found.entries)
        if (entry.key != widget.me && !blockedPeople.value.contains(entry.key)) entry,
    ];
    if (people.isEmpty) {
      return const EmptyState(
        title: 'Nobody found',
        message: 'Try the start of their username or name.',
      );
    }
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: people.length,
      itemBuilder: (context, index) {
        final MapEntry(key: uid, value: person) = people[index];
        return ListTile(
          key: ValueKey(uid),
          leading: UserAvatar(name: person.name, imageUrl: person.imageUrl, radius: 24),
          title: Text(
            person.name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          trailing: widget.chosen.contains(uid) ? const Icon(Icons.check) : null,
          onTap: () => widget.onChosen(uid, person),
        );
      },
    );
  }
}
