import 'dart:typed_data';

import 'package:myapp/web/wave_file.dart';

/// Stands in for the browser on phones and in tests.
abstract final class Browser {
  static Never _none() => throw UnsupportedError('Only browsers do this.');

  static void goTo(Uri page) => _none();
  static void saveFrom(Uri file) => _none();
  static void saveFile(Uint8List bytes, {required String name, required String type}) => _none();
  static Future<({int width, int height, Duration length})> videoShape(String url) async =>
      _none();
  static Future<List<Uint8List>> videoStills(
    String url,
    List<Duration> times, {
    int longSide = 1920,
    double quality = 0.92,
  }) async =>
      _none();
  static Future<SoundSamples> decodeSound(Uint8List bytes) async => _none();
  static Future<({Uint8List bytes, String extension})> shrinkPhoto(
    Uint8List bytes, {
    required int shortSide,
    required double quality,
    required bool seeThrough,
  }) async =>
      _none();
}
