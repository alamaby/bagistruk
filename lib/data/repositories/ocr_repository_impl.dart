import '../../core/error/result.dart';
import '../../domain/entities/ocr_result.dart';
import '../../domain/repositories/i_ocr_repository.dart';
import '../services/ocr_service.dart';

class OcrRepositoryImpl implements IOCRRepository {
  OcrRepositoryImpl(this._service);
  final OCRService _service;

  @override
  Future<Result<OcrResult>> processReceipt(
    List<ReceiptImageLoader> images, {
    String? hint,
    String? currency,
    Map<String, String>? fingerprintHeaders,
  }) async {
    final res = await _service.processReceipt(
      images,
      hint: hint,
      currency: currency,
      fingerprintHeaders: fingerprintHeaders,
    );
    return switch (res) {
      Success(:final data) => Result.success(data.toEntity()),
      ResultFailure(:final failure) => Result.failure(failure),
    };
  }
}
