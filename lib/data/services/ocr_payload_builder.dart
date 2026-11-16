import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/config/app_constants.dart';
import '../../core/utils/image_codec.dart';
import '../../domain/repositories/i_ocr_repository.dart';

typedef ImageEncoder = Future<Uint8List> Function(Uint8List bytes);

/// One ready-to-send OCR payload: base64 JPEGs plus the decoded byte total
/// used by the client-side size guard.
class OcrPayload {
  const OcrPayload({required this.images, required this.totalBytes});

  final List<String> images;
  final int totalBytes;
}

/// Raised before upload when the encoded images exceed the Edge Function's
/// `OCR_MAX_TOTAL_IMAGE_BYTES` limit. The service maps this to a 413 failure so
/// the existing "photos too large" UI fires without a wasted round-trip.
class OcrPayloadTooLargeException implements Exception {
  const OcrPayloadTooLargeException({
    required this.totalBytes,
    required this.maxBytes,
  });

  final int totalBytes;
  final int maxBytes;

  @override
  String toString() =>
      'OcrPayloadTooLargeException(total: $totalBytes, max: $maxBytes)';
}

/// Reads, downscales, and encodes receipt photos under a bounded worker pool.
///
/// At most [concurrency] full-resolution bitmaps are alive at any moment: each
/// worker loads one file, hands it to the encoder, drops the source bytes, and
/// moves to the next index. Results are kept in input order so the server sees
/// the photos in the order the user arranged them.
class OcrPayloadBuilder {
  OcrPayloadBuilder({
    this.concurrency = AppConstants.ocrEncodeConcurrency,
    this.maxTotalBytes = AppConstants.ocrMaxTotalImageBytes,
    ImageEncoder? encoder,
  }) : _encoder = encoder ?? ImageCodec.downscaleToJpeg;

  final int concurrency;
  final int maxTotalBytes;
  final ImageEncoder _encoder;

  Future<OcrPayload> build(List<ReceiptImageLoader> images) async {
    if (images.isEmpty) {
      return const OcrPayload(images: [], totalBytes: 0);
    }

    final encoded = List<Uint8List?>.filled(images.length, null);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= images.length) return;
        final source = await images[index]();
        encoded[index] = await _encoder(source);
      }
    }

    final workerCount = math.min(
      math.max(concurrency, 1),
      images.length,
    );
    await Future.wait(List.generate(workerCount, (_) => worker()));

    var totalBytes = 0;
    for (final bytes in encoded) {
      totalBytes += bytes!.length;
    }
    if (totalBytes > maxTotalBytes) {
      throw OcrPayloadTooLargeException(
        totalBytes: totalBytes,
        maxBytes: maxTotalBytes,
      );
    }

    return OcrPayload(
      images: [for (final bytes in encoded) base64Encode(bytes!)],
      totalBytes: totalBytes,
    );
  }
}
