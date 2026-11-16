# Sprint: 5 Improvement BagiStruk yang Bisa Segera Di-ship

- **Date:** 2026-11-16 10:56 (local)
- **Plan:** [plans/2026-11-15-shippable-improvements-sprint.md](../../plans/2026-11-15-shippable-improvements-sprint.md)

## Problem / Task

Implement the five shippable improvements from the sprint plan: OCR upload
hardening (bounded concurrency + payload preflight), locale-aware money input,
honest network failures with request deadlines, a global runtime error
boundary, and one source of truth for split math.

## Key Changes

- `lib/data/services/ocr_payload_builder.dart` (new): worker-pool encoder
  (concurrency 2, stable ordering, total encoded-size preflight). `OCRService`
  maps overflow to `FunctionException(413, 'images_too_large')`.
  `IOCRRepository.process` now takes `List<ReceiptImageLoader>` so bytes are
  read lazily per file; picker limits images to 2048 px.
- `lib/core/format/money_input.dart` (new): `parseMoneyInput` treats `.`/`,`
  as grouping for zero-decimal currencies (`12.500` → 12500) and uses the last
  1–2 digit separator as decimal for others. Review screen shows inline errors
  and blocks save instead of silently storing `0`.
- `lib/main.dart` / `lib/data/services/ocr_service.dart`: PostgREST 20 s
  timeout, OCR abort at 120 s. `RequestAbortedException`/`TimeoutException`
  map to `Failure.network`. `HistoryListNotifier` stores the real `Failure`
  and `history_failure_message.dart` renders type-specific copy.
- `lib/core/error/global_error_handler.dart` (new) + `lib/l10n/startup_l10n.dart`
  (new): global `FlutterError.onError`, `PlatformDispatcher.instance.onError`,
  dependency-free `ErrorWidget.builder` fallback, and `appScaffoldMessengerKey`.
  Async errors are swallowed only in release. New ARB keys
  `appUnexpectedErrorTitle/Body/Action`.
- `lib/domain/services/bill_calculator.dart`: `calculateBreakdown` is now the
  single split-math implementation, honoring `Assignment.shareWeight`, with
  drift absorbed by the last positive participant when all items are assigned.
  Both `SplitState.calculateTotals()` and `BillDetailState.calculateTotals()`
  delegate to it; duplicated `_RawTotal` classes removed.
- `CLAUDE.md`: documents the delegation and `shareWeight` contract.

## Decisions

- Keep `ParticipantTotal` as the presentation type; the domain returns a plain
  `ParticipantBreakdown` so it stays dependency-free.
- Keep `BillCalculator.distributeProportionally` unchanged for the
  receipt-reconciliation variant (assigned-items-only extras, residual to the
  largest payer); it remains tested.
- Money parsing: empty input = `0`; non-empty unparseable/negative = invalid.
  Qty keeps fractional parsing.
- Failed refresh with existing items still does not set `initialFailure`
  (unchanged semantics).
- Global async errors are swallowed only in release; debug/profile stays loud.

## Assumptions / Risks

- OCR preflight checks total **encoded** (base64) bytes against 20 MB, which is
  stricter than the server's decoded-byte guard.
- Timeout values (20 s PostgREST, 120 s OCR) are initial picks; may need tuning
  on slow networks without changing call sites.
- Swallowing async errors in release improves UX but reduces crash visibility
  until a crash reporter is added.

## Blockers / Unresolved

- Manual low-RAM device smoke test (10 photos) not possible in this
  environment; must be done before release.
- Nothing committed; working tree intentionally left dirty.

## Verification

- `flutter gen-l10n` and `dart run build_runner build --delete-conflicting-outputs`
  run after ARB/Freezed changes.
- `flutter test`: full suite green (707 passed).
- `flutter analyze --no-fatal-infos --no-fatal-warnings`: no errors; remaining
  findings are pre-existing infos and `GoTruePasskeyApi` experimental warnings
  in generated mocks.

## Commit Proposal

`feat: harden OCR upload, money input, network failures, error boundary, and split math`
