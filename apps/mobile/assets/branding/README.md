# LifePilot AI — brand assets

Official app icon: **Life Ascend — Variant 3** (approved 2026-11-21).
These files are build inputs only; they are **not** bundled into the app (not listed
under `flutter: assets:` in `pubspec.yaml`).

| File | Origin | Size | Used for |
|------|--------|------|----------|
| `lifepilot_icon_source.png` | **Original** (approved artwork, never modified) | 1254×1254 RGB | Input to the generator |
| `lifepilot_icon_1024.png` | Generated | 1024×1024 RGB, opaque | iOS AppIcon, Android legacy icons |
| `android_adaptive_background.png` | Generated | 1024×1024 RGB | Adaptive icon background layer |
| `android_adaptive_foreground.png` | Generated | 1024×1024 RGBA (white + alpha) | Adaptive foreground **and** Android 13 monochrome layer |
| `splash_symbol.png` | Generated | 768×768 RGBA | Native splash (Android ≤ 11, iOS), light + dark |
| `splash_symbol_android12.png` | Generated | 1152×1152 RGBA | Android 12+ splash icon (visible circle 768 px) |

## Regenerate everything

```bash
cd apps/mobile
dart run tool/branding/generate_brand_assets.dart   # source → files above
dart run flutter_launcher_icons                     # → android/ mipmaps + adaptive, ios/ AppIcon
dart run flutter_native_splash:create               # → android/ splash + styles, ios/ LaunchScreen
```

After `flutter_native_splash:create`, revert its cosmetic rewrite of `ios/Runner/Info.plist`
(it re-indents the file and adds the default `UIStatusBarHidden = false`). After
`flutter_launcher_icons`, revert `ios/Runner.xcodeproj/project.pbxproj` if it changed
`ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS` (a known side effect of
v0.14.4; the project already uses the default `AppIcon`).

## How the generator works (no redrawing)

1. Removes the white canvas (flood fill from the border) and fills the four corners by
   extending the tile's own edge colours, giving a full-bleed square.
2. Fits a smooth gradient to background pixels and separates the white symbol as
   white + alpha (lavender shading = white at partial alpha over indigo). The script prints
   the recomposite error so the separation can be checked.
3. Places the tile at 78% of the 108 dp adaptive canvas: sparkle, figure and arcs fall
   inside the circular launcher mask; the ribbon's tile-clipped end stays hidden.
4. Splash uses the symbol only (not the rounded tile) inside the Android 12 icon circle with
   a soft edge fade. All outputs are downscaled from the source; nothing is upscaled.

To replace the artwork, overwrite `lifepilot_icon_source.png` with a higher-resolution or
updated **approved** export and run the three commands above.
