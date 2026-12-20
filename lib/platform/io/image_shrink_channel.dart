// coverage:ignore-file
// Thin wiring: one platform-channel call; ImageShrink.kt does the work and
// size_cap.dart (tested) decides what to do with the answer.
import 'package:flutter/services.dart';

const _channel = MethodChannel('kartka/image_shrink');

/// Re-encodes an image on Android (decode, JPEG, downscale until it fits
/// [maxBytes]) off the main thread; `null` when it is not a decodable image
/// or nothing fitted.
Future<Uint8List?> shrinkImageNative(Uint8List bytes, int maxBytes) => _channel
    .invokeMethod<Uint8List>('shrink', {'bytes': bytes, 'maxBytes': maxBytes});
