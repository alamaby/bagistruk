# Sprint: 5 Improvement BagiStruk yang Bisa Segera Di-ship

Created: 2026-11-15 21:31:24

## Objective

Meningkatkan reliability, correctness, dan pengalaman gagal (failure UX) aplikasi
tanpa menambah permukaan fitur baru. Fokus pada lima perubahan yang:

- dapat diselesaikan satu developer dalam ±1 sprint pendek (estimasi total 3–4 hari kerja),
- tidak memerlukan migration DB baru atau perubahan kontrak API,
- dapat diverifikasi dengan `flutter test` + smoke test manual di device,
- menyentuh area yang saat ini menjadi sumber risiko: pipeline OCR, input uang,
  request jaringan, error runtime, dan duplikasi logika split.

## Scope

**In scope**

- 5 improvement di bawah, beserta unit/widget test pendamping.
- ARB ID + EN untuk string baru.
- Update dokumentasi singkat (`CLAUDE.md`/`PROJECT_SUMMARY.md`) bila invariant berubah.

**Out of scope**

- Fitur baru (mark-all-paid, draft persistence, dsb. — lihat `## Notes`).
- Migration SQL / perubahan Edge Function (kecuali penyesuaian test bila perlu).
- Integrasi crash reporter pihak ketiga (Sentry/Crashlytics).
- Refactor besar di luar area yang disebut.

## Ringkasan Prioritas

| # | Improvement | Area | Dampak user | Effort | Risiko |
|---|---|---|---|---|---|
| 1 | OCR upload: batasi concurrency + preflight payload | Stability/Perf | Crash/OOM saat scan 10 foto | 1–1.5 hari | Rendah |
| 2 | Parsing input uang sadar zero-decimal currency | Correctness | Bill salah 1000× | 0.5–1 hari | Sedang |
| 3 | Request deadline + failure state yang jujur | Reliability/UX | Spinner tak berujung, pesan generik | 0.5 hari | Rendah–Sedang |
| 4 | Global error boundary + fallback screen | Reliability/UX | Layar abu-abu tanpa jalan keluar | 0.5–1 hari | Rendah |
| 5 | Satu sumber kebenaran untuk split math | Maintainability | Tidak ada (latent bug) | 1–1.5 hari | Sedang |

Urutan ship yang disarankan: **1 → 2 → 3 → 4 → 5**.
Item 1–3 layak masuk rilis terdekat; 4–5 bisa menyusul di rilis berikutnya.

## Milestones

1. **M1 — OCR hardening** (item 1) selesai + test.
2. **M2 — Money input correctness** (item 2) selesai + test.
3. **M3 — Network resilience** (item 3) selesai + test.
4. **M4 — Runtime error boundary** (item 4) selesai + test.
5. **M5 — Split math consolidation** (item 5) selesai + golden test.

---

## 1. OCR Upload: Batasi Concurrency + Preflight Payload

### Masalah

Saat user memilih sampai 10 foto, client:

1. Membaca **semua** file ke memori sekaligus:
   `receipt_capture_screen.dart` — `final bytes = await Future.wait(draft.map((f) => f.readAsBytes()));`
2. Menjalankan **semua** downscale secara paralel:
   `ocr_service.dart` — `Future.wait(imagesBytes.map(ImageCodec.downscaleToBase64))`
3. `ImageCodec` men-decode gambar **full-resolution** dulu, baru resize
   (`image_codec.dart`). Satu foto 12 MP ≈ 48 MB RGBA di memori; 10 foto paralel
   bisa menembus heap limit proses Android (~512 MB) → OOM / app killed.
4. `IImagePicker` hanya mengirim `imageQuality: 90`; tidak ada `maxWidth`/`maxHeight`,
   jadi file source tetap besar.

Server sudah membatasi 10 gambar / 20 MB total decoded
(`supabase/functions/process-receipt/index.ts` — `OCR_MAX_TOTAL_IMAGE_BYTES`),
tetapi client tidak pernah mengecek sebelum upload. Dampaknya bukan credit
terbuang (size guard server berjalan **sebelum** `consume_ocr_credit`), melainkan
upload lambat lalu gagal 413.

### Perubahan

1. Tambah `maxWidth`/`maxHeight` (usul: 2048) ke `IImagePicker.pickMultiImage`
   dan `pickImage`, teruskan ke `ImagePickerAdapter` dan `ScanDraftNotifier`
   (gallery, kamera, share-in). Ini mengurangi ukuran file sebelum dibaca.
2. Ganti `Future.wait` di `OCRService` dengan worker queue concurrency 2:
   baca bytes → encode → simpan hasil → lepas bytes. Jangan pernah menahan
   seluruh daftar bytes source sekaligus.
3. Setelah encoding, jumlahkan ukuran hasil (decoded bytes). Bila > 20 MB,
   kembalikan `Failure.server(code: 413, message: 'images_too_large')`
   **tanpa** memanggil `functions.invoke`. Mapping UI sudah ada di
   `ocr_messages.dart` (`ocrErrorTooLargeTitle/Body`, `canRetry: false`).
4. Test:
   - `test/core/utils/image_codec_test.dart` (baru): resize long edge, q85, input korup → `FormatException`.
   - `test/data/services/ocr_service_test.dart` (baru): fake encoder + counter concurrency; preflight > 20 MB tidak memanggil invoke.
   - Update `FakeImagePicker` di `scan_draft_notifier_test.dart` untuk signature baru dan assert `maxWidth` diteruskan.

### Acceptance Criteria

- Dengan 10 gambar besar, jumlah decode paralel ≤ 2 (dibuktikan test counter).
- Payload > 20 MB tidak pernah dikirim; UI menampilkan pesan "foto terlalu besar".
- Scan normal (1–3 foto) tidak lebih lambat secara signifikan (target < +20%).
- `flutter analyze --no-fatal-infos` dan `flutter test` hijau.

### Risiko / Counter-argument

- **Risiko:** pemrosesan sekuensial menambah latency (≈0.5–1 s/foto). Mitigasi:
  concurrency 2 + progress indicator per gambar.
- **Counter-argument:** karena server sudah menolak 413 tanpa memotong credit,
  nilai utama item ini adalah mencegah OOM, bukan menghemat credit. Jika device
  low-end tidak terbukti OOM di lapangan, prioritas bisa diturunkan.

---

## 2. Parsing Input Uang Sadar Zero-Decimal Currency

### Masalah

Semua input nominal di review screen memakai `double.tryParse` mentah:

- `bill_review_screen.dart` — price, qty, tax, service: `double.tryParse(v.trim()) ?? 0`
- Input formatter hanya mengizinkan `[0-9.]`.

Untuk IDR (zero-decimal), user yang mengetik persis seperti struk — `12.500` —
mendapat **12.5**, bukan 12.500: selisih 1000×. Banner
`suspectThousandsBug` memang muncul, tetapi hanya peringatan; `save()` tidak
memblokir. Pada **manual bill** (`OcrResult.manual()`), `detectedTotal` null
sehingga banner mismatch tidak pernah muncul.

### Perubahan

1. Tambah helper pure (usul: `lib/core/format/money_input.dart`):

   ```dart
   /// null = tidak bisa diparse; jangan diam-diam jadi 0.
   double? parseMoneyInput(String raw, {required String currencyCode});
   ```

   Aturan:
   - Buang spasi, NBSP, simbol currency, dan karakter non-digit pemisah.
   - **Zero-decimal** (IDR/JPY/VND/… dari `Money.zeroDecimalCurrencies`):
     `.` dan `,` diperlakukan sebagai pemisah ribuan → `12.500` = 12500,
     `1.234.567` = 1234567.
   - **Decimal**: separator terakhir dengan 1–2 digit di belakang = desimal;
     separator lain = ribuan → `12.500,50` = 12500.50, `12,500.50` = 12500.50.
   - Input tidak valid → `null` (UI menampilkan error inline), bukan `0`.
2. Pakai helper untuk price, tax, service. **Qty tetap** memakai parser desimal
   apa adanya karena qty boleh pecahan (mis. 0.58 kg).
3. Jangan format ulang field saat mengetik (caret jump). Format hanya saat blur
   atau biarkan apa adanya; angka final yang diparse.
4. Test table-driven: IDR `12.500`, IDR `12500`, IDR `12,5` (tentukan ekspektasi),
   USD `12,500.50`, EUR `12.500,50`, input kosong/`abc`.

### Acceptance Criteria

- IDR bill: mengetik `12.500` menghasilkan 12500, dan total tersimpan benar.
- USD bill: `12,500.50` menghasilkan 12500.5.
- Input tidak valid tidak pernah tersimpan sebagai `0` tanpa peringatan.
- Test helper + widget test untuk satu field harga hijau.

### Risiko / Counter-argument

- **Risiko:** ambiguitas `12.5` (satu digit). Untuk zero-decimal, bisa dibaca
  125 (grouping) atau 12.5 (desimal). Rekomendasi: untuk zero-decimal, perlakukan
  sebagai grouping (125), karena tidak ada harga wajar 12.5 rupiah. Dokumentasikan.
- **Counter-argument:** mengubah perilaku bisa mengejutkan user yang terbiasa
  mengetik `.` sebagai desimal. Namun untuk IDR/JPY tidak ada subunit, jadi
  pembacaan grouping lebih masuk akal. Untuk currency decimal, heuristic
  mempertahankan perilaku lama.

---

## 3. Request Deadline + Failure State yang Jujur

### Masalah

1. **Tidak ada timeout** di jalur data. `Supabase.initialize` tidak mengirim
   `postgrestOptions`; versi `postgrest` yang ter-resolve (2.9.1) default
   `requestTimeout = null` → request bisa menggantung sampai timeout TCP OS.
   `guardAsync` menangkap `TimeoutException`, tetapi tidak ada call site yang
   menerapkan `.timeout()`.
2. **OCR invoke** tidak memakai `abortSignal` (didukung `functions_client` 2.7.1).
3. **Failure asli dibuang**: `HistoryListNotifier._loadFirstPage` dan `loadMore`
   menyimpan `Failure.unknown('Initial load failed')` / `'Load more failed'`,
   sementara `history_screen.dart` hanya menampilkan `l10n.errorGeneric`.

Efeknya: di jaringan buruk user melihat spinner panjang / pesan generik, bukan
"koneksi bermasalah" + tombol retry.

### Perubahan

1. `main.dart`:

   ```dart
   await Supabase.initialize(
     url: Env.supabaseUrl,
     publishableKey: Env.supabasePublishableKey,
     postgrestOptions: const PostgrestClientOptions(
       requestTimeout: Duration(seconds: 20),
     ),
   );
   ```

2. `ocr_service.dart`: tambahkan
   `abortSignal: Future.delayed(const Duration(seconds: 120))` pada
   `functions.invoke`, dan map `RequestAbortedException`/`TimeoutException`
   ke `Failure.network` di `guardAsync`.
3. `HistoryListNotifier._fetchPage` mengembalikan `Failure?` (bukan `bool`),
   lalu `_loadFirstPage`/`loadMore` menyimpan failure aslinya. UI memakai
   `FailureView`/pesan berbasis jenis failure + tombol retry.
4. Test:
   - `history_list_notifier_test.dart`: repo mengembalikan `NetworkFailure`
     → state `initialFailure` adalah `NetworkFailure`, bukan `UnknownFailure`.
   - Helper timeout mapping (bila diekstrak) diuji terpisah.

### Acceptance Criteria

- Mode pesawat: history menampilkan pesan jaringan yang spesifik dalam ≤ 20 s
  per attempt, bukan spinner tanpa akhir.
- `initialFailure`/`loadMoreFailure` mempertahankan tipe failure asli.
- Retry manual tetap berfungsi.

### Risiko / Counter-argument

- **Risiko:** POST yang timeout belum tentu gagal (mis. `createBill` sudah
  ter-insert). Mitigasi: timeout cukup longgar (20 s) dan follow-up idempotency
  (`billId` di-generate sekali di state review, bukan di dalam `save()`).
- **Counter-argument:** 20 s bisa terlalu agresif di 2G/3G. Alternatif: 30 s
  untuk PostgREST, 120 s untuk OCR. Keputusan final dicatat di PR.

---

## 4. Global Error Boundary + Fallback Screen

### Masalah

Tidak ada handler global di `lib/`:

- `FlutterError.onError`, `PlatformDispatcher.instance.onError`, dan
  `ErrorWidget.builder` tidak dipasang.
- `AppLogger` hanya menulis ke logcat; komentar di `app_logger.dart` menyebut
  crash reporter akan di-swap "later".
- Bootstrap failure punya `_StartupErrorApp`, tetapi error runtime (widget build,
  async uncaught) tidak punya padanan. Di release, widget build error menjadi
  kotak abu-abu tanpa jalan keluar.

### Perubahan

1. Di `main()` sebelum `runApp`:

   ```dart
   FlutterError.onError = (details) {
     AppLogger.error('FlutterError', details.exception, details.stack);
     if (kDebugMode) FlutterError.presentError(details);
   };
   PlatformDispatcher.instance.onError = (error, stack) {
     AppLogger.error('Uncaught async error', error, stack);
     _showGlobalErrorSnackBar();
     return kReleaseMode; // jangan crash di release, tetap loud di debug
   };
   ```

2. Tambah `scaffoldMessengerKey` global dan pasang di `MaterialApp.router`
   (`app.dart`), lalu tampilkan SnackBar singkat saat async error tertangkap
   (best-effort; aman bila `currentState == null`).
3. `ErrorWidget.builder` mengembalikan widget dependency-free (tanpa `Theme`,
   `Localizations`, atau `ScreenUtil`) karena bisa dirender di luar `MaterialApp`.
   Gunakan label dari `AppL10nId()`/`AppL10nEn()` seperti `_StartupErrorApp`.
4. ARB ID + EN: `appUnexpectedErrorTitle`, `appUnexpectedErrorBody`,
   `appUnexpectedErrorAction`.
5. Test: unit test bahwa `onError` mengembalikan `true` di release-mode
   (bisa diekstrak ke fungsi murni) + widget test `ErrorWidget.builder`
   merender teks fallback.

### Acceptance Criteria

- Memaksa widget build error di profile/release build menampilkan layar
  fallback yang bisa dibaca, bukan kotak abu-abu.
- Async error tidak mematikan app; tercatat di log.
- Di debug, error tetap terlihat jelas (tidak ditelan).

### Risiko / Counter-argument

- **Risiko:** `return true` menelan bug. Mitigasi: debug tetap `false`/present,
  semua error di-log, dan sediakan hook crash reporter nanti.
- **Counter-argument:** tanpa backend crash reporting, boundary ini hanya
  memperbaiki UX saat gagal, bukan observability. Tetap layak karena murah.

---

## 5. Satu Sumber Kebenaran untuk Split Math

### Masalah

`BillCalculator.distributeProportionally` — yang di `CLAUDE.md` disebut
"satu-satunya tempat logika tax/service" — **tidak dipakai sama sekali** di
`lib/` (hanya direferensikan test). Yang berjalan justru dua salinan:

- `SplitState.calculateTotals()` (`split_notifier.dart`)
- `BillDetailState.calculateTotals()` (`bill_detail_notifier.dart`)

Keduanya ~100 baris, hampir identik, dan **mengabaikan `Assignment.shareWeight`**
(kolom DB + DTO mendukungnya, dan `BillCalculator` sudah punya test untuk
weight 2:1). Perbedaan lain: drift rounding di detail diabsorbsi ke partisipan
terakhir yang positif, di kalkulator ke pembayar terbesar. Hari ini tidak
terlihat karena semua weight = 1.0, tetapi ini latent bug + drift risk.

### Perubahan

1. Perluas `BillCalculator` untuk mengembalikan breakdown per partisipan
   (`subtotal`, `tax`, `service`, `total`) — bentuknya bisa memakai
   `ParticipantTotal` yang sudah ada.
2. `SplitState.calculateTotals()` dan `BillDetailState.calculateTotals()`
   menjadi wrapper tipis ke service tersebut (atau dihapus, call site langsung).
3. Pertahankan perilaku equal-split saat semua weight 1.0; hormati weight bila
   ada. Samakan target absorpsi drift (pilih satu aturan dan dokumentasikan).
4. Golden test: untuk bill yang sama, hasil split screen == detail screen;
   test weight 2:1; test rounding IDR/USD.
5. Update `CLAUDE.md` agar klaim "only place" kembali benar.

### Acceptance Criteria

- Tidak ada duplikasi `_RawTotal`/loop split di presentation layer.
- Total per partisipan identik di kedua screen untuk input yang sama.
- `bill_calculator_test.dart` + test baru hijau; tidak ada perubahan angka
  untuk weight default.

### Risiko / Counter-argument

- **Risiko:** menyentuh money math bisa mengubah pembulatan beberapa rupiah.
  Mitigasi: golden test + full suite + ship terakhir.
- **Counter-argument:** karena `shareWeight` tidak pernah ≠1 hari ini, tidak ada
  bug user-facing. Nilainya preventif; kalau waktu sprint sempit, item ini
  paling aman ditunda.

---

## Tasks

### M1 — OCR hardening

- [x] Tambah `maxWidth`/`maxHeight` ke `IImagePicker` + `ImagePickerAdapter`.
- [x] Teruskan limit dari `ScanDraftNotifier` (gallery, camera, share-in).
- [x] Ganti `Future.wait` di `OCRService` dengan worker queue concurrency 2.
- [x] Baca bytes per gambar di dalam pipeline (bukan semua di awal).
- [x] Preflight total payload ≤ 20 MB → `Failure.server(413, 'images_too_large')`.
- [x] Test `image_codec` + `ocr_service` + update `FakeImagePicker`.
- [ ] Smoke test device low-RAM: scan 10 foto. — **Blocked:** tidak ada
  physical device / emulator low-RAM di environment ini; wajib dilakukan
  manual sebelum rilis (lihat `## Notes > Cara verifikasi`).

### M2 — Money input

- [x] Buat `parseMoneyInput` + test table-driven.
- [x] Ganti parsing price/tax/service di `bill_review_screen.dart`.
- [x] Tampilkan error inline untuk input tidak valid (jangan `?? 0`).
- [x] Pastikan qty tetap mendukung desimal (0.58 kg).
- [x] Widget test satu field harga (IDR `12.500` → 12500).

### M3 — Network resilience

- [x] Set `postgrestOptions.requestTimeout` di `main.dart`.
- [x] Tambah `abortSignal` 120 s di `ocr_service.dart`.
- [x] Map abort/timeout ke `Failure.network`.
- [x] `_fetchPage` mengembalikan failure asli; update state + UI history.
- [x] Test notifier untuk propagasi failure.

### M4 — Error boundary

- [x] Pasang `FlutterError.onError` + `PlatformDispatcher.instance.onError`.
- [x] Tambah `scaffoldMessengerKey` + SnackBar best-effort.
- [x] Set `ErrorWidget.builder` dengan fallback dependency-free.
- [x] Tambah ARB ID/EN + test.

### M5 — Split math

- [x] Perluas `BillCalculator` dengan breakdown per partisipan.
- [x] Ganti `SplitState.calculateTotals` + `BillDetailState.calculateTotals`.
- [x] Golden test parity split vs detail (weight 1.0 dan 2:1).
- [x] Update `CLAUDE.md`.

## Risks

- **Regresi money math** (item 2 & 5): mitigasi dengan table-driven + golden test,
  dan jalankan full suite sebelum merge.
- **Timeout terlalu agresif** (item 3): mulai 20 s PostgREST / 120 s OCR, ukur di
  jaringan lambat, sesuaikan tanpa ubah kode call site.
- **Menelan error** (item 4): debug tetap loud; log semua; tambah crash reporter
  sebagai follow-up.
- **Perubahan signature `IImagePicker`** (item 1): menyentuh test & share-in;
  jaga default parameter agar call site lama tetap kompilasi.
- **Local `flutter analyze` lambat/timeout** di mesin ini (300 s); andalkan CI
  untuk verifikasi akhir.

## Progress Log

- 2026-11-16 11:05 — Dirilis sebagai **v0.38.0+94**: `6335e63` (implementasi)
  + `fefdae4` (bump version), tag `v0.38.0` di-push ke `origin`; workflow
  release ter-trigger. Smoke test device low-RAM tetap outstanding.
- 2026-11-16 10:53 — **M1–M5 selesai diimplementasikan** (belum di-commit).

  - **M1:** `AppConstants.ocrMaxImagePickEdgePx=2048`, `ocrEncodeConcurrency=2`,
    `ocrMaxTotalImageBytes=20 MB`, `ocrRequestTimeout=120 s`. `IImagePicker`
    menerima `maxWidth/maxHeight` (dipasang di gallery/camera/share-in).
    `IOCRRepository` memakai `ReceiptImageLoader` (`Future<Uint8List> Function()`)
    sehingga bytes dibaca lazy per file; pipeline encoding dipindah ke
    `OcrPayloadBuilder` (worker pool 2, urutan hasil stabil, preflight ukuran
    encoded) dan `OCRService` memetakan `OcrPayloadTooLargeException` ke
    `FunctionException(413, 'images_too_large')`.
  - **M2:** `parseMoneyInput(raw, currencyCode:)` di
    `lib/core/format/money_input.dart`; zero-decimal memperlakukan `.`/`,`
    sebagai grouping (`12.500` → 12500), currency desimal memakai separator
    terakhir dengan 1–2 digit sebagai desimal. `bill_review_screen.dart`
    menampilkan error inline (`_invalidAmounts`, `priceError/taxError/serviceError`),
    memblokir save, dan tidak lagi memakai `double.tryParse(...) ?? 0` untuk
    price/tax/service. Qty tetap desimal.
  - **M3:** `PostgrestClientOptions(requestTimeout: 20 s)` di `main.dart`;
    OCR invoke memakai `abortSignal` 120 s; `RequestAbortedException` dan
    `TimeoutException` dipetakan ke `Failure.network`; `HistoryListNotifier`
    menyimpan `Failure` asli (`_fetchPage` mengembalikan `Failure?`) dan UI
    history menampilkan pesan per jenis failure via `history_failure_message.dart`
    (ARB `historyErrorNetwork/Auth/Server`).
  - **M4:** `installGlobalErrorHandlers()` memasang `FlutterError.onError`,
    `PlatformDispatcher.instance.onError`, dan `ErrorWidget.builder`; error
    async ditelan hanya di release, tetap loud di debug/profile. Fallback widget
    dependency-free (`buildFallbackErrorWidget`) dengan `resolveStartupL10n()`;
    `appScaffoldMessengerKey` dipasang di `MaterialApp.router`. ARB
    `appUnexpectedErrorTitle/Body/Action` (ID+EN).
  - **M5:** `BillCalculator.calculateBreakdown` menjadi satu-satunya sumber split
    math (honor `Assignment.shareWeight`, agregasi weight per partisipan,
    fallback equal-split saat total weight ≤ 0, drift ke partisipan positif
    terakhir hanya bila semua item ter-assign). `SplitState.calculateTotals()`
    dan `BillDetailState.calculateTotals()` kini wrapper tipis; `_RawTotal`
    duplikat dihapus. `distributeProportionally` dipertahankan untuk varian
    rekonsiliasi struk. `CLAUDE.md` diperbarui.

  **Verifikasi:** `flutter gen-l10n` + `dart run build_runner build
  --delete-conflicting-outputs` dijalankan; `flutter test` **707 passed**;
  `flutter analyze --no-fatal-infos --no-fatal-warnings` tanpa error (hanya
  info pre-existing + warning `GoTruePasskeyApi` pada mock generated).
  Test baru: `money_input_test`, `image_codec_test`, `ocr_payload_builder_test`,
  `global_error_handler_test`, `split_detail_parity_test`, perluasan
  `bill_calculator_test`/`history_list_notifier_test`, dan satu test
  `RequestAbortedException → NetworkFailure` di `exception_mapper_test`.
  Deviasi kecil dari rencana: test concurrency ditempatkan di
  `ocr_payload_builder_test.dart` (bukan `ocr_service_test.dart`) karena
  pipeline-nya diekstrak ke builder; smoke test device low-RAM belum bisa
  dijalankan di environment ini.
- 2026-11-15 21:31:24 — Analisis repo selesai (arsitektur, data layer, OCR,
  billing, i18n, test, CI). 5 improvement diusulkan; belum ada kode yang diubah.
  Dua suite domain (`money_test`, `bill_calculator_test`) dijalankan dan hijau.
  `flutter analyze` lokal timeout 300 s → verifikasi analyze didelegasikan ke CI.

## Notes

### Temuan health check (konteks)

- Arsitektur bersih: `presentation/domain/data/core`, `Result<T>` + `Failure`,
  Riverpod codegen, Freezed, ARB ID/EN lengkap.
- 74 file `*_test.dart`; domain & data layer punya contract test.
- CI (`ci.yml`) sudah menjalankan pub get, build_runner, cek freshness generated
  code, analyze, test. Release workflow menandatangani AAB/APK saat tag `v*.*.*`.
- Backend: RLS hardening, rate limit trigger, share-link quota, RPC grants —
  sudah matang.

### Kandidat yang sengaja ditunda

1. **Unsaved-review guard** (`PopScope` + dirty flag) — murah dan user-visible,
   tapi kalah prioritas dari 5 item di atas. Layak masuk sprint berikutnya.
2. **Bounded Riverpod retry** — default Riverpod 3 me-retry 10× (±38 s) untuk
   semua error non-`Error`, termasuk auth/RLS/404. Bisa dibatasi lewat
   `ProviderScope(retry: ...)`, tetapi provider bootstrap (profile/app_config)
   justru diuntungkan retry. Perlu kebijakan per-provider, bukan global.
3. **Release signing assertion** — `android/app/build.gradle.kts` diam-diam
   fallback ke debug signing bila `key.properties` tidak ada. Tambah `error()`
   untuk build release. Kecil, tapi hanya relevan untuk build lokal.
4. **"Tandai semua lunas"** di bill detail — shortcut untuk loop settlement;
   butuh method notifier + ARB + test.
5. **Persist scan/review draft ke disk** — mencegah kehilangan hasil OCR saat
   proses mati; scope lebih besar (storage + restore + lifecycle).
6. **Accessibility sweep** — icon-only button dan semantics; butuh audit manual
   dengan TalkBack.

### Cara verifikasi

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release --split-per-abi
```

Smoke test manual:

- Scan 10 foto di device RAM rendah → tidak crash, progress jelas.
- IDR bill: ketik `12.500` di harga → total benar.
- Mode pesawat → history menampilkan pesan jaringan + retry.
- Paksa error widget (debug) → fallback screen tampil.
- Split bill 3 orang → total di detail == total di split.
