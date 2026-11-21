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

Android blocks cleartext HTTP by default; the **debug** manifest already enables it for
local development. The main (release) manifest does not.

First launch shows onboarding. To see it again, clear the app's data
(Android: Settings → Apps → LifePilot AI → Storage → Clear data).

### Local data (offline-first)

Tasks, goals (with milestones) and habits (with daily records) are stored on the device in
SQLite (`lifepilot.sqlite`, app-private storage) through Drift. Everything works without
internet or an account. Data is **not synced or backed up** yet: uninstalling the app or
clearing its storage deletes it. Preferences stay in `shared_preferences`.
See `docs/DATABASE_SCHEMA.md` (section A).

After changing tables in `lib/core/data/app_database.dart`:

```bash
dart run build_runner build
dart format .
dart run drift_dev make-migrations
```

## Checks

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

## Structure

```
lib/
  main.dart                 entry point (loads preferences, ProviderScope)
  app/                      MaterialApp.router, GoRouter, AppShell (bottom bar / rail)
  core/
    app_info/               app version
    config/                 --dart-define environment
    l10n/                   locales, locale controller, LifeFormat (dates, numbers, times)
    network/                Dio-based ApiClient, ApiException
    data/                   Drift database (tables, migrations), codecs, ids, persisted controllers
    preferences/            PreferencesStore, AppPreferences, shared preference controls
    routing/                AppRoutes (every path)
    theme/                  color, typography, spacing, radius, motion tokens; themes
    time/                   clockProvider, date helpers, local ids
    ui/                     component library (Life* widgets) — import ui.dart
  features/<name>/          domain · data · application · presentation · <name>.dart (public API)
    onboarding, today, planner, goals, habits, coach, insights, profile,
    notifications, foundation (system status)
  l10n/                     ARB files (en template, uz, ru); generated/ is git-ignored
```
