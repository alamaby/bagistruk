# BagiStruk

<p align="center">
  <img src="assets/images/app_logo.png" alt="BagiStruk app logo" width="128">
</p>

[![Flutter](https://img.shields.io/badge/Flutter-stable-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Dart](https://img.shields.io/badge/Dart-3.11.5%2B-0175C2?logo=dart&logoColor=white)](https://dart.dev)
[![License](https://img.shields.io/github/license/alamaby/bagistruk)](LICENSE)
[![Build Play Store AAB](https://github.com/alamaby/bagistruk/actions/workflows/playstore.yml/badge.svg)](https://github.com/alamaby/bagistruk/actions/workflows/playstore.yml)

**BagiStruk** is a Flutter app that splits bills from receipt photos. Snap one or more receipts, let the AI extract every line item, review and edit the results, then assign items to participants — tax and service charges are distributed proportionally.

## Project Status

BagiStruk is in active development and preparing for Google Play internal testing. See [TODO.md](TODO.md) for the current release-readiness checklist.

## Screenshots

Placeholder assets are included so the README and Play Store listing can be filled in consistently once final screenshots are captured.

| Scan receipts | Review bill | Split items | Track settlement |
|---------------|-------------|-------------|------------------|
| <img src="docs/assets/screenshots/scan-receipt.svg" alt="Scan receipts placeholder" width="180"> | <img src="docs/assets/screenshots/review-bill.svg" alt="Review bill placeholder" width="180"> | <img src="docs/assets/screenshots/split-bill.svg" alt="Split bill placeholder" width="180"> | <img src="docs/assets/screenshots/settlement.svg" alt="Settlement placeholder" width="180"> |

---

## Features

- **Receipt OCR** — Upload one or multiple receipt photos. Items, prices, quantities, merchant name, and receipt date are extracted automatically via a multi-provider LLM pipeline (Gemini, OpenRouter, NvidiaNIM with priority-ordered failover).
- **Review & Edit** — Every extracted item is editable before saving: name, quantity (supports decimals for weight/volume), and price. Tax and service amounts are pre-filled from the receipt and can be adjusted.
- **Bill Splitting** — Assign items to participants. Tax and service are distributed proportionally based on each participant's subtotal share.
- **Settlement Loop** — After splitting, a dedicated detail screen tracks per-participant payment status with optimistic toggles. When everyone has paid, the bill is auto-marked settled.
- **Anonymous-first Auth** — Sessions persist across restarts (supabase_flutter local storage). On cold start, [lib/main.dart](lib/main.dart) performs eager anonymous sign-in guarded by `currentSession == null`, so the legal-acceptance gate fires on startup while any previously-restored email session is never overwritten. Users can promote an anonymous account to a full email account without losing their bill history. Anonymous users get a generic locale-aware label ("Saya" / "Me") and cannot edit their display name — this nudges them to register if they want personalization.
- **Profile & Settings** — Change display name, default currency, app language, and theme (light / dark / system) from the dedicated Settings tab. Persisted per user account in the `profiles` table. Anonymous users see a "Create Permanent Account" CTA; authenticated users can reset their password or log out.
- **Per-bill currency** — Bills snapshot their ISO currency at save time, so changing the default currency later does not re-label older bills. Plus users can override currency per bill during review, with support for ASEAN currencies plus INR, JPY, CNY, USD, EUR, GBP, RUB, BRL, MXN, AUD, and SAR.
- **About page** — Dedicated screen with app version (via `package_info_plus`), author info, and link tiles to website / GitHub / LinkedIn / Buy Me a Coffee / Saweria / Patreon. Reachable from the Settings tab.
- **Locale-aware OCR** — User's `default_currency` is sent with each scan so the Edge Function can guide the LLM with the right number-format convention (e.g. for Indonesian / European receipts, `.` is a thousand separator, not a decimal). Server-side post-processing reconstructs integer prices for zero-decimal currencies (IDR, JPY, KRW, VND, CLP, ISK, HUF, TWD), and a client-side safety-net banner warns the user if any extracted price still has a fractional part for a zero-decimal currency.
- **Multi-language** — Full UI localization in Bahasa Indonesia and English. Switch instantly from Settings without restarting the app.
- **Theme** — Light, dark, and system-follow modes. Applied globally and persisted in the user profile.
- **Offline-safe keys** — All LLM API keys are stored server-side in Supabase. No keys are bundled in the app or exposed to the client.
- **Rate-limited inserts** — Database-level trigger enforces 30 bills/hour and 200 bills/day per user to prevent abuse.

---

## Tech Stack

| Layer | Technology |
|-------|-----------|
| Mobile | Flutter stable, Dart 3.11.5+ |
| State management | Riverpod 3 (code-gen), Freezed 3 |
| Navigation | go_router 14 |
| UI utilities | flutter_screenutil, flutter_animate, Lottie |
| Backend | Supabase (Postgres + RLS, Auth, Edge Functions / Deno) |
| LLM | Gemini, OpenRouter, NvidiaNIM — provider config stored in DB |
| Localization | flutter_localizations + ARB gen-l10n (ID / EN) |
| Ads | Google Mobile Ads / AdMob, feature-flagged with `ADS_ENABLED` |

---

## Repository Layout

The `supabase/` directory is a [git submodule](https://git-scm.com/book/en/v2/Git-Tools-Submodules) pointing to the separate [bagistruk-supabase](https://github.com/alamaby/bagistruk-supabase) repository. It holds all Supabase artifacts: Edge Functions (Deno), SQL migrations, RLS policies, and branded email templates.

**Clone with submodules enabled:**

```bash
git clone --recurse-submodules https://github.com/alamaby/bagistruk.git
```

If you already cloned without submodules, fetch the contents:

```bash
git submodule update --init --recursive
```

To pull the latest backend changes later:

```bash
git submodule update --remote supabase
```

Editing anything under `supabase/` happens in the submodule repo, not this one. See the [bagistruk-supabase README](https://github.com/alamaby/bagistruk-supabase#workflow) for the end-to-end workflow.

---

## Quick Start

### Prerequisites

- Flutter stable with Dart SDK 3.11.5+
- Supabase CLI
- A [Supabase](https://supabase.com) project
- At least one LLM provider API key (Gemini recommended)

### 1. Environment

```bash
cp .env.example .env
# Fill in your values:
# SUPABASE_URL=https://<project>.supabase.co
# SUPABASE_PUBLISHABLE_KEY=<sb_publishable-key>
# (fallback) SUPABASE_ANON_KEY=<anon-key, kept for old builds)
# AUTH_EMAIL_REDIRECT_TO=bagistruk://auth/callback
# ADS_ENABLED=false
```

### 2. Database schema

```bash
supabase db push
```

### 3. LLM provider

Insert at least one active default row into `llm_configs`:

```sql
INSERT INTO llm_configs (
  provider_name,
  api_key,
  base_url,
  model_name,
  priority,
  is_active,
  route_scope,
  fallback_policy
)
VALUES (
  'gemini',
  '<YOUR_GEMINI_API_KEY>',
  'https://generativelanguage.googleapis.com',
  'gemini-2.0-flash',
  1,
  true,
  'default',
  'retryable_only'
);
```

Example Nvidia fallback:

```sql
INSERT INTO llm_configs (
  provider_name,
  api_key,
  base_url,
  model_name,
  priority,
  is_active,
  route_scope,
  fallback_policy
)
VALUES (
  'nvidia',
  '<YOUR_NVIDIA_API_KEY>',
  'https://integrate.api.nvidia.com/v1',
  'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning',
  3,
  true,
  'default',
  'retryable_only'
);
```

Use `route_scope = 'plus_priority'` for a key/model that Plus users should try
before the default chain. Use `route_scope = 'experiment'` together with
`llm_user_overrides` to route one selected app user to a provider/model test
without exposing provider selection in the client.

See [PROJECT_SUMMARY.md §5](PROJECT_SUMMARY.md) for adding fallback providers.

### 4. Enable Anonymous Sign-In

In your Supabase Dashboard: **Authentication → Providers → Anonymous Sign-Ins → Enable**

Without this, inserts into `bills` will be rejected by Row Level Security.

### 5. Configure Supabase Auth Email Links

In Supabase Dashboard, open **Authentication -> URL Configuration**:

- Set **Site URL** to a public app/support URL such as `https://bagistruk.vercel.app`, not `localhost`.
- Add `bagistruk://auth/callback` to **Redirect URLs**.
- If you override `AUTH_EMAIL_REDIRECT_TO`, add that exact value to **Redirect URLs** too.

The Flutter app passes `AUTH_EMAIL_REDIRECT_TO` for email confirmation, email
change confirmation, resend, and password reset links. Android and iOS register
the `bagistruk://auth/callback` scheme so the Supabase link can return to the
installed app after verification.

For production email delivery, configure Supabase Auth custom SMTP with Resend
and copy the branded HTML templates from `supabase/templates/`. See
[`docs/supabase-auth-email.md`](docs/supabase-auth-email.md).

### 6. Enable Google Sign-In

In Google Cloud Console, create OAuth clients for:

- Web application: put this value in `.env` as `GOOGLE_WEB_CLIENT_ID`.
- Android: package name `com.alamaby.bagistruk`, with every debug/release SHA-1 fingerprint used to install the app. The Android client ID is not bundled in `.env`, but Google still needs it registered for native sign-in.
- iOS: bundle id `com.alamaby.bagistruk`, then put the client id in `.env` as `GOOGLE_IOS_CLIENT_ID`.

In Supabase Dashboard: **Authentication → Providers → Google → Enable**, then add the Google web OAuth client id and secret.

On iOS, also add `CFBundleURLTypes` to `ios/Runner/Info.plist` using the `REVERSED_CLIENT_ID` from Google's iOS client config.

If Android shows "Google Sign-In dibatalkan" right after choosing an account,
check the Android OAuth package name/SHA-1 for the build you installed and the
web client ID used in `GOOGLE_WEB_CLIENT_ID`; Credential Manager can report
some configuration errors as a canceled sign-in.

### 7. Deploy the Edge Functions

Use the token helper (reads `SUPABASE_ACCESS_TOKEN` from gitignored `.env.local` without printing it):

```powershell
& "scripts/supabase-with-token.ps1" functions deploy process-receipt
& "scripts/supabase-with-token.ps1" functions deploy delete-account
& "scripts/supabase-with-token.ps1" functions deploy inactive-user-cleanup --no-verify-jwt
```

Function-level settings (such as JWT verification defaults) are tracked in `supabase/config.toml`.

The `delete-account` function requires an authenticated user JWT and uses secret key (SUPABASE_SECRET_KEYS, service_role) server-side to delete the user's bills before
deleting the Supabase Auth user.

The `inactive-user-cleanup` function is intended for Supabase Cron. It uses secret key (SUPABASE_SECRET_KEYS, service_role) server-side, optionally sends reminders with Resend
(`RESEND_API_KEY`, `INACTIVE_REMINDER_FROM`), excludes registered users with an
active Plus entitlement from inactivity cleanup, uses the later of last app
activity and latest Plus entitlement end as the cleanup baseline after Plus
ends, deletes eligible user bills first, then soft-deletes expired Auth users.
If `INACTIVE_CLEANUP_SECRET` is set, invoke it with the `x-cleanup-secret`
header from Cron.

### 8. Code generation & run

```bash
flutter pub get   # also triggers flutter gen-l10n (ARB → Dart)
dart run build_runner build --delete-conflicting-outputs
flutter run
```

---

## How to Use

1. **Open the app** — your previous session is restored if you have one; otherwise [lib/main.dart](lib/main.dart) eagerly creates an anonymous session (`currentSession == null` guard) so startup gates evaluate immediately.
2. **Tap the camera button** on the home screen to pick one or more receipt photos from your gallery.
3. **Tap Scan** — an anonymous session is created on the fly if needed, then images are sent to the OCR pipeline.
4. **Review the results** — check extracted items, adjust quantities or prices if needed, and set tax/service amounts.
5. **Add participants** — enter the names of people splitting the bill.
6. **Assign items** — mark which items each participant ordered.
7. **Save** — totals per participant (including their share of tax/service) are calculated and stored.
8. **Track settlement** — on the bill detail screen, toggle each participant's payment status. The bill auto-marks as settled when all participants are paid.
9. *(Optional)* **Open the Settings tab** — tap the person icon in the bottom nav. Change your display name, default currency, language, or theme. Tap "Create Permanent Account" to promote your anonymous session to a full email account and keep all your bills.

---

## Release Build (Google Play Store)

The Android release build targets `compileSdk = 36` / `targetSdk = 36`, uses R8 minification, and is distributed to Google Play as an App Bundle.

- Release guide: [docs/release-play-store.md](docs/release-play-store.md)
- Release readiness checklist: [TODO.md](TODO.md)
- GitHub Actions workflow: [Build Play Store AAB](.github/workflows/playstore.yml)

---

## Links

- [License](LICENSE)
- [Privacy Policy](https://bagistruk.vercel.app/privacy)
- [Terms of Service](docs/terms-of-service.md)
- [Release TODO](TODO.md)
- [Technical Documentation](PROJECT_SUMMARY.md)

## Contributing

This repo is currently maintained as a focused personal project. Issues and small, well-scoped pull requests are welcome; please avoid committing secrets, generated credentials, or local `.env` files.

---

## Full Technical Documentation

See [PROJECT_SUMMARY.md](PROJECT_SUMMARY.md) — architecture diagrams, database schema, Edge Function lifecycle, Flutter layer flow, LLM provider configuration, and troubleshooting.
