import 'package:flutter/foundation.dart';

/// Sign-in state that Firebase Auth does not know about.
class AppSession extends ChangeNotifier {
  AppSession._();

  static final AppSession instance = AppSession._();

  bool _guest = false;
  bool _creatingAccount = false;

  /// The person chose to look around without an account.
  bool get guest => _guest;
  set guest(bool value) {
    if (_guest == value) return;
    _guest = value;
    notifyListeners();
  }

  /// True from creating the sign-in until its profile is saved, so the sign-up
  /// form stays on screen and can show an error.
  bool get creatingAccount => _creatingAccount;
  set creatingAccount(bool value) {
    if (_creatingAccount == value) return;
    _creatingAccount = value;
    notifyListeners();
  }
}
