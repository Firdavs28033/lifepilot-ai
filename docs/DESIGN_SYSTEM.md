# Design System

Material 3, token-based. Source: `apps/mobile/lib/core/theme/`.

## Status

| Item | Status |
|------|--------|
| Color tokens (seed + semantic status colors) | Implemented |
| Light / dark / system theme | Implemented |
| Typography tokens on the M3 type scale | Implemented |
| Spacing, radius and breakpoint tokens | Implemented |
| Loading / error states, responsive body | Implemented |
| Custom brand font | Deferred (platform font, Latin + Cyrillic safe) |
| Iconography, illustration, motion guidelines | Planned |
| Final brand palette & logo | Planned |

## Color

- `AppColors.brandSeed = #2563EB` drives `ColorScheme.fromSeed` for both brightnesses.
- Semantic colors via the `StatusColors` theme extension: `success`, `warning`, `danger`,
  each with light/dark values tuned for contrast on M3 surfaces.
- Features read colors from `Theme.of(context).colorScheme` or `StatusColors.of(context)`.
  **No raw hex values in feature code.**
- Status must never be conveyed by color alone: always pair with an icon and text.

## Typography (`AppTypography`)

M3 scale with heavier headline/title weights and relaxed body line height (1.45–1.5).
Respect the user's text scale; layouts must not clip at 200%.

## Spacing (`AppSpacing`)

4-pt scale: `xxs 2 · xs 4 · sm 8 · md 12 · lg 16 · xl 24 · xxl 32 · xxxl 48`.
Radii: `sm 8 · md 12 · lg 20`. Gap widgets: `gapSm`, `gapMd`, `gapLg`, `gapXl`.

## Layout (`AppBreakpoints`, `ResponsiveBody`)

| Window | Width | Horizontal padding |
|--------|-------|--------------------|
| compact | < 600 | 16 |
| medium | 600–839 | 24 |
| expanded | ≥ 840 | 32 |

Content width capped at 720 for readability.

## Components (Phase 01)

- `LoadingView` — spinner, optional message, `compact` variant; announces via live region.
- `ErrorView` — icon, localized message, optional retry. Never shows raw exception text.
- `ResponsiveBody` — centered, width-capped, size-aware padding.

## Localization in UI

- All strings from ARB files (`en` template, `uz` Latin, `ru`). Russian and Uzbek strings
  are often 20–40% longer than English: avoid fixed-width text containers.
- Language picker shows endonyms (English, Oʻzbekcha, Русский).

## Accessibility baseline

Minimum touch target 48dp, semantic labels on icon-only controls, WCAG AA contrast
target for text (to be verified with tooling — **unverified** in Phase 01).
