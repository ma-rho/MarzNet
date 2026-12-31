// This is the new page for editing the user's profile information.
import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:typed_data';
import 'package:myapp/services/account_service.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:myapp/services/people.dart';
import 'package:myapp/widgets/orbit.dart';

class EditProfilePage extends StatefulWidget {
  const EditProfilePage({super.key});

  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends State<EditProfilePage> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _bioController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  String? _profilePicUrl;
  String _savedUsername = '';
  XFile? _profileImageFile;
  Uint8List? _profileImageBytes;
  bool _isLoading = false;
  // Saving before this would wipe what is already there.
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadUserData();
  }

  Future<void> _loadUserData() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      final userData = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      if (userData.exists) {
        final data = userData.data() as Map<String, dynamic>;
        _nameController.text = data['name'] ?? '';
        _savedUsername = data['username'] ?? '';
        _usernameController.text = _savedUsername;
        _bioController.text = data['bio'] is String ? data['bio'] as String : '';
        if (!mounted) return;
        setState(() {
          _loaded = true;
          _profilePicUrl = data['profilePicUrl'];
        });
      }
    }
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery);

    if (pickedFile != null) {
      final bytes = await pickedFile.readAsBytes();
      if (!mounted) return;
      setState(() {
        _profileImageFile = pickedFile;
        _profileImageBytes = bytes;
      });
    }
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isLoading = true;
    });

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() {
        _isLoading = false;
      });
      return;
    }

    try {
      String newProfilePicUrl = _profilePicUrl ?? '';
      if (_profileImageFile != null && _profileImageBytes != null) {
        newProfilePicUrl = await MediaUploadService().uploadPhoto(
          uid: user.uid,
          fileName: _profileImageFile!.name,
          bytes: _profileImageBytes!,
          size: PhotoSize.profile,
        );
      }

      await AccountService().updateProfile(
        uid: user.uid,
        name: _nameController.text.trim(),
        username: _usernameController.text.trim(),
        profilePicUrl: newProfilePicUrl,
        bio: _bioController.text.trim(),
      );
      People.instance.forget(user.uid);
      if (newProfilePicUrl != _profilePicUrl) {
        await MediaUploadService().deleteFiles([_profilePicUrl]);
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile updated successfully!')),
      );
      Navigator.of(context).pop();
    } on UsernameTakenException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This username is already taken.')),
      );
    } catch (e) {
      if (!mounted) return;
      debugPrint('Could not save the profile: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Your profile could not be saved. Please try again.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _usernameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit Profile'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            Navigator.of(context).pop();
          },
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              GestureDetector(
                onTap: _pickImage,
                child: CircleAvatar(
                  radius: 60,
                  backgroundImage: _profileImageBytes != null
                      ? MemoryImage(_profileImageBytes!) as ImageProvider<Object>?
                      : (_profilePicUrl != null && _profilePicUrl!.isNotEmpty
                          ? networkPhoto(_profilePicUrl!, width: 360)
                          : null),
                  child: _profileImageFile == null && (_profilePicUrl == null || _profilePicUrl!.isEmpty)
                      ? const Icon(Icons.person, size: 60)
                      : null,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _pickImage,
                child: const Text('Change Profile Picture'),
              ),
              const SizedBox(height: 24),
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  border: OutlineInputBorder(),
                ),
                validator: AccountService.validateName,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _usernameController,
                decoration: const InputDecoration(
                  labelText: 'Username',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Please enter a username';
                  }
                  // An unchanged older username stays valid.
                  if (value.trim() == _savedUsername) {
                    return null;
                  }
                  return AccountService.validateUsername(value.trim());
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _bioController,
                minLines: 2,
                maxLines: 5,
                maxLength: AccountService.bioLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Bio',
                  hintText: 'What you make, share or sell',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
                validator: AccountService.validateBio,
              ),
              const SizedBox(height: 16),
              _isLoading
                  ? const OrbitLoader(size: 48)
                  : ElevatedButton(
                      onPressed: _loaded ? _saveProfile : null,
                      child: const Text('Save Changes'),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}
