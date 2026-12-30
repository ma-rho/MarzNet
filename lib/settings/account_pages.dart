import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/pages/login_page.dart' show authErrorMessage;
import 'package:myapp/services/account_details.dart';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/shop/locker.dart' show tidyMobile;
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';

/// One change to an account: a few fields and a button. [save] returns what to
/// say afterwards, and closes the page.
abstract class _AccountForm extends StatefulWidget {
  const _AccountForm({super.key});
}

abstract class _AccountFormState<T extends _AccountForm> extends State<T> {
  bool _busy = false;
  bool tried = false;
  String? _error;

  String get title;
  String get button;
  List<Widget> get fields;

  /// Whether what was typed can be sent.
  bool get isReady;
  Future<String> save();

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      tried = true;
      _error = null;
    });
    if (!isReady || _busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    String? error;
    try {
      final said = await save();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(said)));
      if (mounted) Navigator.of(context).pop(true);
      return;
    } on UsernameTakenException catch (e) {
      error = '$e';
    } on FirebaseAuthException catch (e) {
      error = switch (e.code) {
        'invalid-credential' || 'wrong-password' => 'That is not your current password.',
        _ => authErrorMessage(e.code, e.message),
      };
    } catch (e) {
      debugPrint('Could not change the account: $e');
      error = 'That could not be saved. Please try again.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  Widget note(String text) => Text(
        text,
        style: TextStyle(
          fontSize: 14,
          height: 1.4,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: Scaffold(
          appBar: AppBar(title: Text(title)),
          body: FormBody(
            button: button,
            busy: _busy,
            error: _error,
            onDone: _save,
            children: fields,
          ),
        ),
      );
}

class UsernamePage extends _AccountForm {
  const UsernamePage({super.key, required this.username, this.change = _change});

  final String username;
  final Future<void> Function(String username) change;

  static Future<void> _change(String username) async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    await AccountService().changeUsername(uid: uid, username: username);
    People.instance.forget(uid);
  }

  @override
  State<UsernamePage> createState() => _UsernamePageState();
}

class _UsernamePageState extends _AccountFormState<UsernamePage> {
  late final _name = TextEditingController(text: widget.username);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? get _problem => AccountService.validateUsername(_name.text.trim());

  @override
  String get title => 'Username';
  @override
  String get button => 'Save';
  @override
  bool get isReady => _problem == null;

  @override
  Future<String> save() async {
    final name = _name.text.trim();
    if (name != widget.username) await widget.change(name);
    return 'You are now $name.';
  }

  @override
  List<Widget> get fields => [
        LabelledField(
          label: 'Username',
          controller: _name,
          errorText: tried ? _problem : null,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
        ),
        note('Everyone sees this. When you change it, someone else can take the old one.'),
      ];
}

class PhoneNumberPage extends _AccountForm {
  const PhoneNumberPage({super.key, required this.phone, this.account = const AccountDetails()});

  final String phone;
  final AccountDetails account;

  @override
  State<PhoneNumberPage> createState() => _PhoneNumberPageState();
}

class _PhoneNumberPageState extends _AccountFormState<PhoneNumberPage> {
  late final _phone = TextEditingController(text: widget.phone);

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  String get _typed => _phone.text.trim();

  @override
  String get title => 'Mobile number';
  @override
  String get button => 'Save';
  @override
  bool get isReady => _typed.isEmpty || tidyMobile(_typed) != null;

  @override
  Future<String> save() async {
    await widget.account.savePhone(_typed.isEmpty ? '' : tidyMobile(_typed)!);
    return _typed.isEmpty ? 'Your number was removed.' : 'Your number is saved.';
  }

  @override
  List<Widget> get fields => [
        LabelledField(
          label: 'Mobile number',
          controller: _phone,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          textInputAction: TextInputAction.done,
          errorText: tried && !isReady ? 'Enter a UK mobile number, like 07700 900123.' : null,
          onSubmitted: (_) => _save(),
        ),
        note(
          'Fills in your number when a delivery needs one, such as an InPost locker. Nobody sees '
          'it on your profile. Leave it empty to remove it.',
        ),
      ];
}

class PasswordPage extends _AccountForm {
  const PasswordPage({super.key, this.account = const AccountDetails()});

  final AccountDetails account;

  @override
  State<PasswordPage> createState() => _PasswordPageState();
}

class _PasswordPageState extends _AccountFormState<PasswordPage> {
  static const _shortest = 8;

  final _now = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();

  @override
  void dispose() {
    for (final field in [_now, _next, _again]) {
      field.dispose();
    }
    super.dispose();
  }

  String? get _nextProblem => _next.text.length < _shortest
      ? 'Use at least $_shortest characters.'
      : _next.text == _now.text
          ? 'Choose one that is different from your current password.'
          : null;

  String? get _againProblem => _again.text == _next.text ? null : 'These do not match.';

  @override
  String get title => 'Password';
  @override
  String get button => 'Change password';
  @override
  bool get isReady => _now.text.isNotEmpty && _nextProblem == null && _againProblem == null;

  @override
  Future<String> save() async {
    await widget.account.changePassword(_now.text, _next.text);
    return 'Your password is changed. Other devices are signed out.';
  }

  @override
  List<Widget> get fields => [
        LabelledField(
          label: 'Current password',
          controller: _now,
          password: true,
          autofillHints: const [AutofillHints.password],
          errorText: tried && _now.text.isEmpty ? 'Enter your current password.' : null,
        ),
        LabelledField(
          label: 'New password',
          controller: _next,
          password: true,
          autofillHints: const [AutofillHints.newPassword],
          errorText: tried ? _nextProblem : null,
        ),
        LabelledField(
          label: 'New password again',
          controller: _again,
          password: true,
          autofillHints: const [AutofillHints.newPassword],
          textInputAction: TextInputAction.done,
          errorText: tried ? _againProblem : null,
          onSubmitted: (_) => _save(),
        ),
        note('Forgotten your current one? Sign out, then choose Forgot password.'),
      ];
}

class EmailPage extends _AccountForm {
  const EmailPage({super.key, required this.email, this.account = const AccountDetails()});

  final String email;
  final AccountDetails account;

  @override
  State<EmailPage> createState() => _EmailPageState();
}

class _EmailPageState extends _AccountFormState<EmailPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String get _typed => _email.text.trim();
  String? get _problem => !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_typed)
      ? 'Enter an email address.'
      : _typed.toLowerCase() == widget.email.toLowerCase()
          ? 'That is already your email.'
          : null;

  @override
  String get title => 'Email';
  @override
  String get button => 'Send the link';
  @override
  bool get isReady => _problem == null && _password.text.isNotEmpty;

  @override
  Future<String> save() async {
    await widget.account.changeEmail(_password.text, _typed);
    return 'Open the link we sent to $_typed to finish.';
  }

  @override
  List<Widget> get fields => [
        note('Your email is ${widget.email}.'),
        LabelledField(
          label: 'New email',
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          errorText: tried ? _problem : null,
        ),
        LabelledField(
          label: 'Your password',
          controller: _password,
          password: true,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          errorText: tried && _password.text.isEmpty ? 'Enter your password.' : null,
          onSubmitted: (_) => _save(),
        ),
        note(
          'We send a link to the new address. Your email changes when you open it, and you then '
          'sign in again with the new one.',
        ),
      ];
}

/// Loads what an account page starts with.
Future<String> usernameOf(String uid) async {
  final user = await FirebaseFirestore.instance.collection('users').doc(uid).get();
  return user.data()?['username'] as String? ?? '';
}

/// For people who only sign in with Google, who have no password here.
class GoogleAccountPage extends StatelessWidget {
  const GoogleAccountPage({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const EmptyState(
          title: 'You sign in with Google',
          message: 'Your email and password belong to your Google account, so change them there. '
              'MarzNet never sees your Google password.',
        ),
      );
}
