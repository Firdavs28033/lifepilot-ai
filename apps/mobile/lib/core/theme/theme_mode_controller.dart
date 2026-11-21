import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../preferences/preferences_store.dart';

/// Holds the user's theme choice (default: follow the system), persisted locally.
class ThemeModeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final stored = ref.watch(preferencesStoreProvider).getString(PreferenceKeys.themeMode);
    return ThemeMode.values.firstWhere((m) => m.name == stored, orElse: () => ThemeMode.system);
  }

  void setThemeMode(ThemeMode mode) {
    state = mode;
    ref.read(preferencesStoreProvider).setString(PreferenceKeys.themeMode, mode.name);
  }
}

final themeModeControllerProvider = NotifierProvider<ThemeModeController, ThemeMode>(
  ThemeModeController.new,
);
