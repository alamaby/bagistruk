import 'package:flutter/widgets.dart';

import '../../domain/services/money.dart';

class AppConstants {
  const AppConstants._();

  /// Design baseline: iPhone 12 logical resolution. ScreenUtil scales widgets
  /// from this baseline so the same code renders correctly on the S20 FE
  /// (412×915) and Infinix XPAD (tablet) without per-device branching.
  static const Size designSize = Size(390, 844);

  /// Edge Function name registered in Supabase.
  static const String ocrEdgeFunctionName = 'process-receipt';

  static const String deleteAccountEdgeFunctionName = 'delete-account';

  /// Android application ID. Used for Play Store subscription center deep
  /// link and any other place that needs the canonical package name
  /// without reading it from the Android-only build context.
  static const String androidPackageName = 'com.alamaby.bagistruk';

  /// External links shown on the About screen. Keep placeholders as '#'
  /// until the final public URLs are ready.
  static const String websiteUrl = 'https://bagistruk.alamaby.com/';
  static const String githubUrl = 'https://github.com/alamaby';
  static const String linkedinUrl = 'https://linkedin.com/in/alamaby';
  static const String buyMeACoffeeUrl = 'https://buymeacoffee.com/alamaby';
  static const String saweriaUrl = 'https://saweria.co/alamaby';
  static const String patreonUrl = 'https://patreon.com/alamaby';

  /// Minimum interval between app activity writes. This keeps `last_active_at`
  /// useful without writing on every rebuild or quick foreground/background hop.
  static const Duration lastActiveTouchInterval = Duration(minutes: 10);

  /// Long-edge target for OCR uploads. Anything larger only inflates token
  /// cost without improving extraction accuracy in our spike tests.
  static const int ocrMaxImageEdgePx = 1600;

  /// Long-edge cap passed to the platform picker. The picker downsamples the
  /// original file before `ImageCodec` ever decodes it, so a 12 MP photo is
  /// stored as ≤2048px (~16 MB RGBA instead of ~48 MB). The codec still
  /// trims to [ocrMaxImageEdgePx] afterwards for token cost.
  static const double ocrMaxImagePickEdgePx = 2048;

  /// How many images the upload pipeline decodes/encodes at once. Two keeps
  /// the CPU busy without holding more than two full-resolution bitmaps in
  /// memory, which is what caused OOM kills on low-RAM devices at 10 photos.
  static const int ocrEncodeConcurrency = 2;

  /// Server-side `OCR_MAX_TOTAL_IMAGE_BYTES` (20 MB decoded). Checked client
  /// side before `functions.invoke` so an oversized payload fails fast with
  /// the same 413 the UI already maps to "photos too large".
  static const int ocrMaxTotalImageBytes = 20 * 1024 * 1024;

  /// Hard deadline for one OCR round-trip. The Edge Function may wait on two
  /// LLM providers, so this is intentionally longer than PostgREST's timeout.
  static const Duration ocrRequestTimeout = Duration(seconds: 120);

  /// Per-attempt PostgREST deadline. Bounded so a dead network surfaces as a
  /// retryable error instead of an endless spinner.
  static const Duration postgrestRequestTimeout = Duration(seconds: 20);

  /// Owner-side share-link UI kill switch. Kept `false` while link
  /// creation/copy is unstable; the public `/share/:token` route stays so
  /// already-shared links keep resolving.
  static const bool shareLinksEnabled = true;

  /// Canonical host + base for public https share-links rendered by the
  /// sibling landing page (`bagistruk-landing-page`, route `/s/:token`).
  /// Copy-link output uses [shareBaseUrl]; must stay in sync with the
  /// landing `SITE_URL`.
  static const String shareHost = 'bagistruk.alamaby.com';
  static const String shareBaseUrl = 'https://bagistruk.alamaby.com/s/';

  /// Default share weight when a participant claims one item alone.
  static const double defaultShareWeight = 1.0;

  /// Confidence di bawah ini → tampilkan chip peringatan ke user supaya
  /// double-check angka secara manual.
  static const double ocrLowConfidenceThreshold = 0.8;

  /// Selisih maksimum antara total hitungan client vs `detected_total` LLM
  /// sebelum menampilkan banner mismatch. 1.0 menyerap rounding kecil
  /// (LLM kadang bulatkan ke ratusan).
  static const double billTotalMismatchTolerance = 1.0;

  /// ISO 4217 currencies yang seharusnya integer (tidak punya subunit
  /// seperti cents). Dipakai sebagai client safety net: jika harga hasil
  /// OCR untuk currency ini punya pecahan, kemungkinan besar pemisah ribuan
  /// salah ditafsirkan sebagai desimal — tampilkan banner peringatan agar
  /// user verifikasi sebelum simpan.
  ///
  /// Sumber kebenaran tunggal ada di [Money.zeroDecimalCurrencies] (pure
  /// domain, juga dipakai untuk pembulatan uang) — jangan duplikasi daftarnya.
  static const Set<String> zeroDecimalCurrencies = Money.zeroDecimalCurrencies;
}
