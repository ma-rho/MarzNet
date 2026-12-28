import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:myapp/app/theme.dart';
import 'package:myapp/shop/live_delivery.dart';

/// Whether this copy of the app was built with a Google Maps key. The run
/// files set it. Without one, buyers see the distance and time in words.
const canShowMap = bool.fromEnvironment('MAPS') && !kIsWeb;

/// A coral marker that glides to each new position, and where it is going.
class DeliveryMap extends StatefulWidget {
  const DeliveryMap({super.key, required this.position, required this.live, required this.open});

  static Widget build(LivePosition position, {required bool live, required bool open}) =>
      DeliveryMap(position: position, live: live, open: open);

  final LivePosition position;
  final bool live;

  /// On a page of its own, where people can move it.
  final bool open;

  @override
  State<DeliveryMap> createState() => _DeliveryMapState();
}

class _DeliveryMapState extends State<DeliveryMap> {
  static const _steps = 20;

  GoogleMapController? _map;
  BitmapDescriptor? _marker;
  Timer? _glide;
  late LatLng _shown = _here;

  LatLng get _here => LatLng(widget.position.latitude, widget.position.longitude);
  LatLng get _door => LatLng(widget.position.toLatitude, widget.position.toLongitude);

  @override
  void initState() {
    super.initState();
    _draw();
  }

  @override
  void didUpdateWidget(DeliveryMap old) {
    super.didUpdateWidget(old);
    if (old.position.latitude == widget.position.latitude &&
        old.position.longitude == widget.position.longitude) {
      return;
    }
    final from = _shown;
    final to = _here;
    var step = 0;
    _glide?.cancel();
    _glide = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      step++;
      final part = Curves.easeInOut.transform(step / _steps);
      setState(() {
        _shown = LatLng(
          from.latitude + (to.latitude - from.latitude) * part,
          from.longitude + (to.longitude - from.longitude) * part,
        );
      });
      if (step == _steps) {
        timer.cancel();
        // On its own page, people choose what they look at.
        if (!widget.open) _fit();
      }
    });
  }

  @override
  void dispose() {
    _glide?.cancel();
    _map?.dispose();
    super.dispose();
  }

  Future<void> _fit() async {
    try {
      await _map?.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(
              math.min(_here.latitude, _door.latitude),
              math.min(_here.longitude, _door.longitude),
            ),
            northeast: LatLng(
              math.max(_here.latitude, _door.latitude),
              math.max(_here.longitude, _door.longitude),
            ),
          ),
          56,
        ),
      );
    } catch (e) {
      debugPrint('Could not move the map: $e');
    }
  }

  /// The crater from MarzNet's logo, in a white ring.
  Future<void> _draw() async {
    const size = 132.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const middle = Offset(size / 2, size / 2);
    canvas
      ..drawCircle(middle, size / 2, Paint()..color = Colors.white)
      ..drawCircle(middle, size / 2 - 12, Paint()..color = AppColors.coral);
    final crater = Paint()..color = AppColors.crater;
    canvas
      ..drawCircle(const Offset(52, 54), 15, crater)
      ..drawCircle(const Offset(84, 72), 10, crater)
      ..drawCircle(const Offset(58, 88), 7, crater);
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.toInt(), size.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    picture.dispose();
    image.dispose();
    if (bytes == null || !mounted) return;
    setState(() => _marker = BitmapDescriptor.bytes(bytes.buffer.asUint8List(), width: 44));
  }

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          Semantics(
            label: 'Map of your delivery, ${widget.position.distance.toLowerCase()}',
            child: GoogleMap(
              initialCameraPosition: CameraPosition(target: _here, zoom: 13),
              onMapCreated: (map) {
                _map = map;
                unawaited(_fit());
              },
              markers: {
                Marker(
                  markerId: const MarkerId('door'),
                  position: _door,
                  infoWindow: const InfoWindow(title: 'Your address'),
                ),
                if (_marker case final marker?)
                  Marker(
                    markerId: const MarkerId('delivery'),
                    position: _shown,
                    icon: marker,
                    anchor: const Offset(0.5, 0.5),
                    alpha: widget.live ? 1 : 0.5,
                    zIndexInt: 1,
                  ),
              },
              scrollGesturesEnabled: widget.open,
              zoomGesturesEnabled: widget.open,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: false,
              zoomControlsEnabled: false,
              mapToolbarEnabled: false,
              myLocationButtonEnabled: false,
            ),
          ),
          if (widget.open)
            PositionedDirectional(
              end: 16,
              bottom: 16,
              child: FloatingActionButton.small(
                onPressed: _fit,
                tooltip: 'Show the delivery',
                child: const Icon(Icons.center_focus_strong),
              ),
            ),
        ],
      );
}
