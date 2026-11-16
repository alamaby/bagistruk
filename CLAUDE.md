# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

**BagiStruk** — Flutter + Supabase split-bill app. Capture receipt photos → Supabase Edge Function → LLM (Gemini / OpenRouter / NvidiaNIM with priority-ordered failover) → review/edit → assign items to participants → settlement loop.

For narrative architecture, sequence diagrams, full DB schema, Edge Function lifecycle, and the localization TODO list, read [PROJECT_SUMMARY.md](PROJECT_SUMMARY.md). User-facing setup is in [README.md](README.md). Don't reproduce that content here — link to it.

## Common commands

```bash
# After editing any Riverpod / Freezed / json_serializable annotated class:
dart run build_runner build --delete-conflicting-outputs

# pub get also runs `gen-l10n` (ARB → lib/l10n/generated/app_l10n.dart):
flutter pub get

# Run / test:
flutter run
flutter analyze
flutter test
flutter test test/domain/bill_calculator_test.dart           # single file
flutter test --plain-name "<test name substring>"             # single test

# Edge Function (Deno) deploy — run from repo root via the token helper
# (reads SUPABASE_ACCESS_TOKEN from gitignored .env.local, never prints it):
#   & "scripts/supabase-with-token.ps1" db push   # apply migrations in supabase/migrations/
#   & "scripts/supabase-with-token.ps1" functions deploy process-receipt
#   & "scripts/supabase-with-token.ps1" --DryRun db push   # verify token loading only

# Smoke test the deployed pipeline (reads .env):
./smoketest.sh path/to/receipt.jpg

# Release build (CI does split-per-ABI on tag push v*.*.* — see .github/workflows/release.yml):
flutter build apk --release --split-per-abi
```

## Architecture (one screen)

Clean architecture under `lib/`:

- `presentation/<feature>/{screens,widgets,providers}` — UI + Riverpod notifiers per feature (`auth`, `bills`, `history`, `ocr`, `settings`, `shell`).
- `domain/{entities,repositories,services}` — Freezed entities, repo interfaces, pure logic (e.g. [bill_calculator.dart](lib/domain/services/bill_calculator.dart) is the only place tax/service distribution logic lives — both `SplitState.calculateTotals()` and `BillDetailState.calculateTotals()` delegate to `BillCalculator.calculateBreakdown`, which honors `Assignment.shareWeight`; never re-implement split math in a notifier or screen).
- `data/{datasources,dtos,repositories,services}` — Supabase PostgREST/Auth/Functions wrappers, JSON DTOs, `IRepository` impls returning `Result<T>`.
- `core/{config,error,format,network,router,theme,utils}` — env, app constants, `CurrencyFormatter`, go_router config, M3 theme.

Entry: [lib/main.dart](lib/main.dart) → [lib/app.dart](lib/app.dart) (MaterialApp.router; pulls `locale` from `localePrefProvider` and `themeMode` from `themeModePrefProvider`, both derived from `profileProvider`). Router: [lib/core/router/app_router.dart](lib/core/router/app_router.dart).

Backend lives in the `supabase/` **git submodule**, pointing at [bagistruk-supabase](https://github.com/alamaby/bagistruk-supabase):
- [supabase/functions/process-receipt/index.ts](supabase/functions/process-receipt/index.ts) — Deno Edge Function. **Reads `llm_configs` table** (priority-ordered, `is_active=true`) and rotates providers on `429/5xx/408`. `model_name` and `api_key` always come from the row, never hardcoded.
- `supabase/migrations/` — Postgres schema + RLS + the `bills` insert rate-limit trigger.
- `supabase/templates/` — branded HTML email templates copied into the Supabase Dashboard.

See the gotcha below for the submodule workflow.

## Non-obvious gotchas

- **LLM config is data, not code.** To rotate keys/models or add a new OpenAI-compatible provider, `INSERT INTO llm_configs ...` and bump priority. Only add a `case` in the Edge Function dispatcher for providers with a custom wire format. See [PROJECT_SUMMARY.md §5–§7](PROJECT_SUMMARY.md).
- **`SECURITY DEFINER` Postgres functions need `SET search_path = ''` and fully-qualified `public.<table>`.** Otherwise they break for anonymous sign-up — see [supabase/migrations/20260502090000_fix_ensure_profile_search_path.sql](supabase/migrations/20260502090000_fix_ensure_profile_search_path.sql) for the exact incident.
- **`bills` insert rate-limit trigger** enforces 30/hour and 200/day per `owner_id` and raises `P0001`. Surface a friendly message; do not auto-retry. `service_role` bypasses (admin/seed only).
- **Supabase CLI token lives in `.env.local` only.** `SUPABASE_ACCESS_TOKEN` (prefix `sbp_`) must never go into `.env` ([pubspec.yaml](pubspec.yaml) bundles `.env` into the APK/AAB). Always invoke the CLI via `scripts/supabase-with-token.ps1`, which parses just that one key and injects it as process env without printing it. Real key values must never appear in chat, logs, or markdown.
- **`supabase/` is a git submodule** pointing to [github.com/alamaby/bagistruk-supabase](https://github.com/alamaby/bagistruk-supabase). Initial clone needs `--recurse-submodules` or `git submodule update --init` after clone. To edit anything under `supabase/`, work inside the submodule: `cd supabase && git checkout -b feat/x && ... && git commit && git push`. Then bump the pointer from the parent: `cd .. && git add supabase && git commit -m 'chore: bump supabase submodule pointer'`. Do not stage `supabase/` files from the parent repo -- content lives in the submodule.
- **Code generation is required.** After touching anything `@freezed`, `@JsonSerializable`, or `@riverpod`, re-run `build_runner` with `--delete-conflicting-outputs`. Generated `*.g.dart` / `*.freezed.dart` are excluded from analyzer ([analysis_options.yaml](analysis_options.yaml)) and must not be edited by hand.
- **Strict analyzer.** `strict-casts`, `strict-inference`, `strict-raw-types`, `avoid_print` are all on — use `package:logger`, not `print`.
- **`custom_lint` / `riverpod_lint` are intentionally omitted** from `dev_dependencies` — their transitive `analyzer_plugin 0.12.0` doesn't compile against analyzer 7.x. Don't re-add until the ecosystem catches up. Comment in [pubspec.yaml](pubspec.yaml) explains why.
- **`build.yaml`** sets `field_rename: snake` and `include_if_null: false` for `json_serializable`, and `provider_family_name_suffix: Family` for `riverpod_generator`. Match those conventions on new DTOs/providers.

## Localization

ARB source of truth is [lib/l10n/app_id.arb](lib/l10n/app_id.arb) (Bahasa Indonesia); [lib/l10n/app_en.arb](lib/l10n/app_en.arb) is the English translation. Generated [lib/l10n/generated/app_l10n.dart](lib/l10n/generated/app_l10n.dart) is rebuilt by `flutter pub get` — never edit it. Use `AppL10n.of(context).<key>`. PROJECT_SUMMARY §12 lists the screens that still have hardcoded Indonesian strings to migrate.
- **Device fingerprint is layered.** Anonymous anti-abuse uses an HMAC over request headers. `v1` was IP + UA + `x-client-info` + Accept-Language; `v2` (see `lib/data/services/device_fingerprint_service.dart`) adds 9 coarse non-PII signals — Android version/SDK/brand/model/hardware, screen size (logical px), device pixel ratio, and `DateTime.now().timeZoneName`. The Edge Function prefers `v2` when any of those headers is present and falls back to `v1` otherwise, so users mid-upgrade keep their anonymous device quota. If you add a new signal, keep the contract in `DeviceFingerprintHeaders` and the matching `_V2_HEADER_NAMES` block in the Edge Function in sync.
- **Eager anonymous sign-in (with `currentSession == null` guard).** [lib/main.dart](lib/main.dart) calls `signInAnonymously()` after `Supabase.initialize()` only when there is no persisted session. This guarantees the legal-acceptance gate fires on cold start instead of interrupting the user mid-flow (e.g. after they've already picked photos on the scan tab). Persisted email sessions are still preserved because the guard short-circuits before the sign-in call. If you need a new auth-gated action site, prefer reading the existing session via [`IAuthRepository.ensureSignedIn()`](lib/data/datasources/auth_remote_datasource.dart) rather than calling `signInAnonymously()` again -- the main.dart call is a one-shot bootstrap. See [TODO_EMAIL_CONFIRMATION_SIDE_EFFECTS.md](TODO_EMAIL_CONFIRMATION_SIDE_EFFECTS.md) for the residual side effects (marketing opt-in / welcome marker stamped before email confirmation) that still need refactoring.
- **Scan draft lives in a provider, not widget state.** Picked photos are held by [`scanDraftProvider`](lib/presentation/ocr/providers/scan_draft_notifier.dart) (`keepAlive: true`) instead of `_images` in `_ReceiptCaptureScreenState`. This is so a redirect to a top-level route like `/legal-acceptance` (which unmounts the shell branch) does not lose the user's work. If you add a new top-level screen that might be entered from the scan tab with a draft, be aware that the draft persists until the user submits the scan or you call `scanDraftProvider.notifier.clear()`.
