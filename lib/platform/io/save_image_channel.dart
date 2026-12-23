// coverage:ignore-file
// Thin wiring: one platform-channel call; SaveImage.kt does the work.
import 'package:flutter/services.dart';

const _channel = MethodChannel('kartka/save_image');

/// Puts [bytes] into the gallery as [name]; answers the folder.
Future<String> saveImageFile(String name, String mime, Uint8List bytes) async =>
    (await _channel.invokeMethod<String>('save', {
      'name': name,
      'mime': mime,
      'bytes': bytes,
    }))!;
