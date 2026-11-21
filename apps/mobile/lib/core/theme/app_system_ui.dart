import 'package:flutter/services.dart';

/// System bar styling for edge-to-edge layout.
///
/// The app draws behind the status and navigation bars, and both bars are
/// transparent. `systemNavigationBarContrastEnforced: false` stops Android from
/// painting its translucent grey scrim behind 3-button navigation, which showed
/// up as a grey band under the bottom navigation bar on device. Content stays
/// clear of the bars through SafeArea / NavigationBar insets.
abstract final class AppSystemUi {
  /// Call once at startup (Android 14 and below; 15+ is edge-to-edge by default).
  static Future<void> enableEdgeToEdge() =>
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  /// Overlay style for a theme of the given [brightness].
  static SystemUiOverlayStyle overlayFor(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final icons = isLight ? Brightness.dark : Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: const Color(0x00000000),
      statusBarIconBrightness: icons,
      // iOS: describes the status bar background, so it is the theme brightness.
      statusBarBrightness: brightness,
      systemNavigationBarColor: const Color(0x00000000),
      systemNavigationBarDividerColor: const Color(0x00000000),
      systemNavigationBarIconBrightness: icons,
      systemNavigationBarContrastEnforced: false,
      systemStatusBarContrastEnforced: false,
    );
  }
}
