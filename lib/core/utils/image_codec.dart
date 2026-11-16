import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../config/app_constants.dart';

/// Pure helpers for preparing images for the OCR Edge Function.
///
/// Why downscale before upload: Gemini/OpenRouter charge per image token, and
/// receipts past ~1600px add cost without measurably improving extraction.
///
/// Why off-isolate: `img.decodeImage`/`copyResize`/`encodeJpg` are pure-Dart
/// synchronous CPU work — running them on the main isolate blocks the UI for
/// 800-1500ms per receipt, which delays the scanning animation by several
/// frames. We dispatch through `compute` so the main thread stays free to
/// paint the loading overlay the instant the user taps Scan. On Flutter Web,
/// `compute` falls back to running synchronously on the main thread because
/// `dart:isolate` is unavailable — acceptable trade-off; the UI briefly
/// stutters but scanning still works.
class ImageCodec {
  const ImageCodec._();

  /// Decodes [bytes], rescales so the long edge ≤ [AppConstants.ocrMaxImageEdgePx],
  /// re-encodes as JPEG q85, and returns the encoded bytes.
  static Future<Uint8List> downscaleToJpeg(Uint8List bytes) {
    return compute(_downscaleToJpegSync, bytes);
  }
}

/// Top-level so it can be sent to a background isolate without capturing
/// closure state from the caller.
Uint8List _downscaleToJpegSync(Uint8List bytes) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    // `package:image` sometimes throws RangeError/ArgumentError on truncated
    // files instead of returning null. Normalize both paths to one failure
    // type so the caller can show a clean "unsupported photo" message.
    throw const FormatException('Unsupported or corrupt image bytes');
  }
  if (decoded == null) {
    throw const FormatException('Unsupported or corrupt image bytes');
  }
  final longEdge = decoded.width > decoded.height
      ? decoded.width
      : decoded.height;
  final resized = longEdge <= AppConstants.ocrMaxImageEdgePx
      ? decoded
      : img.copyResize(
          decoded,
          width: decoded.width >= decoded.height
              ? AppConstants.ocrMaxImageEdgePx
              : null,
          height: decoded.height > decoded.width
              ? AppConstants.ocrMaxImageEdgePx
              : null,
          interpolation: img.Interpolation.average,
        );
  return img.encodeJpg(resized, quality: 85);
}
