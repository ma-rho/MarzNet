import 'package:flutter/foundation.dart';

/// Undo and redo for any editor. [T] must never change once made.
class StudioHistory<T> extends ChangeNotifier {
  StudioHistory(this._value) : _saved = _value;

  static const _longest = 60;

  T _value;
  T _saved;
  final List<T> _past = [];
  final List<T> _future = [];

  /// What is on screen now.
  T get value => _value;
  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  /// Shows [value] while a finger is still moving. One [commit] afterwards
  /// makes the whole movement a single step.
  void preview(T value) {
    _value = value;
    notifyListeners();
  }

  void commit() {
    if (identical(_value, _saved)) return;
    _past.add(_saved);
    if (_past.length > _longest) _past.removeAt(0);
    _future.clear();
    _saved = _value;
    notifyListeners();
  }

  /// One complete step.
  void change(T value) {
    _value = value;
    commit();
  }

  void undo() => _step(_past, _future);
  void redo() => _step(_future, _past);

  void _step(List<T> from, List<T> to) {
    if (from.isEmpty) return;
    to.add(_saved);
    _value = _saved = from.removeLast();
    notifyListeners();
  }
}
