import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_constants.dart';
import '../../core/error/exception_mapper.dart';
import '../../core/error/failure.dart';
import '../../core/error/result.dart';
import '../../core/network/supabase_client_provider.dart';
import '../../domain/repositories/i_ocr_repository.dart';
import '../dtos/ocr_request_dto.dart';
import '../dtos/ocr_response_dto.dart';
import 'ocr_payload_builder.dart';

part 'ocr_service.g.dart';

/// Single-responsibility client for the `process-receipt` Edge Function.
///
/// Lives in the data layer (not the repository) because it deals only with
/// transport: read → downscale → encode → invoke → parse. Provider failover
/// (Gemini → OpenRouter) is the Edge Function's concern, not the client's.
class OCRService {
  OCRService(this._client, {OcrPayloadBuilder? payloadBuilder})
    : _payloadBuilder = payloadBuilder ?? OcrPayloadBuilder();

  final SupabaseClient _client;
  final OcrPayloadBuilder _payloadBuilder;

  Future<Result<OcrResponseDto>> processReceipt(
    List<ReceiptImageLoader> images, {
    String? hint,
    String? currency,
    Map<String, String>? fingerprintHeaders,
  }) {
    return guardAsync(() async {
      // Read + encode under a bounded worker pool: never more than
      // AppConstants.ocrEncodeConcurrency full-resolution bitmaps at once.
      final OcrPayload payload;
      try {
        payload = await _payloadBuilder.build(images);
      } on OcrPayloadTooLargeException {
        // Same shape the Edge Function's pre-LLM size guard returns, so
        // ocr_messages.dart maps it to "photos too large" and hides retry.
        throw const FunctionException(
          status: 413,
          details: 'images_too_large',
        );
      }
      final request = OcrRequestDto(
        images: payload.images,
        hint: hint,
        currency: currency,
      );

      // Merge any device-fingerprint headers on top of the Edge Function's
      // default Authorization / apikey / Content-Type. The fingerprint is
      // best-effort — empty map is fine, the server falls back to a v1 hash
      // built from IP + UA + accept-language.
      //
      // Deadline: the function may sit on two provider attempts, so it gets a
      // longer budget than PostgREST. `RequestAbortedException` is mapped to
      // Failure.network by guardAsync.
      final response = await _client.functions.invoke(
        AppConstants.ocrEdgeFunctionName,
        body: request.toJson(),
        headers: fingerprintHeaders,
        abortSignal: Future<void>.delayed(AppConstants.ocrRequestTimeout),
      );

      if (response.status >= 400) {
        // FunctionException isn't always thrown for non-2xx — guard explicitly.
        throw FunctionException(
          status: response.status,
          details: response.data,
        );
      }

      final data = response.data;
      if (data is! Map<String, dynamic>) {
        throw const FormatException('process-receipt returned non-object body');
      }
      // Lenient parse: the body is LLM-authored, so a strict cast would throw
      // and discard the whole scan on any imperfect field. Skip only bad items.
      return OcrResponseDto.fromJsonLenient(data);
    });
  }
}

@Riverpod(keepAlive: true)
OCRService ocrService(Ref ref) => OCRService(ref.watch(supabaseClientProvider));

// Re-export Failure so consumers don't need a second import just for typing.
typedef OcrFailure = Failure;
