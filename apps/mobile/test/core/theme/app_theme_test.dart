import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/theme/app_colors.dart';
import 'package:lifepilot/core/theme/app_theme.dart';
import 'package:lifepilot/core/theme/theme_mode_controller.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/core/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('light and dark themes use Material 3 with matching brightness', () {
    final light = AppTheme.light();
    final dark = AppTheme.dark();
    expect(light.useMaterial3, isTrue);
    expect(dark.useMaterial3, isTrue);
    expect(light.colorScheme.brightness, Brightness.light);
    expect(dark.colorScheme.brightness, Brightness.dark);
  });

  test('themes use the LifePilot palette', () {
    final light = AppTheme.light();
    final dark = AppTheme.dark();
    expect(light.scaffoldBackgroundColor, const Color(0xFFF8FAFC));
    expect(light.colorScheme.surface, const Color(0xFFFFFFFF));
    expect(light.colorScheme.onSurface, const Color(0xFF0F172A));
    expect(light.colorScheme.onSurfaceVariant, const Color(0xFF64748B));
    expect(light.colorScheme.outlineVariant, const Color(0xFFE2E8F0));
    expect(dark.scaffoldBackgroundColor, const Color(0xFF0B1020));
    expect(dark.colorScheme.surface, const Color(0xFF151C2F));
    expect(dark.colorScheme.onSurface, const Color(0xFFF8FAFC));
    expect(dark.colorScheme.outlineVariant, const Color(0xFF293548));
    expect(light.extension<LifeColors>()!.accent, const Color(0xFF6366F1));
  });

  test('primary button text meets WCAG AA (4.5:1) in both themes', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      final s = theme.colorScheme;
      expect(_contrast(s.primary, s.onPrimary), greaterThanOrEqualTo(4.5));
      expect(_contrast(s.surface, s.onSurface), greaterThanOrEqualTo(4.5));
      expect(_contrast(s.surface, s.onSurfaceVariant), greaterThanOrEqualTo(4.5));
    }
  });

  test('themes expose status and neutral token extensions', () {
    expect(AppTheme.light().extension<StatusColors>(), StatusColors.light);
    expect(AppTheme.dark().extension<StatusColors>(), StatusColors.dark);
    expect(AppTheme.light().extension<LifeColors>(), LifeColors.light);
    expect(AppTheme.dark().extension<LifeColors>(), LifeColors.dark);
  });

  test('window size breakpoints', () {
    expect(windowSizeForWidth(360), WindowSize.compact);
    expect(windowSizeForWidth(700), WindowSize.medium);
    expect(windowSizeForWidth(1200), WindowSize.expanded);
  });

  test('theme mode persists and restores', () {
    final store = InMemoryPreferencesStore();
    final container = testContainer(store: store);
    expect(container.read(themeModeControllerProvider), ThemeMode.system);
    container.read(themeModeControllerProvider.notifier).setThemeMode(ThemeMode.dark);
    expect(store.values[PreferenceKeys.themeMode], 'dark');

    final restored = testContainer(store: store);
    expect(restored.read(themeModeControllerProvider), ThemeMode.dark);
  });
}
