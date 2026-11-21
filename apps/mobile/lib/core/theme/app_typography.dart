import 'package:material_ui/material_ui.dart';

/// Typography tokens on the Material 3 type scale.
///
/// Font: the platform system font (Roboto on Android, SF Pro on iOS). Both
/// cover Latin, Cyrillic and Uzbek Latin (Oʻ oʻ Gʻ gʻ) and respect the user's
/// text scale. A brand typeface is deferred (see ARCHITECTURE decision 16).
///
/// Token → M3 role:
/// display → display*, headline → headline*, title → title*,
/// body → body*, label → label*, caption → bodySmall (secondary color).
abstract final class AppTypography {
  static TextTheme textTheme(TextTheme base, {required Color primary, required Color secondary}) {
    final themed = base.apply(bodyColor: primary, displayColor: primary);
    return themed.copyWith(
      displayLarge: themed.displayLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -1),
      displayMedium: themed.displayMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
      ),
      displaySmall: themed.displaySmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5),
      headlineLarge: themed.headlineLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      headlineMedium: themed.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      headlineSmall: themed.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
      titleLarge: themed.titleLarge?.copyWith(fontWeight: FontWeight.w600),
      titleMedium: themed.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: themed.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      bodyLarge: themed.bodyLarge?.copyWith(height: 1.5),
      bodyMedium: themed.bodyMedium?.copyWith(height: 1.45),
      bodySmall: themed.bodySmall?.copyWith(height: 1.4, color: secondary),
      labelLarge: themed.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      labelMedium: themed.labelMedium?.copyWith(fontWeight: FontWeight.w600),
      labelSmall: themed.labelSmall?.copyWith(color: secondary),
    );
  }

  /// Caption token: small secondary text (timestamps, helper lines).
  static TextStyle? caption(BuildContext context) => Theme.of(context).textTheme.bodySmall;
}
