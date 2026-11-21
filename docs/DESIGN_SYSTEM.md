# Design System

LifePilot's design language: calm, minimal, trustworthy. Material 3 underneath,
token-based on top. Source: `apps/mobile/lib/core/theme/` (tokens) and
`apps/mobile/lib/core/ui/` (components, imported via `core/ui/ui.dart`).

Principles: borders and tonal surfaces over heavy shadows; one accent color;
generous whitespace; no gradients; every status carries text + icon (never color alone);
honest states — empty states, unavailable features and storage limits are always labeled.

## Status

| Item | Status |
|------|--------|
| Color tokens (palette, semantic neutrals, status, chart palette) | Implemented (Phase 02) |
| Light / dark / system theme, persisted | Implemented |
| Typography tokens on the M3 type scale | Implemented |
| Spacing, radius, elevation, shadow, size, motion tokens | Implemented |
| Component library (26 components; refined in Phase 02.1) | Implemented |
| Reduced-motion support | Implemented |
| WCAG AA contrast for primary/surface text | Verified by unit test + `textContrastGuideline` on Today |
| Custom brand font | Deferred (platform font; decision 16) |
| App icon (Life Ascend — Variant 3), adaptive + themed icon, native splash | Implemented (Phase 02.2) |
| Illustrations | Planned |
| RTL layouts | Prepared (directional paddings/alignments), not tested — no RTL language yet |

## Brand assets (Phase 02.2)

Official icon: **Life Ascend — Variant 3**: violet → deep-indigo gradient, ascending human
figure, four-point sparkle, orbital arcs and a flowing white/lavender ribbon. The logo is
used exactly as approved; it is never redrawn or recoloured.

| Asset | Spec |
|-------|------|
| Source | `apps/mobile/assets/branding/lifepilot_icon_source.png` — 1254×1254, original, untouched |
| Master | 1024×1024 full-bleed, opaque, no white corners (platforms apply their own masks) |
| Android adaptive | Background = gradient; foreground = symbol (white + alpha) with the tile at 78% of the 108 dp canvas; foreground inset 0%; same foreground as Android 13 monochrome |
| iOS | AppIcon set generated from the master, alpha removed, no pre-rounded corners |
| Splash | Background `#4F46E5` (dark mode `#0B1020`); symbol only, inside the Android 12 icon circle with a soft edge; no animation, no delay, no text |

Mask safety (measured by the generator): the sparkle reaches 0.321 and the figure 0.242 of
the canvas from centre; the circular mask shows 0.333. Generation is reproducible; see
`apps/mobile/assets/branding/README.md`.

## Color (`AppColors` → `ColorScheme`, `LifeColors`, `StatusColors`)

Hex values live only in `core/theme/`. Features read `Theme.of(context).colorScheme`,
`LifeColors.of(context)` or `StatusColors.of(context)`.

| Token | Light | Dark |
|-------|-------|------|
| Background (`LifeColors.background`) | `#F8FAFC` | `#0B1020` |
| Surface | `#FFFFFF` | `#151C2F` |
| Text primary (`onSurface`) | `#0F172A` | `#F8FAFC` |
| Text secondary (`onSurfaceVariant`) | `#64748B` | `#94A3B8` |
| Border (`outlineVariant`) | `#E2E8F0` | `#293548` |
| `colorScheme.primary` (buttons) | `#4F46E5` (primary dark) | `#818CF8` (accent) |
| `LifeColors.accent` (progress, highlights) | `#6366F1` (indigo) | `#818CF8` |
| Success / warning / error fills | `#22C55E` / `#F59E0B` / `#EF4444` | same |

- Light `primary` uses `#4F46E5` because white text on `#6366F1` is ≈4.4:1 (below AA);
  `#4F46E5` gives ≈6.3:1 (decision 17). `#6366F1` remains the brand accent.
- Status fills are for icons/tints; status **text** uses `successText`/`warningText`/
  `dangerText`, which meet AA on light surfaces.
- Habit "missed" uses the warning tone, not danger — tracking is supportive, not punitive.
- Charts use `LifeColors.chartColor(i)` (indigo, sky, emerald, amber, rose, violet, slate).

## Typography (`AppTypography`)

Platform font (Roboto / SF Pro): full Latin, Cyrillic and Uzbek Latin (Oʻ, gʻ) coverage.
System text scaling is always respected; layouts are tested at 200%.

| Token | M3 role | Notes |
|-------|---------|-------|
| Display | `display*` | w700, tight tracking — onboarding hero |
| Headline | `headline*` | w600–700 — screen titles, detail titles |
| Title | `title*` | w600 — section headers, card titles |
| Body | `body*` | line height 1.45–1.5 |
| Label | `label*` | w600 — buttons, chips |
| Caption | `bodySmall` | secondary color — timestamps, helper text (`AppTypography.caption`) |

## Spacing & shape

8-pt grid (`AppSpacing`): `xs 4 · sm 8 · md 12 · lg 16 · xl 24 · xxl 32 · xxxl 48`
(`xs` and `md` are half-steps for inline spacing). Gap widgets `gapXs…gapXxl`.

| Token set | Values |
|-----------|--------|
| `AppRadius` | sm 8 · md 12 (inputs, buttons) · lg 16 (cards) · xl 24 (sheets, dialogs) · pill |
| `AppElevation` | none 0 · low 1 · medium 3 (rarely used; borders preferred) |
| `AppShadows.soft` | one soft shadow, light theme only |
| `AppSizes` | touch target 48 · button 52 · icons 16/20/24 · avatar 40/72 · ring 44/128 · chart 140 |
| `AppBreakpoints` | compact < 600 · medium 600–839 · expanded ≥ 840 · content max 720 |

## Motion (`AppMotion`)

| Token | Duration | Use |
|-------|----------|-----|
| `fast` | 150 ms | press feedback |
| `medium` | 250 ms | check toggles, chips, day cells, card entrance |
| `slow` | 350 ms | progress ring / bars, onboarding page change |

Curves: `standard` (easeOutCubic), `emphasized`. **Every animation goes through
`AppMotion.duration(context, …)`, which returns zero when the OS requests reduced
motion**; page transitions use `ReducedMotionPageTransitionsBuilder`. No continuous or
looping animations. Animations never block input. Tab switches are instant (platform norm).

## Components (`core/ui`)

| Component | Purpose |
|-----------|---------|
| `LifePrimaryButton` / `LifeSecondaryButton` | Filled / outlined actions with press-scale feedback, loading state |
| `LifePressFeedback` | Subtle 0.97 press scale for any tappable surface |
| `LifeTextField` | Labeled input (label always visible), validation, max length |
| `LifePickerField` | Date/time picker row with optional clear and error text |
| `LifeCard` / `LifeEntrance` | Bordered surface (optional tap); one-shot fade-rise entrance |
| `LifeProgressRing` | Animated ring; `null` value = "no data" (empty track, never fake 0%) |
| `LifeStatCard` | Label + value + caption metric |
| `LifeTaskTile` / `LifeHabitTile` / `LifeCheck` | Rows with accessible, animated completion check (own semantics node); task tile has an optional priority accent strip + clock-prefixed time |
| `LifeGoalCard` | Goal summary; bar only when milestones exist |
| `LifeSectionHeader` | Section title (semantic header) + optional action |
| `LifeEmptyState` / `LifeLoadingState` / `LifeErrorState` | Standard states (empty: layered icon, modest height, primary + secondary action); errors never show raw exception text |
| `LifeInfoPill` | Compact transparency pill (e.g. "Saved on this device · works offline"); tap opens a sheet with the full text; screen readers get the full text |
| `LifeSegmentedControl` | Equal-width segmented control; labels wrap instead of overflowing; 48 dp targets; replaces Material `SegmentedButton` |
| `LifeSettingsGroup` / `LifeSettingsTile` | Grouped settings card with hairline dividers; row with icon, one-line subtitle, trailing value + chevron |
| `showLifeOptionSheet` | Single-choice bottom sheet (language, first day of week) |
| `LifeQuickActionTile` | Creation shortcut tile (icon in tinted square + short label; full action as semantics label) |
| `LifeNotice` | Inline transparency notice (storage limits, AI availability, habit hints) |
| `LifeBottomNavigation` / `LifeNavigationRail` | 5-tab navigation (rail ≥ 840 dp) |
| `LifeDateSelector` | Week strip with prev/next, today ring, item dots |
| `LifeBadge` / `LifePriorityBadge` | Tone pills with icon + text |
| `LifeConfirmationDialog` | Confirm destructive actions |
| `LifeSnackbar` | Floating feedback with optional Undo |
| `showLifeNotAvailableSheet` | Honest "coming in a later update" sheet (no fake buttons) |
| `LifeBarChart` / `LifeDistributionBar` | Lightweight charts, no dependency (decision 15) |
| `LifeScrollBody` / `ResponsiveBody` | Width-capped, size-aware page bodies |

## Navigation & screen decisions (Phase 02)

- Five tabs: **Today · Planner · AI Coach · Insights · Profile**. Bottom bar on phones,
  rail on wide screens. Each tab keeps its state; re-tapping a tab returns to its root;
  system back on another tab returns to Today.
- Goals and Habits are not tabs: they open from Today ("Goals" card, "See all", quick
  actions) to keep navigation at five destinations.
- Forms and details are full-screen routes over the shell with Save in the app bar and
  at the bottom (reachable at any text size).
- Unavailable features (focus sessions, activity journal, voice input, notifications,
  legal documents, data export, AI memory) are visibly labeled — never decorative.

## System bars (edge-to-edge)

The app draws behind transparent status and navigation bars (`AppSystemUi`): no system
contrast scrim (it showed as a grey band under 3-button navigation on device), icon
brightness follows the theme, and the same style is set on `AppBarTheme`. Content stays
clear of the bars via `SafeArea` and `NavigationBar`'s own inset handling.

## Phase 02.1 refinement decisions

- **One primary action per screen.** Planner, Goals and Habits keep only the FAB; empty
  states there have no duplicate button. Lists reserve `AppSpacing.fabClearance` (96 dp).
- **Transparency without banners.** The local-storage notice is a `LifeInfoPill`; the
  full explanation is one tap away (and fully read by screen readers).
- **Today hierarchy:** date (accent label) + greeting headline → progress card (ring +
  count; first-use CTA when empty) → priorities card (tinted, numbered, checkable) →
  Create (3 tiles) → schedule → habits → activity → goals → AI placeholder → "Coming soon"
  group (focus, journal) with `Soon` badges.
- **AI Coach unavailable state:** dedicated "not connected" state, status badge in the
  header, capabilities listed as future items (not tappable prompts), composer and voice
  disabled with an explanatory hint. The conversation UI is unchanged for a future service.
- **Settings:** grouped (Appearance · Preferences · Privacy · About); language and first day
  of week are compact rows that open option sheets; theme and time format use
  `LifeSegmentedControl`; placeholder descriptions shortened to one line.
- **Navigation bar:** 64 dp + system gesture inset (no extra padding), 24 dp icons in every
  state, pill indicator, accent-coloured label for the active tab. Labels: single line, letter
  spacing 0, same weight in both states, text scale capped at 1.0 (measured with Roboto: five
  labels must fit 360 dp in en/uz/ru). Long names get a short bar label (`shortLabel`); the
  full name stays in the tooltip, screen-reader label and navigation rail.
- **Forms:** leaving a form with unsaved edits asks "Discard changes?" (`LifeDiscardGuard`).
- **Long strings:** every tab verified at 200% text in Russian and Uzbek on 320×568 and
  412×891 (Galaxy S25 Ultra) without overflow.

Previews (rendered off-device with Roboto at 412×891 @3×; test-seeded sample data):
`docs/previews/phase-02.1/`.

## Insights formulas (no hidden math, no composite score)

| Metric | Formula |
|--------|---------|
| Daily completion | done tasks ÷ planned tasks today (no tasks → "no data") |
| Weekly performance | same ratio per day of the current week |
| Productivity trend | completed tasks this week vs last week (counts) |
| Habit consistency | done ÷ (done + missed) over the last 7 days; unrecorded days excluded |
| Goal progress | done milestones ÷ milestones (no milestones → no value) |
| Time distribution | sum of planned durations by category (tasks without an end time excluded and counted) |
| Life balance | share of this week's tasks by category |

## Localization in UI

All strings come from ARB files (`en` template/fallback, `uz` Latin, `ru`); 312 keys.
Placeholders are declared in reading order so generated method parameters match call
sites (guarded by `test/core/l10n/messages_test.dart`). User-authored text is never translated.
Dates, weekdays, percentages and times are formatted with the active locale
(`LifeFormat`) and the 12/24-hour preference. Russian and Uzbek run 20–40% longer than
English: no fixed-width text containers; chips wrap.

## Accessibility baseline

48 dp touch targets; labels on every icon-only control (tooltips) and checkbox;
semantic headers; progress rings and charts expose text labels; contrast AA.
Automated checks: `androidTapTargetGuideline`, `labeledTapTargetGuideline`,
`textContrastGuideline` (Today, Planner, AI Coach, Insights, Profile — light and dark). Not yet verified with TalkBack/VoiceOver
on a device.
