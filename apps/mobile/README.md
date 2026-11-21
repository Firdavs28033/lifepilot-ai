# LifePilot AI — Mobile (Flutter)

Feature-first Flutter app. Phase 01 contains only the foundation screen.

## First-time setup

Android and iOS platform folders are generated (Flutter 3.50.1). After cloning:

```bash
cd apps/mobile
flutter pub get
flutter gen-l10n
```

Material and Cupertino widgets come from the `material_ui` / `cupertino_ui`
packages (Flutter >= 3.47 deprecated `package:flutter/material.dart`). Import
`package:material_ui/material_ui.dart`, not `package:flutter/material.dart`.

Android debug builds allow cleartext HTTP (`android/app/src/debug/AndroidManifest.xml`)
so the emulator can reach `http://10.0.2.2:8000`; release builds stay HTTPS-only.

## Run

```bash
flutter run --dart-define=APP_ENV=development --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

| Target            | `API_BASE_URL`                         |
|-------------------|----------------------------------------|
| iOS simulator     | `http://127.0.0.1:8000`                |
| Android emulator  | `http://10.0.2.2:8000`                 |
| Physical device   | Not supported with the localhost-only Docker binding; use a tunnel or a staging server over HTTPS. |

Android blocks cleartext HTTP by default. For local development only, add
`android:usesCleartextTraffic="true"` to the **debug** manifest
(`android/app/src/debug/AndroidManifest.xml`), never the main one.

## Checks

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

## Structure

```
lib/
  main.dart                 entry point (ProviderScope)
  app/                      MaterialApp.router + GoRouter
  core/                     cross-feature foundation
    app_info/               app version
    config/                 --dart-define environment
    l10n/                   supported locales + locale controller
    network/                Dio-based ApiClient, ApiException
    theme/                  color, typography, spacing tokens; light/dark themes
    widgets/                LoadingView, ErrorView, ResponsiveBody
  features/
    foundation/             Phase 01 placeholder screen
      data/                 backend status repository + providers
      presentation/         FoundationScreen
  l10n/                     ARB files (en template, uz, ru); generated/ is git-ignored
```
