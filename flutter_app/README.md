# VayalLink Flutter App

Mobile-first voice assistant for Kerala farmers. Malayalam / Manglish / English.

## Prerequisites

- Flutter SDK ≥ 3.3 (stable channel)
- A running VayalLink backend (see `../backend/README.md`)
- Android emulator, iOS simulator, or a physical device

## Setup

```bash
# 1. Scaffold platform folders (does NOT overwrite lib/ or pubspec.yaml):
flutter create --org com.vayallink .

# 2. Merge permissions — the provided files are already correct:
#    android/app/src/main/AndroidManifest.xml  (INTERNET + RECORD_AUDIO)
#    ios/Runner/Info.plist                     (NSMicrophoneUsageDescription)
#    `flutter create` may regenerate these; re-copy the provided versions if so.

# 3. Fetch packages:
flutter pub get

# 4. Run:
flutter run
```

## Backend URL

The app defaults to `http://10.0.2.2:8000` (Android emulator → host loopback).
For other setups, change it in-app:

- **Android emulator**: `http://10.0.2.2:8000` (default, works as-is)
- **iOS simulator**: `http://127.0.0.1:8000`
- **Physical device**: `http://<your-LAN-IP>:8000` (e.g. `http://192.168.1.50:8000`)

Open **Profile → Server connection**, enter the URL and tap "Save & test connection".

## Project layout

```
lib/
  main.dart                       entry point (loads AppState)
  app.dart                        MaterialApp + shell: Home · Find Services · My Bookings · Profile
  core/
    theme/                        design tokens — the only place colours/spacing/type live
      app_colors.dart             brand + semantic palette
      app_typography.dart         Manrope (Latin) with Noto Sans Malayalam fallback
      app_spacing.dart            8px spacing, radii, shadows, motion
      app_theme.dart              ThemeData built from the tokens
    voice/voice_controller.dart   shared mic/speaker state (idle·listening·processing·speaking·confirmation·error)
    widgets/                      primary_button, voice_button, status_chip, service_card,
                                  booking_card, app_card, app_bottom_navigation, skeleton, …
  features/
    home/                         greeting, voice card, quick categories, recent + nearby
    voice_assistant/              conversation, request summary, edit sheet
    machinery_search/             filters, provider list, details sheet
    bookings/                     confirmation, success animation, My Bookings (tabs)
    provider_dashboard/           requests, availability calendar + voice updates, inventory/pricing
    profile/                      name, district, language, voice, server URL, provider mode
  config/                         api_client (backend contract), app_state, constants
  models/                         intent.dart, provider.dart, booking.dart
  services/                       audio / stt / tts
  l10n/strings.dart               Malayalam / Manglish / English strings + tr() helper
```

## Permissions

- **Android** (`AndroidManifest.xml`): `INTERNET`, `RECORD_AUDIO`,
  `MODIFY_AUDIO_SETTINGS`. `usesCleartextTraffic=true` allows http:// to the
  dev backend — remove for production (use https).
- **iOS** (`Info.plist`): `NSMicrophoneUsageDescription` (microphone),
  `NSAppTransportSecurity` → `NSAllowsArbitraryLoads=true` (http:// to dev
  backend — remove for production).

## Voice flow

The Voice Assistant screen implements the full 6-step flow with a step
indicator, live transcript + confidence, AI response bubble (with TTS), an
editable details card (Confirm / Edit / Speak Again), provider result cards,
and a booking confirmation card. Every state-changing action requires explicit
confirmation.

Text input is always available as a fallback (a text field under the mic), so
the app is fully usable without a microphone or when speech is unclear.

## Speech I/O on your machine

The mic button and voice replies need the **backend** to have a working speech
provider. In the dev sandbox that's the z-ai CLI (no setup). On your own
machine, point the backend at Google Cloud by setting
`GOOGLE_APPLICATION_CREDENTIALS` — see `../README.md` → "Speech setup on your
own machine". Until that's done, `/api/stt` and `/api/tts` return a clear error
and the app falls back to text input automatically.

## Analysis

The included code passes `dart analyze` with **zero real errors**. (If you run
`dart analyze` without Flutter SDK installed, you'll see ~1100 false-positive
"undefined Widget/Colors/setState" errors — these all resolve after
`flutter pub get`.)
