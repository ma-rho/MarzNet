import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geocoding/geocoding.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_polyline_points/flutter_polyline_points.dart';

// Import other pages for navigation
import 'package:myapp/pages/home_page.dart';
import 'package:myapp/pages/search_page.dart';
import 'package:myapp/pages/post_page.dart';
import 'package:myapp/pages/profile_page.dart';
import 'package:myapp/pages/delivery_page.dart';

const String googleApiKey = String.fromEnvironment('MAPS_API_KEY');

class CarPage extends StatefulWidget {
  const CarPage({super.key});

  @override
  State<CarPage> createState() => _CarPageState();
}

class _CarPageState extends State<CarPage> {
  // General State
  int _selectedIndex = 3; // Set 'Car' as the initial selected index
  bool _isRideMode = false; // Controls whether to show the map or the initial selection screen

  // Map and Ride State
  GoogleMapController? _mapController;
  final TextEditingController _destinationController = TextEditingController();
  final TextEditingController _pickupController = TextEditingController();
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final PolylinePoints _polylinePoints = PolylinePoints(apiKey: googleApiKey);

  LatLng? _currentPosition;
  LatLng? _destination;
  Set<Marker> _markers = {};
  Set<Polyline> _polylines = {};
  String _rideStatus = 'Searching for ride...';
  bool _isRideRequested = false;
  String _selectedCarType = 'X';
  double _ridePrice = 0.0;

  // Simulated driver data
  final LatLng _driverLocation = const LatLng(34.052235, -118.243683); // Los Angeles

  @override
  void initState() {
    super.initState();
    _handleLocationPermission();
  }

  Future<void> _handleLocationPermission() async {
    var status = await Permission.location.request();
    if (status.isGranted) {
      _getCurrentLocation();
    } else if (status.isDenied) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Location permission is required to use the map.')));
    } else if (status.isPermanentlyDenied) {
      openAppSettings();
    }
  }

  void _onItemTapped(int index) {
    if (_selectedIndex == index) return;

    setState(() {
      _selectedIndex = index;
    });

    switch (index) {
      case 0: Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const HomePage())); break;
      case 1: Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const SearchPage())); break;
      case 2: Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const PostPage())); break;
      case 3: break; // Already on Car page
      case 4: 
        if (FirebaseAuth.instance.currentUser != null) {
          Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => ProfilePage()));
        }
        break;
    }
  }

  Future<void> _getCurrentLocation() async {
    try {
      Position position = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
      setState(() {
        _currentPosition = LatLng(position.latitude, position.longitude);
        _markers.add(Marker(markerId: const MarkerId('current_location'), position: _currentPosition!, infoWindow: const InfoWindow(title: 'Your Location')));
      });
      _mapController?.animateCamera(CameraUpdate.newLatLngZoom(_currentPosition!, 15));
      _pickupController.text = 'Your Current Location';
    } catch (e) {
      print('Error getting location: $e');
    }
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;
    if (_currentPosition != null) {
      _mapController?.animateCamera(CameraUpdate.newLatLngZoom(_currentPosition!, 15));
    }
  }

  void _showDestinationPicker() {
    showModalBottomSheet(
      context: context, isScrollControlled: true, builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: TextField(
                controller: _destinationController, autofocus: true, decoration: const InputDecoration(labelText: 'Enter destination', border: OutlineInputBorder()),
                onSubmitted: (value) { Navigator.pop(context); _getDirections(); },
              ),
            ),
          ],
        ),
      ),
    );
  }
  


  Future<void> _getDirections() async {
    if (_currentPosition == null || _destinationController.text.isEmpty) return;

    try {
      List<Location> locations = await locationFromAddress(_destinationController.text);

      if (locations.isNotEmpty) {
        final location = locations.first;
        final destinationLatLng = LatLng(location.latitude, location.longitude);
        setState(() {
          _destination = destinationLatLng;
          _markers = { Marker(markerId: const MarkerId('current_location'), position: _currentPosition!, infoWindow: const InfoWindow(title: 'Your Location')), Marker(markerId: const MarkerId('destination'), position: _destination!, infoWindow: const InfoWindow(title: 'Destination')) };
        });

        PolylineResult result = await _polylinePoints.getRouteBetweenCoordinates(
          request: PolylineRequest(
            origin: PointLatLng(_currentPosition!.latitude, _currentPosition!.longitude),
            destination: PointLatLng(_destination!.latitude, _destination!.longitude),
            mode: TravelMode.driving
          )
        );

        if (result.points.isNotEmpty) {
          List<LatLng> polylineCoordinates = [];
          result.points.forEach((PointLatLng point) {
            polylineCoordinates.add(LatLng(point.latitude, point.longitude));
          });

          setState(() {
            _polylines.add(Polyline(
              polylineId: const PolylineId('ride_route'),
              color: Colors.blue,
              width: 5,
              points: polylineCoordinates,
            ));
          });
        }

       
      }
    } catch (e) {
      print('Error getting directions: $e');
    }
  }

  Future<void> _requestRide() async {
    if (_currentPosition == null || _destination == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please select a pickup and destination.')));
      return;
    }

    setState(() { _isRideRequested = true; _rideStatus = 'Finding a driver...'; _ridePrice = _calculatePrice(); });

    if (_auth.currentUser != null) {
      await _firestore.collection('ride_requests').add({ 'userId': _auth.currentUser!.uid, 'pickupLocation': GeoPoint(_currentPosition!.latitude, _currentPosition!.longitude), 'destination': GeoPoint(_destination!.latitude, _destination!.longitude), 'carType': _selectedCarType, 'timestamp': FieldValue.serverTimestamp(), 'status': 'pending' });
    }

    await Future.delayed(const Duration(seconds: 3));
    setState(() { _rideStatus = 'Driver found! Arriving in 2 mins.'; });
    _animateDriverToPickup();
  }

  double _calculatePrice() {
    if (_currentPosition == null || _destination == null) return 0.0;
    final distance = Geolocator.distanceBetween(_currentPosition!.latitude, _currentPosition!.longitude, _destination!.latitude, _destination!.longitude);
    double baseFare = 5.0, perKmRate = 1.2, priceMultiplier = 1.0;

    switch (_selectedCarType) {
      case 'XL': priceMultiplier = 1.5; break;
      case 'XXL': priceMultiplier = 2.0; break;
      case 'Delivery': priceMultiplier = 1.3; break;
      case 'Share': priceMultiplier = 0.8; break;
    }
    return (baseFare + (distance / 1000) * perKmRate) * priceMultiplier;
  }

  void _animateDriverToPickup() {
    _markers.add(Marker(markerId: const MarkerId('driver_marker'), position: _driverLocation, icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure), infoWindow: const InfoWindow(title: 'Your Driver')));
    final List<LatLng> path = [];
    final double latStep = (_currentPosition!.latitude - _driverLocation.latitude) / 100;
    final double lngStep = (_currentPosition!.longitude - _driverLocation.longitude) / 100;

    for (int i = 0; i <= 100; i++) { path.add(LatLng(_driverLocation.latitude + latStep * i, _driverLocation.longitude + lngStep * i)); }

    int step = 0;
    Future.doWhile(() async {
      if (step >= path.length) return false;
      setState(() {
        _markers.removeWhere((m) => m.markerId.value == 'driver_marker');
        _markers.add(Marker(markerId: const MarkerId('driver_marker'), position: path[step], icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure), infoWindow: const InfoWindow(title: 'Your Driver')));
      });
      step++;
      await Future.delayed(const Duration(milliseconds: 100));
      return true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _isRideMode 
          ? AppBar(leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => setState(() => _isRideMode = false)), title: const Text('Request a Ride')) 
          : null,
      body: _isRideMode ? _buildMapInterface() : _buildSelectionScreen(),
      bottomNavigationBar: BottomNavigationBar(currentIndex: _selectedIndex, selectedItemColor: Colors.teal, unselectedItemColor: Colors.grey, showSelectedLabels: false, showUnselectedLabels: false, onTap: _onItemTapped, type: BottomNavigationBarType.fixed, items: const [BottomNavigationBarItem(icon: Icon(Icons.home), label: "Home"), BottomNavigationBarItem(icon: Icon(Icons.search), label: "Search"), BottomNavigationBarItem(icon: Icon(Icons.add_box_outlined), label: "Post"), BottomNavigationBarItem(icon: Icon(Icons.directions_car), label: "Car"), BottomNavigationBarItem(icon: Icon(Icons.person), label: "Profile")]),
    );
  }

  Widget _buildSelectionScreen() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Marketplace', style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
            const SizedBox(height: 32),
            _buildServiceCard(
              title: 'Get a ride',
              icon: Icons.directions_car,
              onTap: () => setState(() => _isRideMode = true),
            ),
            const SizedBox(height: 16),
            _buildServiceCard(
              title: 'Order food',
              icon: Icons.fastfood,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (context) => const DeliveryPage())),
            ),
            const SizedBox(height: 32),
            const Text('Go again', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            _buildRecentTrip(title: 'Work', address: '123 Main St, Anytown, USA'),
            const Divider(height: 24, thickness: 1),
            _buildRecentTrip(title: 'Home', address: '456 Oak Ave, Anytown, USA'),
          ],
        ),
      ),
    );
  }

  Widget _buildServiceCard({required String title, required IconData icon, required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(24.0),
        decoration: BoxDecoration(color: Colors.grey[200], borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            Icon(icon, size: 40), const SizedBox(width: 24),
            Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            const Spacer(),
            const Icon(Icons.arrow_forward_ios),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentTrip({required String title, required String address}) {
    return InkWell(
      onTap: () { /* TODO: Implement recent trip functionality */ },
      child: Row(
        children: [
          Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.grey[300], shape: BoxShape.circle), child: const Icon(Icons.location_on, color: Colors.black)),
          const SizedBox(width: 16),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)), const SizedBox(height: 4), Text(address, style: const TextStyle(color: Colors.grey))]),
        ],
      ),
    );
  }

  Widget _buildMapInterface() {
    return Stack(
      children: [
        GoogleMap(
          onMapCreated: _onMapCreated, initialCameraPosition: _currentPosition == null ? const CameraPosition(target: LatLng(34.0522, -118.2437), zoom: 12) : CameraPosition(target: _currentPosition!, zoom: 15), markers: _markers, polylines: _polylines, myLocationEnabled: true, myLocationButtonEnabled: true, zoomControlsEnabled: false),
        if (_currentPosition == null) const Center(child: CircularProgressIndicator()),
        Positioned(bottom: 0, left: 0, right: 0, child: AnimatedContainer(duration: const Duration(milliseconds: 300), curve: Curves.easeInOut, padding: const EdgeInsets.all(16.0), decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(20)), boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 10, spreadRadius: 5)]), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Where to?', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          TextField(controller: _pickupController, decoration: const InputDecoration(labelText: 'Pickup', prefixIcon: Icon(Icons.my_location), border: OutlineInputBorder())),
          const SizedBox(height: 8),
          GestureDetector(onTap: _showDestinationPicker, child: AbsorbPointer(child: TextField(controller: _destinationController, decoration: const InputDecoration(labelText: 'Destination', prefixIcon: Icon(Icons.location_on), border: OutlineInputBorder())))),
          const SizedBox(height: 16),
          _buildCarOptions(),
          const SizedBox(height: 16),
          ElevatedButton(onPressed: _isRideRequested ? null : _requestRide, style: ElevatedButton.styleFrom(backgroundColor: Colors.black, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 16)), child: Text(_isRideRequested ? _rideStatus : 'Request $_selectedCarType')),
        ]))),
      ],
    );
  }

  Widget _buildCarOptions() {
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [ _buildCarOption('X', Icons.directions_car), _buildCarOption('XL', Icons.directions_car_filled), _buildCarOption('XXL', Icons.airport_shuttle), _buildCarOption('Delivery', Icons.local_shipping), _buildCarOption('Share', Icons.people) ]));
  }

  Widget _buildCarOption(String type, IconData icon) {
    final bool isSelected = _selectedCarType == type;
    return GestureDetector(onTap: () => setState(() => _selectedCarType = type), child: Container(margin: const EdgeInsets.symmetric(horizontal: 8), padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: isSelected ? Colors.blue.withOpacity(0.2) : Colors.transparent, borderRadius: BorderRadius.circular(8), border: Border.all(color: isSelected ? Colors.blue : Colors.grey[300]!)), child: Column(children: [Icon(icon, size: 32), const SizedBox(height: 4), Text(type, style: const TextStyle(fontWeight: FontWeight.bold))])) );
  }
}
