import 'dart:typed_data';

import '../../core/error/result.dart';
import '../entities/ocr_result.dart';

/// Lazily reads the bytes of one receipt photo.
///
/// Why a loader instead of `Uint8List`: the upload pipeline pulls one image at
/// a time under a small concurrency cap. Eagerly reading all ten files would
/// put every full-resolution photo in memory at once, which is exactly the
/// OOM path this contract avoids.
typedef ReceiptImageLoader = Future<Uint8List> Function();

abstract interface class IOCRRepository {
  /// [images] are lazy readers for one or more receipt photos. The repository
  /// is responsible for reading, downscaling, and encoding them before
  /// invoking the Edge Function.
  ///
  /// [currency] (ISO 4217) memberi tahu server konvensi locale yang dipakai
  /// LLM saat membaca angka pada struk. Null → server default (IDR).
  Future<Result<OcrResult>> processReceipt(
    List<ReceiptImageLoader> images, {
    String? hint,
    String? currency,
    Map<String, String>? fingerprintHeaders,
  });
}
