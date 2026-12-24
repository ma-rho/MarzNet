import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:myapp/services/server.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Tells the server that the app was opened, so it can warn someone when their
/// account is used on a device it has not seen before.
abstract final class DeviceService {
  static Future<void> appOpened() async {
    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      _ => null,
    };
    // A browser has nowhere lasting to keep the ID.
    if (kIsWeb || platform == null) return;
    try {
      await Server.registerDevice(await _id(), platform);
    } catch (e) {
      // It runs again the next time the app opens.
      debugPrint('Could not tell the server about this device: $e');
    }
  }

  /// A random ID for this copy of the app. It says nothing about the phone,
  /// and goes when the app is removed.
  static Future<String> _id() async {
    final folder = await getApplicationSupportDirectory();
    final file = File(path.join(folder.path, 'device_id'));
    if (await file.exists()) {
      final id = (await file.readAsString()).trim();
      if (Uuid.isValidUUID(fromString: id)) return id;
    }
    final id = const Uuid().v4();
    await file.create(recursive: true);
    await file.writeAsString(id, flush: true);
    return id;
  }
}
