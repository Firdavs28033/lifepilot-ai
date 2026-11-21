// Edge-to-edge system bars: found on a Galaxy S25 Ultra (3-button navigation),
// where Android's contrast scrim drew a grey band under the bottom navigation.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/core/theme/app_system_ui.dart';

import '../../helpers/test_app.dart';

void main() {
  test('overlay is transparent, scrim-free and theme-aware', () {
    final light = AppSystemUi.overlayFor(Brightness.light);
    final dark = AppSystemUi.overlayFor(Brightness.dark);
    for (final s in [light, dark]) {
      expect(s.systemNavigationBarColor, const Color(0x00000000));
      expect(s.systemNavigationBarDividerColor, const Color(0x00000000));
      expect(s.statusBarColor, const Color(0x00000000));
      expect(s.systemNavigationBarContrastEnforced, isFalse);
      expect(s.systemStatusBarContrastEnforced, isFalse);
    }
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
    expect(light.statusBarIconBrightness, Brightness.dark);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);
    expect(dark.statusBarIconBrightness, Brightness.light);
  });

  for (final (mode, icons) in [('light', Brightness.dark), ('dark', Brightness.light)]) {
    testWidgets('running app applies the overlay ($mode theme)', (tester) async {
      await pumpLifeApp(tester, prefs: {PreferenceKeys.themeMode: mode});
      final applied = SystemChrome.latestStyle;
      expect(applied, isNotNull);
      expect(applied!.systemNavigationBarColor, const Color(0x00000000));
      expect(applied.systemNavigationBarContrastEnforced, isFalse);
      expect(applied.systemNavigationBarIconBrightness, icons);
      expect(applied.statusBarIconBrightness, icons);
    });
  }
}
