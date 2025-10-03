import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:io';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:myapp/pages/car_page.dart';
import 'package:myapp/pages/home_page.dart';
import 'package:myapp/pages/profile_page.dart';
import 'package:myapp/pages/search_page.dart';
import 'package:uuid/uuid.dart';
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
  PlatformFile? _musicFile;
  bool _isPosting = false;
  int _selectedIndex = 2;

  final TextEditingController _captionController = TextEditingController();
  final TextEditingController _musicTitleController = TextEditingController();
  final TextEditingController _musicArtistController = TextEditingController();
  final TextEditingController _productNameController = TextEditingController();
  final TextEditingController _productDescriptionController = TextEditingController();
  final TextEditingController _productPriceController = TextEditingController();
  String _selectedCurrency = 'USD';

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });

    switch (index) {
      case 0:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const HomePage()),
        );
        break;
      case 1:
      Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const SearchPage()),
        );
        break;
      case 2:
        break;
      case 3:
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const CarPage()),
        );
        break;
      case 4:
        final currentUser = FirebaseAuth.instance.currentUser;
        if (currentUser != null) {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => ProfilePage()),
          );
        } else {
          // Handle case where user is not logged in.
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('You must be logged in to view your profile.')),
          );
        }
        break;
    }
  }

  Future<String?> _uploadFileToFirebase(String filePath, String folderName, String fileExtension) async {
    try {
      final file = File(filePath);
      final storageRef = FirebaseStorage.instance.ref().child('$folderName/${const Uuid().v4()}.$fileExtension');
      final uploadTask = storageRef.putFile(file);
      final snapshot = await uploadTask.whenComplete(() {});
      return await snapshot.ref.getDownloadURL();
    } catch (e) {
      print("File upload failed: $e");
      return null;
    }
  }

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
      setState(() {
        _imageFile = image;
      });
    }
  }

  void _selectMusicFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.audio,
      allowedExtensions: ['mp3', 'wav'],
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

    String? mediaUrl;
    Map<String, dynamic> postData = {};

    try {
      if (_imageFile != null) {
        mediaUrl = await _uploadFileToFirebase(
          _imageFile!.path,
          'posts',
          _imageFile!.path.split('.').last,
        );
      } else if (_musicFile != null) {
        mediaUrl = await _uploadFileToFirebase(
          _musicFile!.path!,
          'music',
          _musicFile!.extension!,
        );
      }

      if (mediaUrl == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to upload media.')),
        );
        return;
      }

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
            'price': double.tryParse(_productPriceController.text) ?? 0.0,
            'currency': _selectedCurrency,
            'timestamp': FieldValue.serverTimestamp(),
            'authorId': FirebaseAuth.instance.currentUser!.uid,
            'likes': [], // Initialize with an empty array
            'commentCount': 0, // Initialize with 0
          };
          break;
      }
      
      await FirebaseFirestore.instance.collection('posts').add(postData);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Post created successfully!')),
      );
      _clearFields();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to create post: $e')),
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
            color: Colors.grey[300],
            child: _imageFile == null
                ? const Center(child: Text('Tap to select image/video'))
                : Image.file(File(_imageFile!.path), fit: BoxFit.cover),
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
            color: Colors.grey[300],
            child: _imageFile == null
                ? const Center(child: Text('Tap to select image/video'))
                : Image.file(File(_imageFile!.path), fit: BoxFit.cover),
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
            color: Colors.grey[300],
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
            color: Colors.grey[300],
            child: _imageFile == null
                ? const Center(child: Text('Tap to select product image'))
                : Image.file(File(_imageFile!.path), fit: BoxFit.cover),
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
                keyboardType: TextInputType.number,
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
                items: ['USD', 'EUR', 'GBP', 'CAD', 'AUD', 'JPY']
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
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _selectedIndex,
        selectedItemColor: Colors.teal,
        unselectedItemColor: Colors.grey,
        showSelectedLabels: false,
        showUnselectedLabels: false,
        onTap: _onItemTapped,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home), label: "Home"),
          BottomNavigationBarItem(icon: Icon(Icons.search), label: "Search"),
          BottomNavigationBarItem(icon: Icon(Icons.add_box_outlined), label: "Post"),
          BottomNavigationBarItem(icon: Icon(Icons.directions_car), label: "Car"),
          BottomNavigationBarItem(icon: Icon(Icons.person), label: "Profile"),
        ],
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
        backgroundColor: _selectedPostType == postType ? Colors.blue : Colors.grey,
      ),
      child: Text(postType, textAlign: TextAlign.center),
    );
  }
}