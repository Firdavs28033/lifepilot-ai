# Development Status

_Last updated: 2026-11-22 — Prompt 006.2 (Telegram authentication), implemented, not committed. Prompt 006.1 committed as `1ca7374`._

Legend: **Implemented** (built, and verified where stated) · **Planned** · **Deferred** ·
**Blocked** (cannot proceed or cannot be verified in the current environment).

## Phase 05 summary — Cloud synchronization & multi-device

Design: `SYNC_ARCHITECTURE.md`, `SYNC_PROTOCOL.md`, `CONFLICT_RESOLUTION.md`; schema:
`DATABASE_SCHEMA.md`; controls: `SECURITY.md` §3a–3b; threats T23–T30; decisions 38–46.
Baseline before changes: Phase 04 commit `8edd9fa` re-verified (backend 109 passed, Flutter
198 passed, analyze clean); one Phase 04 defect found and fixed (integration tests did not
reset Redis rate-limit counters between runs). **Not committed.** No phone was used.

### Phase 05 acceptance criteria

| # | Criterion | Status |
|---|-----------|--------|
| 1 | Guest mode remains functional | Met (guest records no operations, never syncs; existing tests pass) |
| 2 | Account workspaces remain isolated | Met (owner binding, account-bound tokens; mobile scenario D, flow tests) |
| 3 | Supported entities synchronize | Met (tasks, goals, milestones, habits, records; API + mobile engine tests) |
| 4 | Offline changes survive restarts | Met (durable outbox, reopen test) |
| 5 | Push idempotent | Met (API, concurrent PostgreSQL, lost-response mobile test) |
| 6 | Incremental pull does not skip changes | Met (PostgreSQL concurrent writer/reader test; lock mutation fails it) |
| 7 | Multiple clients per account | Met (API, PostgreSQL, mobile two-device scenarios) |
| 8 | Concurrent conflicts handled safely | Met (explicit conflicts, user choice, auto-merge of identical edits) |
| 9 | Deletions propagate | Met |
| 10 | No silent resurrection | Met (tombstone version rule) |
| 11 | Guest import needs explicit consent | Met (consent screen, copied data, idempotent) |
| 12 | Export includes synchronized data | Met (`lifepilot.account-export.v2`) |
| 13 | Account deletion prevents restoration | Met (scenario E on API, PostgreSQL, mobile, live container) |
| 14 | No cross-account exposure detected | Met within tests (`test_cross_account_*`, FK test, scenario D) |
| 15 | Existing and new tests pass | Met (see checks) |
| 16 | Flutter analysis clean | Met |
| 17 | Android debug APK builds | Met |
| 18 | Documentation complete | Met |
| – | Real-device verification | Done on the Galaxy S25 Ultra (see on-device test) |
| – | Local database encryption | **Blocked / release blocker** (not implemented) |

### Phase 05 checks executed (2026-11-21, this session)

| Check | Result |
|-------|--------|
| Backend `ruff check` / `ruff format --check` | Pass / pass (59 files) |
| Backend `pytest` (unit/API) | **140 passed**, 16 skipped (integration, by design) |
| `pytest -m integration` (Docker PostgreSQL 16.6 + Redis 7.4) | **16 passed** (stable over repeated runs) |
| Alembic `upgrade head`, `check`, `downgrade 0001` + `upgrade head` (dev DB); `check` (integration DB) | Pass |
| Mutation checks: no version check, unscoped pull, no idempotency, tombstone resurrection, no per-user lock (PostgreSQL), pull overwriting pending edits, random record ids, guest recording, no base chaining | Every mutation failed the relevant tests; code restored |
| `docker compose config --quiet`; backend image rebuilt; `/health/ready` | Pass; database ok, redis ok |
| Live smoke test (container): push → replay `already_applied` → second device pull → export v2 → delete account → stale push 401 | Pass (test account deleted) |
| `flutter pub get`, `dart format --set-exit-if-changed`, `flutter analyze` | Pass, 0 changed, no issues |
| `flutter test` | **230 passed** (incl. drift v1→v2 migration + data integrity, 22 engine tests, 5 sync UI tests) |
| `flutter build apk --debug` | Built; merged manifest contains the backup/extraction rules |

### Phase 05 on-device test (Galaxy S25 Ultra, SM-S938B, user-authorized, 2026-11-21)

Debug APK installed over the Phase 03 build (data kept), local backend via `adb reverse
tcp:8000`, second device simulated through the sync API with the same test account.

| Check | Result |
|-------|--------|
| Drift v1 → v2 upgrade on real data | Pass: task, habit (streak), goal and milestone kept |
| Guest mode | Pass: "Local only", nothing sent |
| Register + sign-in against the local server | Pass |
| First sign-in with guest data → choice dialog → consent screen → import | Pass: 1 task, 1 goal (+ milestone), 1 habit (+ record) uploaded in parent-first order |
| Second device → phone (Sync now) | Pass: task appeared, daily progress updated |
| Phone → server (debounced automatic push) | Pass: uploaded within ~2 s |
| Offline status | Pass: "Offline", "1 change waiting", changes kept |
| Conflict (offline phone edit vs. server rename) → conflict screen → "use the other version" | Pass |
| Deletion on second device → app resumed → task removed | Pass (foreground trigger) |
| Account workspace path | `files/accounts/…sqlite` (matches the backup exclusion) |
| Sign-out → guest data only; sign-in → account workspace without dialog | Pass |
| Reinstall with a signed-in session | Pass: session and account workspace kept |

Found on the device and fixed (re-verified on the device):
- "Sync now" after reconnecting waited for the retry backoff; manual sync and returning to
  the app now send waiting operations at once (`SyncStore.makePendingDue`, new test).
- The guest card still said sync would come "in a later update" (en/uz/ru updated).

Observations: the app language and theme changed twice during testing without any
automation input (someone used the phone at the same time); the stored values persist
correctly across restarts, so no defect was found. Today's greeting uses the device's guest
display name while Profile shows the account's (empty) display name — minor inconsistency,
not changed. Samsung Pass offered to save the test login; it was dismissed ("Cancel").

### Phase 05 bugs found and fixed during the phase

- Phase 04: integration tests failed on re-run (rate-limit counters in Redis db 15 persisted).
- Sync run never finished in widget tests: the engine awaited the first event of a watch
  stream; replaced with a direct query.
- Chained edits (an edit made while the previous operation's answer was lost) were sent in
  the same batch and conflicted with themselves; now one operation per entity per batch.
- Account deletion's local-workspace removal used `path_provider` directly; made injectable.

### Phase 05 tests changed by design

- Milestone sort order is no longer unique (schema v2) — database test updated.
- Phase 04 "use with my account" (re-assigning the guest file) replaced by consent-based
  import — registry, controller and flow tests updated accordingly.
- Expected tables, export format (`v2`) and Alembic head (`0002`) assertions updated.

### Phase 05 dependencies

Mobile: `crypto: ^3.0.8` (SHA-1 for uuid5; previously transitive). Backend: none added.

### Phase 05 known issues & limitations

1. **Release blocker:** local workspaces are not encrypted (SQLCipher not implemented).
2. No background sync; foreground triggers only (start, restore, resume, local change,
   manual, retry timer). No connectivity plugin: failed requests are the reconnection signal.
3. Tombstone/operation-log purge (90 days) is implemented but not scheduled.
4. Tombstoned content remains on the server until purge.
5. Milestone and habit-record conflicts are resolved per item; there is no field-level merge.
6. iOS is not built or verified (Keychain, data protection, backup exclusion of `accounts/`).
7. Workspaces created before Phase 05 (root directory) are still included in Android backups.
8. Backup exclusion rules are configured but an actual backup/restore was not performed on the device.
9. Real multi-device testing used simulated clients (API, PostgreSQL, in-memory fake
   server on mobile), not two physical phones.

## Phase 04 summary — Identity, authentication & security

Optional accounts on top of the guest-first app. Design: `AUTHENTICATION.md`; threats:
`THREAT_MODEL.md`; controls: `SECURITY.md` §3; schema: `DATABASE_SCHEMA.md` §B; provider
setup: `EXTERNAL_IDENTITY_SETUP.md`; decisions 28–37 in `ARCHITECTURE.md`.
**Not committed** (awaiting approval). No phone was used in this phase.

### Phase 04 status

| Area | Status |
|------|--------|
| Register (generic 202), email verification codes, resend | Implemented + tested |
| Login, 15-min JWT, refresh rotation, replay detection, 409 race window | Implemented + tested (SQLite unit tests + real PostgreSQL concurrency test) |
| Logout, logout-all, sessions list/revoke (own only) | Implemented + tested |
| Forgot / reset / change password with session revocation | Implemented + tested |
| `GET`/`PATCH /users/me`, export (`lifepilot.account-export.v1`), delete account | Implemented + tested |
| Rate limits (per IP / per account), trusted-proxy rule, no enumeration | Implemented + tested (in-memory and real Redis) |
| Security audit events (no secrets), anonymised on deletion | Implemented + tested; 180-day purge **Planned** |
| Email: capture (dev/test), SMTP, disabled | Capture implemented + tested; **SMTP Blocked: not tested with a real provider** |
| Google / Apple sign-in | **Configuration-blocked**: verifier tested with local keys only; endpoint answers 503; app shows "Not available yet" |
| Alembic revision 0001 (8 identity tables) | Implemented; upgrade, check and downgrade/upgrade verified on PostgreSQL 16 |
| Mobile secure storage, auth interceptor, single-flight refresh, offline badge | Implemented + tested (store double; Keystore itself **not device-verified**) |
| Mobile screens: welcome, sign in, register, verify, forgot, reset, sessions, change password, account data | Implemented + widget-tested (en; ru at 200% text on 320 dp) |
| Per-account local workspaces + first-sign-in choice | Implemented + tested (file-backed SQLite in tests) |
| Android backup exclusion of credentials | Implemented; present in merged debug manifest; **not device-verified** |
| Local database encryption (SQLCipher) | **Deferred** (reviewed; OS sandbox + device encryption only) |

### Phase 04 checks executed (2026-11-21, this session)

| Check | Result |
|-------|--------|
| `ruff check .` / `ruff format --check .` (backend) | Pass / pass (41 files) |
| `pytest` (backend unit/API, no services needed) | **109 passed**, 7 skipped (integration, by design) |
| `pytest -m integration` against Docker PostgreSQL 16.6 + Redis 7.4 (`lifepilot_integration` DB, Redis db 15) | **7 passed** |
| `alembic upgrade head` / `alembic check` / `downgrade base` + `upgrade head` (dev DB) | Pass / "No new upgrade operations detected" / pass |
| Mutation checks (remove BOLA scope, nonce check, replay revocation) | Each made the relevant tests fail; code restored |
| `docker compose config --quiet`; backend image rebuilt; `/health/ready` | Pass; database ok, redis ok |
| Live smoke test on the rebuilt container: register 202 → login 200 → delete 204 → login 401 | Pass (test account removed) |
| `.env.example` placeholders satisfy startup validation (CI compose job) | Pass (`security_config_errors() == []`) |
| `dart format --output=none --set-exit-if-changed lib test` | Pass (0 changed) |
| `flutter analyze` | No issues |
| `flutter test` | **198 passed** (161 existing + 37 new) |
| `flutter build apk --debug` | Built `app-debug.apk`; merged manifest contains `fullBackupContent` and `dataExtractionRules` |

### Phase 04 bugs found and fixed during the phase

- OpenAPI generation failed (class-based dependency with postponed annotations); replaced by a
  factory dependency. Caught by the existing `/openapi.json` test.
- `structlog` reserved keyword `event` collided with an audit log field (500 on register).
- Provider "Not available yet" badge, offline "Retry" and session "Sign out" trailing widgets
  overflowed `ListTile` at 200% text on 320 dp (Russian); moved to subtitles / icon buttons.

### Phase 04 tests changed (behaviour changed by design)

- `test_metadata_has_naming_convention_and_no_tables` → `…_and_only_identity_tables`: Phase 04
  adds exactly the eight identity tables (asserted by name).
- `test_api_docs_disabled_in_production`: production settings now must use a non-capture email
  transport and the Redis limiter (startup validation), so the test sets them.
- `conftest.make_settings` gains clearly fake test keys (`TEST_SIGNING_KEYS`,
  `TEST_TOKEN_HASH_KEY`) and the in-memory limiter.

### Phase 04 dependencies (pinned)

Backend: `argon2-cffi==25.1.0`, `PyJWT[crypto]==2.15.1`, `cryptography==50.0.2`,
`email-validator==2.4.0`, `tzdata==2025.2` (IANA zones on Windows/slim images);
dev: `aiosqlite==0.22.1`. Mobile: `flutter_secure_storage: ^10.3.4`.

### Phase 04 configuration

New env vars (placeholders in `.env.example`, wired in `docker-compose.yml`):
`JWT_SIGNING_KEYS`, `JWT_ACTIVE_KID`, `TOKEN_HASH_KEY` (required), `EMAIL_TRANSPORT`,
`EMAIL_FROM`, `EMAIL_CAPTURE_DIR`, `SMTP_*`, `RATE_LIMIT_BACKEND`, `TRUSTED_PROXIES`,
`GOOGLE_CLIENT_IDS`, `APPLE_CLIENT_IDS`. The local `.env` received generated secrets (not
printed, git-ignored). Migrations run with `alembic upgrade head` (not automatic).

### Phase 04 known issues & limitations

1. SMTP delivery and Google/Apple sign-in are unverified (configuration-blocked).
2. Codes in local development are only visible through the capture transport
   (`EMAIL_CAPTURE_DIR`); the mobile app cannot receive real email locally.
3. Audit-event retention purge (180 days) is not automated.
4. An account's local workspace file stays on the device after sign-out/deletion (hidden);
   local cleanup UI is planned.
5. HS256 shared secret (single service); EdDSA planned when more services verify tokens.
6. Restored sessions show "Offline" until the first successful refresh; a revocation done on
   another device is noticed only on the next online call.
7. Not device-tested: secure storage on the Galaxy S25 Ultra, backup exclusion, and the
   account screens on a real phone (no device access was authorised for this phase).
8. The debug APK targets `API_BASE_URL` from `--dart-define`; on a phone the backend must be
   reachable (e.g. `adb reverse tcp:8000 tcp:8000`).

## Phase 03 summary — Offline-first data persistence

**Status: Implemented, pending acceptance.** Tasks, goals, milestones, habits and habit
records are stored in an on-device SQLite database (Drift) and survive restarts. Everything
works offline and without an account. Sync is not implemented. Phase 04 has not started.

Scope note: the product owner redefined Phase 03 as offline persistence (2026-11-21);
Identity & Security moved to Phase 04 (ROADMAP.md, ARCHITECTURE decision 23).

### Phase 03 acceptance criteria

| # | Criterion | Status | Evidence |
|---|-----------|--------|----------|
| 1 | Tasks survive app restarts | ✔ Tested | Close/reopen file database + startup path (`persistence_test`); UI restart test |
| 2 | Goals survive restarts | ✔ Tested | Same restart test |
| 3 | Milestones survive restarts | ✔ Tested | Rename/complete then reopen; progress 0.5 from stored rows |
| 4 | Habits survive restarts | ✔ Tested | Same restart test |
| 5 | Habit completion history persists | ✔ Tested | Records set/overwrite/clear; one row per day; streak from stored rows |
| 6 | Analytics use persisted data | ✔ Tested | Insights after reopen: completion, habits, planned minutes from stored rows |
| 7 | Offline operation | ✔ Tested | Full CRUD with `HttpOverrides` that fail any network use |
| 8 | Existing UI functional | ✔ Tested | All 119 earlier tests pass against the real database |
| 9 | Migrations tested | ✔ Tested | Reopen keeps data; newer-version DB refused untouched; missing step fails without data loss; schema = committed snapshot |
| 10 | Flutter analyze | ✔ Passed | No issues |
| 11 | Automated tests | ✔ Passed | **142 passed** |
| 12 | Android debug APK | ✔ Passed | Built; `libsqlite3.so` for arm64-v8a, armeabi-v7a, x86_64; INTERNET only |
| — | Persistence on a real device | ✔ Tested (user-authorized) | Galaxy S25 Ultra, Android 17: task, habit record and goal created in the app; force-stop → cold start (new process) → task, habit "done today" and "1 active goal" restored. Milestone not re-opened after restart (session interrupted by a phone call; covered by automated tests) |
| — | iOS | ⛔ Blocked | Windows host |

### Phase 03 on-device test (2026-11-21)

| Check | Result |
|-------|--------|
| Install | ✔ `--no-streaming`, ~2 min this time |
| First launch | ✔ empty database (Phase 02 data was in memory only), app in Uzbek (device locale) |
| Create task / habit + mark done / goal + milestone via UI | ✔ (one Save tap was lost when another app came to the foreground; repeated after returning) |
| Force-stop → cold start (PID 22015 → 28588, 1.2 s) | ✔ task, habit record (1/1) and active goal present |
| Database file | ✔ `files/lifepilot.sqlite`, 64 KB, mode `-rw-------` (app-only) |
| LifePilot log (own PID) | ✔ 0 errors |
| Phone reboot, airplane mode | ◐ left to the user (no device settings changed) |

Findings, both **fixed** afterwards (tests: `test/features/device_findings_test.dart`, 17 cases):

1. Bottom-nav label wrapped ("AI murabbiy"). The default test font hid it; the new tests
   render with the real Roboto font in en/uz/ru at 360 and 412 dp and count line boxes.
   They also showed Russian "Аналитика" wrapping on 360 dp phones. Fix: short bar label for
   the coach tab ("Murabbiy" in Uzbek; full name kept as tooltip and in the rail), label
   letter spacing 0, the same weight in both states, label text scale capped at 1.0.
2. Back on a form discarded unsaved edits silently. Fix: `LifeDiscardGuard` on the task, goal
   and habit forms asks "Discard changes?" (Keep editing / Discard); untouched forms and
   Save close directly.

Verified on the phone (21:04 build): coach tab shows "Murabbiy" on one line and all tabs
align; data survived the app update (including the user's own later edits); the discard
prompt appears on Back and discarding saves nothing.

3. Found in the same check: at the end of a form, the last button could sit under the
   3-button navigation (the edge-to-edge change removed the system scrim, and full-screen
   forms did not add the system inset). Fix: `LifeScrollBody` adds the bottom system inset
   (tab screens already have it removed by the shell, so no double padding); regression test
   uses an 80 dp inset and fails without the fix. Mid-scroll, content still passes behind the
   transparent system bar by design.

After the fixes: `flutter analyze` clean, `flutter test` **161 passed**, debug APK built.
The inset fix (3) was verified on the phone (21:11 build): at the end of the task form the Save
button ends at y≈2068 px, above the navigation bar (starts at y=2205 px); Back on an untouched
form closes without a prompt; LifePilot log: 0 errors. (USB link was unreliable until the cable
was replaced; the new cable installed the APK in 17 s.)

### Phase 03 implementation

- **Database:** `core/data/app_database.dart`: 5 tables, CHECK constraints, FKs with
  cascade, unique keys (`habit_id, record_date`; `goal_id, sort_order`), 3 indexes,
  `PRAGMA foreign_keys = ON`, schema v1 + snapshot `drift_schemas/app_database/drift_schema_v1.json`.
- **Repositories:** `DriftTaskRepository` (CRUD, by date, range/week, upcoming, watch),
  `DriftGoalRepository` (goal + milestones in one transaction, watch over both tables),
  `DriftHabitRepository` (habit rows, upsert-on-conflict records, watch).
- **Controllers:** shared `PersistedListController`: database stream = source of truth;
  optimistic update + transactional write; reload + `DataError` on failure; stream ignored
  while writes are in flight (fixed a stale-emission race found by tests).
- **Startup:** `app/bootstrap.dart` opens the DB and preloads a snapshot; on read failure
  the app starts empty, shows "Couldn't read saved data", and leaves the file untouched.
- **UI:** storage pill now says "Saved on this device · works offline" (sheet explains no
  sync/backup); Profile privacy text updated; milestone rename/delete menu added; deletes
  awaited before confirmation snackbars; storage errors shown as snackbars.
- **Ids:** UUID v4 for all records (replaced prototype ids).

### Phase 03 checks executed (this session)

| Command | Result |
|---------|--------|
| `flutter pub get` | ✔ |
| `dart run build_runner build` · `dart run drift_dev make-migrations` | ✔ generated code + v1 snapshot |
| `dart format .` | ✔ (generated file formatted) · check: 0 changes |
| `flutter analyze` | ✔ No issues found |
| `flutter test` | ✔ **142 passed** (119 existing + 23 new) |
| `flutter build apk --debug` | ✔ built; SQLite native libraries bundled; permissions: INTERNET only |

### Phase 03 dependencies

Runtime: `drift` 2.35.4, `drift_flutter` 0.3.1 (bundles SQLite via `sqlite3` 3.9.1 build
hooks), `path_provider` 2.1.6 (declared; was transitive). Dev: `drift_dev` 2.35.3,
`build_runner` 2.17.1, `sqlite3` (raw access in migration tests).

### Phase 03 known issues & limitations

1. No encryption at rest (OS sandbox + device encryption only); SQLCipher to be evaluated in Phase 04.
2. Android Auto Backup is enabled by default and may include the database in the user's
   Google backup; decide and document in Phase 04 (privacy).
3. No sync, export or account-level deletion yet; uninstall/clear storage removes data.
4. Deletions are hard deletes; sync will need tombstones (`deleted_at`) via a migration.
5. Habit "archived" status exists in the schema but is not exposed in the UI.
6. Coach messages remain in memory by design (coach not connected).
7. Existing Phase 02 installs start with an empty database: in-memory data was never stored.
8. Debug APK is ~235 MB (debug + 3 ABIs + SQLite); release builds will be much smaller.
9. Not verified on a physical device in this phase.

---

## Phase 02.2 summary — Official app icon, branding & native splash

**Status: Implemented, pending acceptance.** The approved Life Ascend — Variant 3 icon
(1254×1254 source) is used for Android legacy + adaptive + themed icons, the iOS AppIcon
set, and a branded native splash. App behaviour, IDs and signing are unchanged.
Phase 03 has not started.

### Phase 02.2 acceptance criteria

| Criterion | Status | Evidence |
|-----------|--------|----------|
| Selected Life Ascend icon is used | ✔ Passed | Source = approved 1254×1254 PNG (SHA-256 `ba8c00b8…`), unchanged after generation; older 556 px image discarded |
| Android launcher icons generated | ✔ Passed | `mipmap-*dpi/ic_launcher.png` 48–192 px, opaque |
| Android adaptive icons configured | ✔ Passed | `mipmap-anydpi-v26/ic_launcher.xml`: background + foreground (inset 0%) + monochrome; layers 108–432 px |
| iOS AppIcon assets generated | ✔ Passed (assets only) | 20 sizes incl. 1024; all RGB without alpha. **iOS build not verified (Windows)** |
| Premium native splash configured | ✔ Passed | Android ≤11 layer-list + Android 12 `windowSplashScreen*` (light/dark); iOS LaunchScreen + images (light/dark) |
| Display name "LifePilot AI" | ✔ Passed | Android `android:label`; iOS `CFBundleDisplayName` and `CFBundleName` |
| No unnecessary white borders | ✔ Passed | Programmatic check of 75 PNGs: 0 white corners, 0 unexpected transparency |
| Existing functionality intact | ✔ Passed | `flutter test` → 119 passed (incl. 3 system-bar tests) |
| Flutter analyze passes | ✔ Passed | No issues found |
| Android debug APK builds | ✔ Passed | Built; manifest: `ai.lifepilot.lifepilot`, label "LifePilot AI", INTERNET only |

### Phase 02.2 checks executed (this session)

| Command | Result |
|---------|--------|
| `dart run tool/branding/generate_brand_assets.dart` | ✔ tile 1207×1204 inside 23–26 px white canvas; background fit RMS 7.7; recomposite RMS 6.5 (0–255); sparkle 0.321 / figure 0.242 < 0.333 mask radius |
| `dart run flutter_launcher_icons` (0.14.4) | ✔ Android + iOS (web/windows/macos intentionally skipped) |
| `dart run flutter_native_splash:create` (2.4.8) | ✔ Android + iOS |
| `flutter pub get` · `dart format .` | ✔ · 0 changed |
| `flutter analyze` | ✔ No issues found |
| `flutter test` | ✔ **116 passed** |
| `flutter build apk --debug` | ✔ built; icon/splash resources present; `assets/branding` not bundled |
| Physical phone / emulator / iOS | Not used / not available |

### Phase 02.2 known issues

1. `flutter_launcher_icons` 0.14.4 rewrites `ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS`
   in `project.pbxproj` to `AppIcon` (invalid value); reverted. Re-check after each regeneration.
2. `flutter_native_splash` re-indents `Info.plist`; reverted to keep diffs minimal.
3. Faint fill streaks are possible in the extreme corners of the 1024 master (corner fill);
   they fall inside every platform mask and are not visible on device.
4. The adaptive background is a fitted gradient (RMS 7.7/255 from the original), so it is
   very close to, but not pixel-identical with, the original gradient.
5. On the dark splash (`#0B1020`) the lavender ribbon shading reads cooler/greyer than on indigo.
6. Not yet seen on a real launcher, Android 12+ splash or iOS device.

### Phase 02.2 on-device test (Galaxy S25 Ultra, Android 17 / API 37, user-authorized)

| Check | Result |
|-------|--------|
| Install debug APK | ✔ after one retry: first transfer corrupted over USB (`INSTALL_PARSE_FAILED_NO_CERTIFICATES … digest did not verify`; local APK verified OK with `apksigner`); `--no-streaming` succeeded (USB at ~0.4 MB/s) |
| Native splash (light) | ✔ `#4F46E5`, Life Ascend symbol, soft ribbon fade |
| Today screen | ✔ renders correctly; cold start 944 ms (debug) |
| App log (own process only) | ✔ no crashes/exceptions |
| Launcher icon, themed icon, dark splash | ◐ Not captured (home screen not screenshotted for privacy; system dark mode not changed) — user to verify |
| **Bug found:** grey band under bottom navigation (3-button nav) | ✔ Fixed: edge-to-edge + transparent, scrim-free system bars (`core/theme/app_system_ui.dart`); 3 tests added → **119 passed** |

### Phase 02.2 dependencies

Dev-only (not shipped in the app): `image` 4.13.1 (generator script),
`flutter_launcher_icons` 0.14.4, `flutter_native_splash` 2.4.8.

---

## Phase 02.1 summary — UI/UX refinement & real-device QA follow-up

**Status: Implemented, pending acceptance.** Refinements from the Galaxy S25 Ultra review
are in place; storage architecture is unchanged (tasks/goals/habits still in memory).
Phase 03 has not started. The review screenshots were not available in this session;
work followed the written findings.

### Phase 02.1 acceptance criteria

| Criterion | Status | Evidence |
|-----------|--------|----------|
| Planner has no duplicate primary task action | ✔ Passed | Test: exactly one "Add task" (FAB) on Planner; Goals/Habits likewise |
| Profile language selector is compact and functional | ✔ Passed | Test: one row → sheet → ru/uz/system; UI updates immediately; persisted |
| AI unavailable state is clear and non-misleading | ✔ Passed | Test: "not connected" state + badge, composer/send/voice disabled, prompts not sendable |
| Insights has a meaningful first-use action | ✔ Passed | Test: "Plan a task" → task form, "Start a habit" → habit form |
| Today has improved visual hierarchy | ✔ Passed (visual: off-device previews) | Tests: first-use CTA, priorities card with rank + check; previews in `docs/previews/phase-02.1/` |
| Localization remains correct | ✔ Passed | 312 keys × en/uz/ru, no missing keys, no hard-coded strings; placeholder-order tests |
| Light and dark themes consistent | ✔ Passed | Contrast/tap-target/label guidelines on 5 screens × 2 themes |
| All automated tests pass | ✔ Passed | `flutter test` → **116 passed** (86 existing + 30 new) |
| Flutter analyze reports no issues | ✔ Passed | No issues found; no suppressions |
| Android debug APK builds | ✔ Passed | `app-debug.apk`; permissions: INTERNET only |

### Phase 02.1 bugs found and fixed

1. **Swapped values in localized messages** (present since Phase 02): the ARB generator
   listed placeholders alphabetically, so `timeRange` showed "11:30 – 10:00" and the
   Insights trend / daily review swapped their numbers. Placeholders now follow reading
   order; `test/core/l10n/messages_test.dart` + a rendered-value widget test guard it.
2. **Overflow with long translations at 200% text** (Russian/Uzbek on 320 dp and S25 Ultra
   widths): Material `SegmentedButton` cannot wrap labels → replaced by `LifeSegmentedControl`.
3. **Tap targets under 48 dp**: compact/comfortable segmented density (40/44 dp) → 48 dp.
4. **Crash in Profile name dialog**: text controller disposed during the dialog's exit
   animation → dialog now owns and disposes its controller.

### Phase 02.1 tests changed (behavior changed by design)

- Language test now drives the new sheet (same assertions on ru/uz UI text, plus
  persistence and "system default" restore).
- AI Coach test now asserts the unavailable state (nothing can be sent) instead of the old
  "send then show unavailable error" flow, which no longer exists.

### Phase 02.1 checks executed (this session)

| Command | Result |
|---------|--------|
| `flutter pub get` | ✔ (no dependency changes) |
| `flutter gen-l10n` | ✔ 312 keys (9 unused removed, 26 added/shortened) |
| `dart format --output=none --set-exit-if-changed lib test` | ✔ 0 changed |
| `flutter analyze` | ✔ No issues found |
| `flutter test` | ✔ **116 passed** |
| `flutter build apk --debug` | ✔ built; `apkanalyzer` permissions: INTERNET only |
| Off-device previews (Roboto, 412×891 @3×, test-seeded data) | ✔ 10 PNGs in `docs/previews/phase-02.1/` |
| Physical phone / emulator | Not used (no authorization; emulator needs 12 GB free disk) |

### Phase 02.1 remaining limitations

1. No on-device visual verification this session; previews are off-device renders.
2. TalkBack / VoiceOver not tested on hardware (automated semantics guidelines only).
3. Today's schedule still lists tasks that also appear in the priorities card (by design:
   priorities is a top-3 view of the same day).
4. Preference controls in onboarding still use chips for language/week start (fits; Profile
   uses sheets).
5. Tasks, goals and habits remain in-memory prototypes (unchanged; persistence is Phase 04/05).

---

## Phase 02 summary — Premium UI/UX & Mobile Foundation

**Status: Implemented, pending acceptance.** All planned screens, the design system and
the component library exist; navigation, light/dark themes and en/uz/ru localization work;
forms work within their documented prototype scope. `flutter analyze` is clean, 86 tests
pass, and the Android debug APK builds. Not yet verified: running the app on an emulator
(blocked by disk space), iOS (needs macOS), screen reader checks on a device.
Phase 03 has not started.

Scope note: the product owner redefined Phase 02 as UI/UX (2026-11-21). The previous
Phase 02 (Identity & Security) is now Phase 03 — see ROADMAP.md and ARCHITECTURE decision 10.

### Phase 02 quality gate

| Criterion | Status | Evidence |
|-----------|--------|----------|
| All planned screens exist | ✔ Passed | Onboarding, Today, Planner (day/week, form, detail), Goals (list, form, detail), Habits (list, form, detail), AI Coach, Insights, Profile & settings, Notifications, System status |
| Navigation works | ✔ Passed | Widget tests: 5 tabs, state kept per tab, back → Today, rail ≥ 840 dp, deep link to unknown id → "Not found" |
| Light mode / dark mode | ✔ Passed | Widget tests: switch, system follow, persisted + restored; contrast unit test + `textContrastGuideline` (both themes) |
| Localization works | ✔ Passed | 295 keys × en/uz/ru; tests: dynamic switch ru/uz, Russian device locale + localized date, fallback for `de`, restore stored language |
| Reusable design system exists | ✔ Passed | `core/theme` tokens + `core/ui` (20 components); docs/DESIGN_SYSTEM.md |
| Consistent premium appearance | ◐ Unverified visually | Built only from tokens/components; no screenshots on a real screen this session (see Blockers) |
| Forms work within prototype scope | ✔ Passed | Task/goal/habit validation tests (unit + widget); create/edit/delete/undo flows |
| No known critical UI bugs | ✔ Passed | 200% text on 320×568, 800×360, 1024×1366 — no overflow exceptions on any tab or onboarding |
| Flutter analysis passes | ✔ Passed | `flutter analyze` → No issues found (no suppressions added) |
| Relevant automated tests pass | ✔ Passed | `flutter test` → 86 passed |
| Android debug APK builds | ✔ Passed | `flutter build apk --debug` → `app-debug.apk`; permissions: INTERNET only |

### Phase 02 blockers / unverified

| Item | Status | Reason |
|------|--------|--------|
| Run on Android emulator, visual review, screenshots | ⛔ Blocked | AVD `Medium_Phone_API_37.0` needs 12 GB free; 7.5 GB available on C: |
| iOS build/run | ⛔ Blocked | Windows host |
| TalkBack / VoiceOver review | ◐ Unverified | Automated guideline tests only |
| RTL layout | ◐ Unverified | Directional paddings used; no RTL locale yet |

### Phase 02 checks executed (2026-11-21, this session)

| Command | Result |
|---------|--------|
| `flutter pub get` | ✔ (added `shared_preferences` ^2.5.6) |
| `flutter gen-l10n` | ✔ 295 keys, en/uz/ru |
| `dart format --output=none --set-exit-if-changed lib test` | ✔ 0 changed |
| `flutter analyze` | ✔ No issues found |
| `flutter test` | ✔ **86 passed** (unit: preferences, time, routes, theme, validation, controllers, streaks, insights, coach; widget: onboarding, navigation, theme, language, Today, forms, habits, coach, insights, system status, responsive, accessibility guidelines, reduced motion) |
| `flutter build apk --debug` | ✔ built (Gradle auto-installed CMake 3.22.1 — accepted license) |
| APK manifest (`apkanalyzer`) | ✔ INTERNET (+ Android internal receiver permission) only |
| Backend checks | Not re-run — no backend changes in Phase 02 (last run: Phase 01, 26/26) |

### Phase 02 implemented features

- **Design system:** LifePilot palette as semantic tokens (`AppColors` → `ColorScheme`,
  `LifeColors`, `StatusColors`), typography, 8-pt spacing, radius, elevation, shadow,
  size and motion tokens; reduced-motion aware page transitions.
- **Components (`core/ui`):** buttons, text/picker fields, card + entrance, progress ring,
  stat card, task/habit tiles, goal card, section header, empty/loading/error states,
  notice, bottom navigation + rail, date selector, badges, confirmation dialog, snackbar,
  not-available sheet, bar + distribution charts, responsive bodies.
- **Navigation:** GoRouter `StatefulShellRoute.indexedStack` with five tabs; flat,
  deep-link-ready detail/form routes; onboarding redirect; back-to-Today behavior.
- **Onboarding:** welcome, interests, how-it-helps (personalized focus), preferences
  (language, theme, week start, wake-up and review times); skippable; no permissions asked.
- **Today:** time-based greeting (+ name), localized date, progress ring, top-3 priorities,
  chronological schedule, habit checklist, activity summary (recorded data only),
  transparent AI placeholder, quick actions (3 working, 2 honest "later" sheets), goals entry.
- **Planner:** day/week views, week strip + date picker + "Today", task cards with
  priority/category, completion with feedback, add/edit form, detail with delete + Undo.
- **Goals:** active/completed, categories, target dates, milestones, milestone-based
  progress only, explicit "achieved" (never automatic).
- **Habits:** checklist, weekly history (done / missed / not recorded / not scheduled /
  upcoming), streaks, creation form with weekdays; supportive copy and colors.
- **AI Coach:** identity header, bubbles, composer, voice placeholder, suggested prompts,
  loading/error/empty states; `AiCoachService` abstraction; no AI calls, no fake replies.
- **Insights:** daily completion, weekly chart, trend, habit consistency, goal progress,
  time distribution, life balance, daily/weekly review — documented formulas, no life score,
  empty state without data, no demo data.
- **Profile & settings:** display name, avatar placeholder, language, theme, review
  reminder (stored preference only), week start, time format, review/wake times; privacy
  and legal placeholders clearly labeled; version; System status (Phase 01 backend check).
- **Persistence:** non-sensitive preferences via `shared_preferences`; tasks/goals/habits/
  coach messages in memory only (documented lifecycle).

### Phase 02 known issues & technical debt

1. Prototype data is lost on app restart (by design until Phase 04/05 persistence).
2. No visual QA on a real screen yet (emulator blocked by disk space).
3. A few component-internal literal sizes remain (e.g. day-cell 36 dp, rank badge 28 dp,
   avatar radius 18) — candidates for `AppSizes` tokens.
4. Daily review reminder and wake-up time are stored but unused until notifications exist.
5. Dependencies with newer majors (riverpod 3, go_router 18, package_info_plus 10 — the
   latter also triggers the Gradle KGP warning) deferred.
6. Today's "Priorities" and "Schedule" can list the same task (priorities is a top-3 view).
7. The debug APK is ~200 MB (debug build with all ABIs; release builds are far smaller).

### Phase 02 dependency changes

Added `shared_preferences: ^2.5.6` (official Flutter plugin; non-sensitive preferences).
No chart, font, AI or analytics packages were added.

---

## Phase 01 summary (complete)

**Status: Complete, pending acceptance.** The backend runs in Docker against real PostgreSQL and
Redis, the mobile app passes format, analyze and tests, and an Android debug APK builds. Open
items: iOS cannot be built on Windows, and the app has not been run interactively on an emulator.
Nothing has been committed or pushed.

Project path: `C:\dev\lifepilot`. Git was re-initialized after the move (there were no commits,
so no history was lost); `core.longpaths=true` is set locally.

## Environment (verified 2026-11-21, Windows 10 Pro 22H2, build 19045)

| Tool | Result |
|------|--------|
| Git | 2.56.0 ✔ |
| Python | 3.11.9 ✔ |
| Flutter / Dart | 3.50.1 stable / 3.14.0 ✔ (`C:\src\flutter`) |
| Android toolchain | SDK 36.0.0, platforms 34/36/37, build-tools 36.0.0, NDK 28.2.13676358 (installed this session), licenses accepted ✔ |
| Java (Android Studio JBR) | OpenJDK 25.0.4 ✔ |
| Docker | Engine 29.9.3 (Docker Desktop 4.99.0, Linux engine) ✔ |
| Docker Compose | v5.7.0 ✔ |
| Visual Studio | Not installed — Windows desktop is out of scope |
| Xcode | N/A — iOS cannot be built on Windows |

Note: Docker Desktop's `bin` folder is on the user `PATH`, but shells started before the
install don't see it until they are restarted.

## Acceptance criteria

| Criterion | Status | Evidence |
|-----------|--------|----------|
| Repository structure established | ✔ Passed | Tree verified at `C:\dev\lifepilot` |
| Flutter application builds (Android) | ✔ Passed | `flutter build apk --debug` → `build/app/outputs/flutter-apk/app-debug.apk`; manifest checked with `apkanalyzer` |
| Flutter application builds (iOS) | ⛔ Blocked | Needs macOS + Xcode; `ios/` generated but never built |
| Flutter app runs on emulator/device | ◐ Unverified | Not launched interactively; foundation screen covered by widget tests |
| FastAPI backend starts | ✔ Passed | Container `healthy`; uvicorn serving on `127.0.0.1:8000` |
| PostgreSQL configuration functional | ✔ Passed | `/health/ready` → `database: ok`; `alembic current` connects (exit 0) |
| Redis configuration functional | ✔ Passed | `/health/ready` → `redis: ok`; stopping Redis → 503 `redis: unavailable` |
| Docker Compose configuration validated | ✔ Passed | `docker compose config --quiet` exit 0; `up --build --wait` all healthy |
| Health endpoints tested | ✔ Passed | pytest (fakes) + live smoke test against real services |
| Light and dark themes work | ✔ Passed | Widget tests: explicit light/dark switch + system brightness |
| Localization foundation works | ✔ Passed | Widget tests: en → ru → uz switch, unsupported locale → English |
| Required documentation exists | ✔ Passed | `docs/*.md`, `CLAUDE.md`, READMEs |
| No known critical errors remain | ✔ Passed | All checks below green |
| Tests executed and results reported | ✔ Passed | Backend 26/26, mobile 26/26 |

## Feature status

### Backend
| Item | Status |
|------|--------|
| FastAPI app factory, lifespan, versioned routing (`/api/v1`) | Implemented ✔ |
| Environment settings (`pydantic-settings`, `SecretStr`) | Implemented ✔ |
| Structured logging (structlog; console / JSON) | Implemented ✔ |
| Request ID + privacy-safe request log | Implemented ✔ (live logs: no bodies, headers, secrets) |
| Standard error format + centralized handlers | Implemented ✔ (404/405 verified live) |
| `GET /health/live` | Implemented ✔ |
| `GET /health/ready` (DB + Redis, concurrent, bounded timeout) | Implemented ✔ (real services) |
| `GET /api/v1/info` | Implemented ✔ |
| Async SQLAlchemy engine/session factory, `Base` naming convention | Implemented ✔ |
| Alembic async env (no revisions) | Implemented ✔ |
| Redis client | Implemented ✔ |
| Authentication, users, domain models | Planned (Phase 02+) |
| Celery, pgvector, LLM gateway | Deferred |

### Mobile
| Item | Status |
|------|--------|
| Entry point + `ProviderScope` | Implemented ✔ |
| GoRouter config | Implemented ✔ |
| Light / dark / system themes, color/typography/spacing tokens | Implemented ✔ |
| Environment config via `--dart-define` | Implemented ✔ |
| `ApiClient` (Dio) + `ApiException` | Implemented ✔ |
| Localization en / uz / ru, English fallback | Implemented ✔ |
| `LoadingView`, `ErrorView`, `ResponsiveBody` | Implemented ✔ |
| Foundation screen (name, version, backend status, theme, language) | Implemented ✔ |
| Platform folders | Implemented ✔ android (debug APK builds) · ios (generated; build blocked on Windows) |
| Persisting theme/locale choice | Planned (with local storage) |
| Drift / offline storage | Deferred |

### Infrastructure / CI
| Item | Status |
|------|--------|
| `docker-compose.yml` (backend, postgres, redis, healthchecks, volumes, private network, loopback ports) | Implemented ✔ (run locally) |
| Backend Dockerfile (non-root) | Implemented ✔ (built; runs as `uid=999(app)`) |
| CI: backend (ruff lint, ruff format, pytest) | Implemented (not yet run on GitHub) |
| CI: mobile (format, analyze, test; Flutter pinned 3.50.1) | Implemented (not yet run on GitHub) |
| CI: infrastructure (compose config, loopback check, stack smoke test) | Implemented (not yet run on GitHub) |
| Web app | Deferred (placeholder README) |

## Checks executed (2026-11-21, this session, at `C:\dev\lifepilot`)

| Command | Result |
|---------|--------|
| `flutter doctor -v` | ✔ Flutter, Android toolchain, network OK (Visual Studio missing — out of scope) |
| `l10n.yaml` `format: true` | ✔ generated l10n is formatted, so the `lib` format check stays clean |
| `flutter create . --platforms android,ios` | ✔ 70 files written; checksums show `lib/`, `test/`, `pubspec.yaml` unchanged; `analysis_options.yaml` gained an `exclude` for build/platform dirs |
| `flutter pub get` | ✔ |
| `flutter gen-l10n` | ✔ en / ru / uz generated |
| `dart format --output=none --set-exit-if-changed lib test` | ✔ 0 changed (after one formatting pass on 6 files: whitespace only) |
| `flutter analyze` | ✔ No issues found |
| `flutter test` | ✔ **26 passed** |
| `flutter build apk --debug` | ✔ Built `app-debug.apk` (first attempt failed: NDK missing; AGP's auto-install via the deprecated `sdkmanager` shim couldn't resolve `ndk;…`. Installed with `android sdk install ndk/28.2.13676358`; Gradle also installed SDK Platforms 34 and 36) |
| APK manifest (`apkanalyzer`) | ✔ `ai.lifepilot.lifepilot`, label "LifePilot AI", minSdk 24, targetSdk 36, permissions: INTERNET only (+ Android's internal receiver permission), cleartext on (debug build) |
| `ruff check .` (backend) | ✔ All checks passed |
| `ruff format --check .` (backend) | ✔ 24 files already formatted |
| `pytest` (backend, venv at `services/backend/.venv`, Python 3.11.9) | ✔ **26 passed**, 1 third-party DeprecationWarning (starlette TestClient / anyio) |
| `docker compose config --quiet` | ✔ exit 0; ports `127.0.0.1:8000/5432/6379` only |
| `docker compose up --build --wait` | ✔ backend, postgres, redis all `healthy` |
| `GET /health/live` | ✔ 200 `{"status":"ok"}` |
| `GET /health/ready` | ✔ 200 `database: ok, redis: ok`; Redis stopped → 503 `redis: unavailable`, live stays 200; recovers to 200 |
| `GET /api/v1/info` | ✔ 200 `{"name":"LifePilot AI","version":"0.1.0","api_version":"v1"}` |
| Unknown route / wrong method | ✔ 404 `not_found` / 405 `method_not_allowed`, standard body with `request_id` |
| `X-Request-ID` propagation | ✔ generated when absent; client value echoed |
| `alembic current` (in container) | ✔ exit 0 (connects; no revisions) |
| Redis without password | ✔ rejected (`NOAUTH`) |
| Backend logs scanned for secrets | ✔ 0 occurrences of either password, no connection strings |

## Changes made while closing Phase 01

- **Git:** re-initialized at `C:\dev\lifepilot` (the app's move doesn't copy `.git`; there were no commits).
- **Mobile platform folders:** generated `android/` and `ios/` (org `ai.lifepilot`).
  - Android main manifest: `INTERNET` permission (release builds need it to reach the API); label "LifePilot AI".
  - Android **debug** manifest only: `usesCleartextTraffic="true"` so the emulator can reach `http://10.0.2.2:8000`. Release stays HTTPS-only.
  - iOS `CFBundleDisplayName` → "LifePilot AI".
- **Material decoupling (Flutter ≥ 3.47):** `package:flutter/material.dart` and the
  `flutter_localizations` Cupertino delegate are deprecated, which made `flutter analyze` fail.
  Added `material_ui` and `cupertino_ui` (the official Flutter 3.50 app template depends on
  `material_ui`) and switched imports. Widget code is unchanged.
- **SDK floor:** `pubspec.yaml` now requires Dart ^3.13.0 / Flutter >= 3.47.0, which is what
  `material_ui` / `cupertino_ui` require.
- **Formatting:** `dart format` applied to 6 files (whitespace only); `l10n.yaml` sets `format: true`.
- **Test fix:** split "degraded and unreachable" widget test in two. Re-pumping the same
  `ProviderScope` keeps the resolved `FutureProvider` value, so the second state never rendered.
  This was a test bug, not an app bug.
- **CI:** mobile workflow pins `flutter-version: 3.50.1`.
- **Local env:** `.env` created from `.env.example` with two 256-bit `secrets.token_urlsafe`
  passwords (git-ignored; values never printed). Backend venv at `services/backend/.venv` (git-ignored).

## Dependency versions

**Backend (pinned):** fastapi 0.115.6 (starlette 0.41.3) · uvicorn[standard] 0.32.1 ·
sqlalchemy[asyncio] 2.0.36 · asyncpg 0.30.0 · alembic 1.14.0 · pydantic 2.10.4 ·
pydantic-settings 2.7.0 · redis 5.2.1 · structlog 24.4.0.
Dev: pytest 8.3.4 · pytest-asyncio 0.25.0 · httpx 0.28.1 · ruff 0.8.4.
Runtime image: `python:3.12-slim` (verified in Docker); host tests on Python 3.11.9.

**Mobile (constraints; exact versions locked in `pubspec.lock`):** Dart SDK ^3.13.0, Flutter >= 3.47
(verified on 3.50.1) · flutter_riverpod ^2.6.1 · go_router ^14.8.1 · dio ^5.8.0+1 ·
package_info_plus ^8.3.0 (resolved 8.3.1) · material_ui ^1.11.1 · cupertino_ui ^1.1.7 ·
intl (SDK-pinned) · flutter_lints ^5.0.0. Newer majors exist (riverpod 3, go_router 18,
package_info_plus 10, flutter_lints 6); upgrading is deliberately left for a later phase.

**Infrastructure:** postgres:16.6-alpine · redis:7.4-alpine.

## Known issues & limitations

1. iOS build and run are unverified (Windows host). `ios/` is generated but never compiled.
2. The app has not been launched on an emulator; behaviour is covered by widget tests only.
3. Theme and language choices are not persisted across app restarts (by design for Phase 01).
4. Android emulator must use `API_BASE_URL=http://10.0.2.2:8000`. Debug builds allow cleartext; release builds do not.
5. Physical devices cannot reach the loopback-bound backend (intentional security choice).
6. iOS simulator HTTP to `127.0.0.1` may need an ATS exception; not configured (unverifiable here).
7. `DATABASE_URL` is assembled in compose; Postgres passwords must be URL-safe.
8. A starlette/anyio DeprecationWarning appears in backend tests (third-party, harmless).
9. No migration revisions exist yet (no models in Phase 01).
10. CI workflows have not run on GitHub (nothing pushed).
11. Gradle warns that `package_info_plus` 8.3.1 applies the Kotlin Gradle Plugin, which future Flutter
    versions will reject. It builds today; the fix is the 10.x major upgrade, deferred to a later phase.

## Next steps

1. Verify persistence on a device: create a task, goal (with milestones) and habit; force-stop
   the app; reopen; reboot the phone; reopen (with your permission I can run this over USB).
2. Review the working tree and commit Phases 02–03 (not done; needs approval).
3. Request Phase 03 acceptance. Phase 04 (Identity & Security) has not started.

## Phase 06 — Life Intelligence AI Engine (2026-11-22)

**Status: Implemented — awaiting acceptance (not committed).** Real AI is **configuration-blocked
and unverified**: no provider key exists and no live AI request has been made. Every AI test uses
the scripted fake provider or an injected stand-in client.

### Implemented
| Area | Status | Notes |
|------|--------|-------|
| Gateway, fake provider, Anthropic adapter (`anthropic==2.12.0`) | Implemented, tested offline | live calls configuration-blocked |
| Migration 0003 (7 AI tables) | Implemented, verified on PostgreSQL 16 | upgrade, check, downgrade 0002 + upgrade |
| Consent per category, preferences, AI settings | Implemented, tested | memory off by default |
| Deterministic analytics (daily/weekly/monthly, patterns) | Implemented, tested | shared fixture with the app |
| PersonalContextBuilder (scoped, bounded, provenance, freshness) | Implemented, tested | |
| Memory (create via confirmation, edit, delete, clear, expiry, sensitive guard) | Implemented, tested | |
| Coach chat, conversations, crisis response | Implemented, tested | no streaming |
| Morning/midday/daily/weekly/monthly reviews (on demand, dedup, deterministic fallback) | Implemented, tested | scheduling deferred |
| Smart planner + validation, rescheduling, goal decomposition | Implemented, tested | |
| Action proposals → confirm → `SyncService.push` (expiry, idempotency, stale, row lock) | Implemented, tested | PostgreSQL concurrency test |
| Quotas, global budget, concurrency, rate limit, usage events | Implemented, tested | prices required in production |
| AI section in account export (v3) and deletion cascade | Implemented, tested | provider copies not deleted (not claimed) |
| Evaluation set (56 scenarios) | Deterministic part passing; live part configuration-blocked | `tests/eval/` |
| Mobile: coach, consent, AI settings + memory manager, reviews, briefing, planner/goal entry points, suggestion cards, l10n en/uz/ru | Implemented, widget-tested | not tried on a device in this phase |

### Defects found and fixed during Phase 06
- Overlapping *new* plan suggestions were both accepted (planner).
- `</USER_DATA>` (other case/spacing) escaped the data envelope.
- Sensitive-memory filter refused "dinner" and "долго".
- Empty `KEY=` env values crashed startup or became an empty secret (`env_ignore_empty`).
- Daily budget could never trip without prices (now required in production).
- Mobile: a late reply could be written after sign-out (controllers now listen to the account).
- Mobile: expired suggestion showed a generic AI error; `LifeNotice` contrast below WCAG AA.

### Checks run this session (2026-11-22)
- Backend: `ruff check .` clean · `ruff format --check .` clean (82 files) · `pytest` **234 passed, 17 skipped**.
- Integration (PostgreSQL 16 + Redis): **17 passed**; `alembic check` clean; downgrade 0002 → upgrade head OK.
- Infra: `docker compose config --quiet` OK; backend image rebuilt, container healthy; live smoke on
  the container (consent → 403, no provider → 503, crisis → fixed safety reply, deterministic daily
  review 1/1, usage, export v3 with `ai`, account deletion) passed.
- Mobile: `flutter pub get` · `dart format` (0 changed) · `flutter analyze` clean · `flutter test`
  **252 passed** · `flutter build apk --debug` built (255 after the device fixes below).

### Device test (2026-11-22, Android phone, debug build, local backend)
The backend ran temporarily with the test-only fake provider (no scripted answers) so the AI
screens were reachable; it was switched back to `AI_ENABLED=false` afterwards. No real AI.
- Worked: consent screen (memory off by default) → coach unlocked; normal message → honest
  "AI couldn't answer" + Retry (nothing invented); crisis message → fixed safety reply labelled
  "not AI-generated"; weekly review from synced data, labelled facts only; AI settings (categories,
  style, memory, usage); turn off takes effect at once.
- Found and fixed (with tests):
  1. After a cold start the coach said "AI isn't set up": the first request of a restored session
     went out without an access token, got `not_authenticated` and was never refreshed.
     `AuthInterceptor` now refreshes and retries in that case (guests unaffected).
  2. Habit consistency differed: backend used done ÷ scheduled, the app done ÷ (done + missed).
     Backend aligned; the shared fixture now checks consistency on both sides.
  3. Briefing card showed "Tasks: 0 of 0 done" without saying it was facts only: now
     "Tasks: none planned" and the facts-only note.
  4. Insights showed two "Reviews" headings: the AI card is now "AI reviews".
- After fixes: backend `pytest` 234 passed; Flutter `analyze` clean, `flutter test` 255 passed;
  fixes 1, 3 and 4 re-checked on the phone.

### Deferred / planned
Scheduled reviews and notifications; streaming; OpenAI/Gemini/local adapters; usage-event
retention job; postponement tracking (`not_observable`); multi-replica in-flight limit;
SQLCipher for local workspaces (still a release blocker from Phase 05).

### Dependency changes
- Backend: `anthropic==2.12.0` (official SDK). Mobile: none.

## Prompt 006.1 — Smart action engine & interactive AI recommendations (2026-11-22)

**Status: Implemented — awaiting acceptance (not committed).** Part of Phase 06 (Phase 07 not
started). Fake AI provider only; real-model suggestions remain unverified.

| Area | Status |
|------|--------|
| Action registry (8 available; `create_focus_session` listed as unavailable — no domain) | Implemented, tested |
| Lifecycle PROPOSED → VALIDATED → PREVIEWED → EXECUTING → EXECUTED (+ REJECTED, EXPIRED, CONFLICT, FAILED), enforced transitions, migration 0004 | Implemented, tested (PostgreSQL round trip) |
| Validation: ownership, consent, schema, entity existence, server versions, overlaps (free-slot alternatives, nothing else moved), duplicates, past times in the user's zone, planner window | Implemented, tested |
| Edit → new revision → revalidation; confirmation bound to the validated revision; idempotency keys; replay protection; all-or-nothing execution through sync | Implemented, tested |
| Batch confirmation with per-item results | Implemented, tested |
| Undo through sync, refused when the entity changed since | Implemented, tested |
| Outcome counts (accepted, edited, rejected, executed, completed after, rescheduled again); planner context only with `tasks` permission | Implemented, tested |
| App: `AiRecommendationCard`, `AiActionPreview` (old vs new), `AiActionEditor`, `AiActionSelection` (+ Apply selected), `AiPlanPreview`, `AiActionResult`; Coach, Today ("Suggestions waiting" + briefing), daily/weekly reviews, planner, goals; en/uz/ru; dark mode and 2x text tested | Implemented, widget-tested; not yet tried on a device |

Defects found while testing: card header overflowed at 2x text on a 320 dp phone (fixed: label
and badge wrap). Model suggestions dated in the past are dropped at proposal time (as before);
later expiry of a date is a soft `in_past` conflict.

Checks run (2026-11-22): backend `ruff check` clean, `ruff format --check` clean (83 files),
`pytest` **252 passed, 17 skipped** (18 new action-engine tests); integration (PostgreSQL 16 +
Redis) **17 passed**; `alembic check` clean; downgrade 0003 + upgrade OK; `docker compose config`
OK; backend container rebuilt, dev database upgraded to 0004, live smoke of the new endpoints OK.
Mobile: `dart format` 0 changed, `flutter analyze` clean, `flutter test` **266 passed** (11 new),
`flutter build apk --debug` built.

Remaining limitations: no focus-session domain (action unavailable); offline proposals are not
cached on the device (they are listed again from the server when online); free-slot search uses
06:00–22:00 unless the planner window is known; outcome tracking counts only, with no per-user
learning beyond giving the planner the counts; the in-flight and budget limits are per process
(unchanged from Phase 06).

## Prompt 006.2 — Telegram authentication & identity integration (2026-11-22)

**Status: Implemented — awaiting acceptance (not committed).** Part of Phase 06; Phase 07 not
started. Checkpoint before starting: Prompt 006.1 committed locally as `1ca7374` (user-approved,
not pushed). **Real Telegram sign-in is configuration-blocked and unverified** (no BotFather
credentials, no public HTTPS callback). Guide: `TELEGRAM_AUTH_SETUP.md`; decisions 55–59.

| Area | Status |
|------|--------|
| Backend OIDC code flow + PKCE S256 (discovery, server-side exchange with HTTP Basic secret, JWKS RS256-pinned verification of `iss`/`aud`/`exp`/`iat`/`sub`/`nonce`) | Implemented, tested against a local fake Telegram with local keys |
| Single-use state (10 min), single-use handoff (2 min) bound to the app's PKCE verifier, no tokens in URLs | Implemented, tested (incl. PostgreSQL concurrency) |
| Endpoints: `GET /auth/providers`, `POST /auth/telegram/start`, `GET /auth/telegram/callback`, `POST /auth/telegram/complete`, `POST /auth/identities/telegram/link` (+ `/link/complete`), `DELETE /auth/identities/{provider}`, `POST /users/me/email` (+ `/verify`) | Implemented, tested |
| Migration 0005: nullable `users.email`/`normalized_email`, `users.pending_email`, `telegram` provider, `external_auth_transactions`; downgrade refuses while email-less accounts or Telegram identities exist | Implemented; upgrade/check/downgrade/upgrade run on PostgreSQL; refusal verified |
| Linking (explicit, password or recent sign-in, bound to the account, never merges), unlink with last-method protection, email-less accounts, add email later | Implemented, tested |
| App: "Continue with Telegram" (only when configured; otherwise "Not available yet"), loading/cancel/expired/failed/unavailable messages, Connected accounts screen, add-email screen, en/uz/ru | Implemented, widget-tested; not tried on a device |
| Android callback activity (`lifepilot://auth/telegram`) | In the merged debug manifest |
| iOS | Not built (Windows host) |
| Future Telegram assistant | Documented only (`TELEGRAM_AUTH_SETUP.md` §8) |

Defects found during this task (fixed): (1) a shared `Query(...)` object made the callback read
`state` from the `code` parameter (caught by the new tests); (2) `httpx` was only a dev
dependency, so the rebuilt container failed to start (caught by the live smoke test; now pinned
in `requirements.txt`).

Checks run (2026-11-22, this session): backend `ruff check` clean, `ruff format --check` clean
(85 files), `pytest` **290 passed, 18 skipped** (38 new Telegram tests); integration (Docker
PostgreSQL + Redis) **18 passed**; `alembic upgrade head` + `alembic check` clean on the
integration DB; downgrade refused with an email-less account, then downgrade 0004 + upgrade OK on
an empty integration DB; dev DB upgraded to 0005; mutation checks (app PKCE check, state single
use, handoff single use, audience check, link bound to account, last-method check) each failed
the tests, code restored and re-tested; `docker compose config --quiet` OK; backend container
rebuilt, `/health/ready` ok, live smoke: providers `telegram: false`, start → 503
`provider_not_configured`, callback → 302 `status=expired`. Mobile: `flutter pub get`,
`dart format` (0 changed), `flutter analyze` clean, `flutter test` **287 passed** (21 new),
`flutter build apk --debug` built.

Dependencies: backend `httpx==0.28.1` (runtime pin; already in dev). Mobile
`flutter_web_auth_2: 5.1.0` (system-browser auth; 6.0.0 was released 3 days ago and not used).

### Live Telegram test (2026-11-22, user-authorized; details: TELEGRAM_AUTH_SETUP.md §5a)

Android phone, debug APK, `adb reverse`, local backend through a temporary ngrok tunnel
(stopped afterwards; `TELEGRAM_AUTH_ENABLED=false` again, `adb reverse` removed).
**Real Telegram sign-in worked**: account created without email or password, Telegram name as
display name, second sign-in returned to the same account. Found: the bot must be switched to
OpenID Connect in BotFather (legacy widget → `redirect_uri required`); three earlier attempts
were rejected after a successful code exchange for an unlogged reason — the backend now logs
the rejection reason type (`telegram_token_rejected`, no token data; test added). Not tested
live: cancellation, linking/unlinking, iOS.

Remaining limitations: no permanent public HTTPS callback; `nonce` optional (undocumented for this flow);
custom-scheme return until a verified App Link/Universal Link domain exists; Telegram mark drawn
in code (official asset to be added with approval); Google/Apple still unavailable in the app;
local workspaces still unencrypted (SQLCipher release blocker); iOS untested.

