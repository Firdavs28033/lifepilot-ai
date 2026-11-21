import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/theme/app_colors.dart';
import 'package:lifepilot/core/theme/app_theme.dart';
import 'package:lifepilot/core/widgets/responsive_layout.dart';

void main() {
  test('light and dark themes use Material 3 with matching brightness', () {
    final light = AppTheme.light();
    final dark = AppTheme.dark();

    expect(light.useMaterial3, isTrue);
    expect(dark.useMaterial3, isTrue);
    expect(light.colorScheme.brightness, Brightness.light);
    expect(dark.colorScheme.brightness, Brightness.dark);
    expect(light.colorScheme.surface, isNot(dark.colorScheme.surface));
  });

  test('themes expose status color tokens', () {
    expect(AppTheme.light().extension<StatusColors>(), StatusColors.light);
    expect(AppTheme.dark().extension<StatusColors>(), StatusColors.dark);
  });

  test('window size breakpoints', () {
    expect(windowSizeForWidth(360), WindowSize.compact);
    expect(windowSizeForWidth(700), WindowSize.medium);
    expect(windowSizeForWidth(1200), WindowSize.expanded);
  });
}
