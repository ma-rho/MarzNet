import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/auth_service.dart';

/// Finishes an account that has a sign-in but no MarzNet profile yet.
class CompleteProfilePage extends StatefulWidget {
  const CompleteProfilePage({super.key, required this.user});

  final User user;

  @override
  State<CompleteProfilePage> createState() => _CompleteProfilePageState();
}

class _CompleteProfilePageState extends State<CompleteProfilePage> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.user.displayName ?? '');
  final _username = TextEditingController();
  final _age = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _age.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AccountService().createAccount(
        uid: widget.user.uid,
        name: _name.text.trim(),
        username: _username.text.trim(),
        age: int.parse(_age.text.trim()),
        email: widget.user.email ?? '',
      );
      // AuthGate opens the app once the profile exists.
    } on UsernameTakenException {
      if (mounted) setState(() => _error = 'This username is already taken.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save your profile. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Finish your profile'),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => AuthService().signOut(),
            child: const Text('Sign out'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: AccountService.validateName,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _username,
                decoration: const InputDecoration(labelText: 'Username'),
                autocorrect: false,
                validator: (value) =>
                    AccountService.validateUsername((value ?? '').trim()),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _age,
                decoration: const InputDecoration(
                  labelText: 'Age',
                  helperText: 'Only you can see this.',
                ),
                keyboardType: TextInputType.number,
                validator: AccountService.validateAge,
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!, style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving...' : 'Continue'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
