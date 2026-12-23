import 'package:flutter/material.dart';
import 'package:myapp/services/photos.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/services/feed.dart';
import 'package:myapp/services/media_upload_service.dart';
import 'package:firebase_auth/firebase_auth.dart';

class PostPage extends StatefulWidget {
  const PostPage({Key? key}) : super(key: key);

  @override
  _PostPageState createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> {
  String _selectedPostType = 'Main Post';
  final ImagePicker _picker = ImagePicker();
  XFile? _imageFile;
  Uint8List? _imageBytes;
  PlatformFile? _musicFile;
  bool _isPosting = false;

  final TextEditingController _captionController = TextEditingController();
  final TextEditingController _musicTitleController = TextEditingController();
  final TextEditingController _musicArtistController = TextEditingController();
  final TextEditingController _productNameController = TextEditingController();
  final TextEditingController _productDescriptionController = TextEditingController();
  final TextEditingController _productPriceController = TextEditingController();
  String _selectedCurrency = 'GBP';

  void _showImageSourceSheet() {
    showModalBottomSheet(
      context: context,
      builder: (BuildContext context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: const Text('Choose from Gallery'),
                onTap: () {
                  _pickImage(ImageSource.gallery);
                  Navigator.pop(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.camera_alt),
                title: const Text('Take a Photo'),
                onTap: () {
                  _pickImage(ImageSource.camera);
                  Navigator.pop(context);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _pickImage(ImageSource source) async {
    final XFile? image = await _picker.pickImage(source: source);
    if (image != null) {
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      setState(() {
        _imageFile = image;
        _imageBytes = bytes;
      });
    }
  }

  void _selectMusicFile() async {
    final result = await FilePicker.platform.pickFiles(
      // allowedExtensions is only valid with FileType.custom.
      type: FileType.custom,
      allowedExtensions: ['mp3', 'wav'],
      withData: true,
    );
    if (result != null) {
      setState(() {
        _musicFile = result.files.first;
      });
    }
  }

  Future<void> _createPost() async {
    if (FirebaseAuth.instance.currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be logged in to post.')),
      );
      return;
    }

    setState(() {
      _isPosting = true;
    });

    Map<String, dynamic> postData = {};

    try {
      final price = double.tryParse(_productPriceController.text.trim().replaceAll(',', '.'));
      if (_selectedPostType == 'Product' && (price == null || !price.isFinite || price <= 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a price above zero, like 12.50.')),
        );
        return;
      }
      final isMusic = _selectedPostType == 'Music';
      final fileName = isMusic ? _musicFile?.name : _imageFile?.name;
      final bytes = isMusic ? _musicFile?.bytes : _imageBytes;
      if (fileName == null || bytes == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please choose a file first.')),
        );
        return;
      }

      final mediaUrl = await MediaUploadService().upload(
        uid: FirebaseAuth.instance.currentUser!.uid,
        fileName: fileName,
        bytes: bytes,
      );

      switch (_selectedPostType) {
        case 'Story':
          postData = {
            'type': 'story',
            'mediaUrl': mediaUrl,
            'caption': _captionController.text,
            'timestamp': FieldValue.serverTimestamp(),
            'authorId': FirebaseAuth.instance.currentUser!.uid,
            'likes': [], // Initialize with an empty array
            'commentCount': 0, // Initialize with 0
          };
          break;
        case 'Main Post':
          postData = {
            'type': 'main_post',
            'mediaUrl': mediaUrl,
            'caption': _captionController.text,
            'timestamp': FieldValue.serverTimestamp(),
            'authorId': FirebaseAuth.instance.currentUser!.uid,
            'likes': [], // Initialize with an empty array
            'commentCount': 0, // Initialize with 0
          };
          break;
        case 'Music':
          postData = {
            'type': 'music',
            'musicUrl': mediaUrl,
            'title': _musicTitleController.text,
            'artist': _musicArtistController.text,
            'caption': _captionController.text,
            'timestamp': FieldValue.serverTimestamp(),
            'authorId': FirebaseAuth.instance.currentUser!.uid,
            'likes': [], // Initialize with an empty array
            'commentCount': 0, // Initialize with 0
          };
          break;
        case 'Product':
          postData = {
            'type': 'product',
            'productImageUrl': mediaUrl,
            'productName': _productNameController.text,
            'description': _productDescriptionController.text,
            'price': (price! * 100).roundToDouble() / 100,
            'currency': _selectedCurrency,
            'timestamp': FieldValue.serverTimestamp(),
            'authorId': FirebaseAuth.instance.currentUser!.uid,
            'likes': [], // Initialize with an empty array
            'commentCount': 0, // Initialize with 0
          };
          break;
      }
      
      try {
        await FirebaseFirestore.instance.collection('posts').add(postData);
      } catch (_) {
        // Nothing shows this file, so do not keep paying for it.
        await MediaUploadService().deleteFiles([mediaUrl]);
        rethrow;
      }
      postAdded.value++;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Post created successfully!')),
      );
      _clearFields();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is PhotoException ? '$e' : 'Your post could not be shared. Please try again.',
          ),
        ),
      );
    } finally {
      setState(() {
        _isPosting = false;
      });
    }
  }

  void _clearFields() {
    _captionController.clear();
    _musicTitleController.clear();
    _musicArtistController.clear();
    _productNameController.clear();
    _productDescriptionController.clear();
    _productPriceController.clear();
    setState(() {
      _imageFile = null;
      _imageBytes = null;
      _musicFile = null;
      _selectedPostType = 'Main Post';
    });
  }

  Widget _buildPostTypeContent() {
    switch (_selectedPostType) {
      case 'Story':
        return _buildStoryPostContent();
      case 'Main Post':
        return _buildMainPostContent();
      case 'Music':
        return _buildMusicPostContent();
      case 'Product':
        return _buildProductPostContent();
      default:
        return Container();
    }
  }

  Widget _buildStoryPostContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: _showImageSourceSheet,
          child: Container(
            height: 200,
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: _imageBytes == null
                ? const Center(child: Text('Tap to select image/video'))
                : Image.memory(_imageBytes!, fit: BoxFit.cover, cacheWidth: 1200),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _captionController,
          decoration: const InputDecoration(
            hintText: 'Add a caption to your story...',
            border: OutlineInputBorder(),
          ),
          maxLines: 3,
        ),
      ],
    );
  }

  Widget _buildMainPostContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: _showImageSourceSheet,
          child: Container(
            height: 200,
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: _imageBytes == null
                ? const Center(child: Text('Tap to select image/video'))
                : Image.memory(_imageBytes!, fit: BoxFit.cover, cacheWidth: 1200),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _captionController,
          decoration: const InputDecoration(
            hintText: 'Write a caption...',
            border: OutlineInputBorder(),
          ),
          maxLines: 5,
        ),
      ],
    );
  }

  Widget _buildMusicPostContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: _selectMusicFile,
          child: Container(
            height: 50,
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: Center(child: Text(_musicFile?.name ?? 'Tap to select music file')),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _musicTitleController,
          decoration: const InputDecoration(
            hintText: 'Music Title',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _musicArtistController,
          decoration: const InputDecoration(
            hintText: 'Artist Name',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _captionController,
          decoration: const InputDecoration(
            hintText: 'Add a caption...',
            border: OutlineInputBorder(),
          ),
          maxLines: 3,
        ),
      ],
    );
  }

  Widget _buildProductPostContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: _showImageSourceSheet,
          child: Container(
            height: 200,
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: _imageBytes == null
                ? const Center(child: Text('Tap to select product image'))
                : Image.memory(_imageBytes!, fit: BoxFit.cover, cacheWidth: 1200),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _productNameController,
          decoration: const InputDecoration(
            hintText: 'Product Name',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _productDescriptionController,
          decoration: const InputDecoration(
            hintText: 'Product Description',
            border: OutlineInputBorder(),
          ),
          maxLines: 5,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _productPriceController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  hintText: 'Price',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 1,
              child: DropdownButtonFormField<String>(
                value: _selectedCurrency,
                items: ['GBP', 'EUR', 'USD', 'CAD', 'AUD', 'JPY']
                    .map((String currency) {
                  return DropdownMenuItem<String>(
                    value: currency,
                    child: Text(currency),
                  );
                }).toList(),
                onChanged: (String? newValue) {
                  if (newValue != null) {
                    setState(() {
                      _selectedCurrency = newValue;
                    });
                  }
                },
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Post'),
        automaticallyImplyLeading: false,
        actions: [
          _isPosting
              ? const CircularProgressIndicator()
              : TextButton(
                  onPressed: _createPost,
                  child: const Text('Share'),
                ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: ListView(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Expanded(child: _buildPostTypeButton('Story')),
                const SizedBox(width: 8),
                Expanded(child: _buildPostTypeButton('Main Post')),
                const SizedBox(width: 8),
                Expanded(child: _buildPostTypeButton('Music')),
                const SizedBox(width: 8),
                Expanded(child: _buildPostTypeButton('Product')),
              ],
            ),
            const SizedBox(height: 24),
            _buildPostTypeContent(),
          ],
        ),
      ),
    );
  }

  Widget _buildPostTypeButton(String postType) {
    return ElevatedButton(
      onPressed: () {
        setState(() {
          _selectedPostType = postType;
        });
      },
      style: ElevatedButton.styleFrom(
        backgroundColor: _selectedPostType == postType ? null : Theme.of(context).colorScheme.surfaceContainer,
        foregroundColor: _selectedPostType == postType ? null : Theme.of(context).colorScheme.onSurface,
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      child: Text(postType, textAlign: TextAlign.center),
    );
  }
}