import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/pages/login_page.dart' show AgreeLine;
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/auth_service.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/main_logo_widget.dart';
import 'package:myapp/widgets/testers_only.dart';

/// Finishes an account that has a sign-in but no MarzNet profile yet.
class CompleteProfilePage extends StatefulWidget {
  const CompleteProfilePage({super.key, required this.user});

  final User user;

  @override
  State<CompleteProfilePage> createState() => _CompleteProfilePageState();
}

class _CompleteProfilePageState extends State<CompleteProfilePage> {
  late final _name = TextEditingController(text: widget.user.displayName ?? '');
  final _username = TextEditingController();
  bool _saving = false;
  String? _nameError;
  String? _usernameError;
  String? _error;
  Widget? _testersOnly;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _nameError = AccountService.validateName(_name.text);
      _usernameError = AccountService.validateUsername(_username.text.trim());
      _error = null;
      _testersOnly = null;
    });
    if (_nameError != null || _usernameError != null) return;
    setState(() => _saving = true);
    try {
      await AccountService().createAccount(
        uid: widget.user.uid,
        name: _name.text.trim(),
        username: _username.text.trim(),
        email: widget.user.email ?? '',
      );
      // AuthGate opens the app once the profile exists.
    } on UsernameTakenException {
      if (mounted) setState(() => _usernameError = 'This username is already taken.');
    } on NotATesterException catch (e) {
      if (mounted) {
        setState(() => _testersOnly = TestersOnly(
              email: widget.user.email ?? 'the same email',
              signUp: e.signUp,
            ));
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save your profile. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const MainLogoWidget(size: 26),
        centerTitle: false,
        actions: [
          TextButton(
            onPressed: _saving ? null : () => AuthService().signOut(),
            child: const Text('Sign out'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('One last step', style: AppText.display(size: 28)),
                const SizedBox(height: 8),
                Text(
                  'Choose the name people will see on MarzNet.',
                  style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 24),
                LabelledField(
                  label: 'Name',
                  controller: _name,
                  errorText: _nameError,
                  enabled: !_saving,
                  textCapitalization: TextCapitalization.words,
                ),
                const SizedBox(height: 14),
                LabelledField(
                  label: 'Username',
                  controller: _username,
                  errorText: _usernameError,
                  helperText: 'Up to 20 letters, numbers, underscores and full stops.',
                  enabled: !_saving,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                ),
                if (_testersOnly case final note?) ...[const SizedBox(height: 16), note],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!, style: TextStyle(fontSize: 15, color: scheme.error)),
                ],
                const SizedBox(height: 24),
                const AgreeLine(),
                const SizedBox(height: 16),
                PrimaryButton(label: 'Continue', busy: _saving, onPressed: _save),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
