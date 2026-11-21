import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'app_motion.dart';
import 'app_system_ui.dart';
import 'app_spacing.dart';
import 'app_typography.dart';

/// Builds the Material 3 light and dark themes from the shared tokens.
abstract final class AppTheme {
  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ColorScheme colorScheme(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final neutrals = isLight ? LifeColors.light : LifeColors.dark;
    return ColorScheme(
      brightness: brightness,
      // Light: #4F46E5 for AA contrast with white text (decision 17).
      primary: isLight ? AppColors.indigoDark : AppColors.indigoLight,
      onPrimary: isLight ? AppColors.lightSurface : AppColors.darkBackground,
      primaryContainer: isLight ? const Color(0xFFE0E7FF) : const Color(0xFF2E3170),
      onPrimaryContainer: isLight ? const Color(0xFF312E81) : const Color(0xFFE0E7FF),
      secondary: AppColors.indigo,
      onSecondary: AppColors.lightSurface,
      secondaryContainer: isLight ? const Color(0xFFEEF2FF) : const Color(0xFF232A45),
      onSecondaryContainer: isLight ? const Color(0xFF3730A3) : const Color(0xFFC7D2FE),
      tertiary: isLight ? AppColors.successText : AppColors.success,
      onTertiary: isLight ? AppColors.lightSurface : AppColors.darkBackground,
      error: isLight ? AppColors.errorText : AppColors.error,
      onError: AppColors.lightSurface,
      errorContainer: isLight ? const Color(0xFFFEE2E2) : const Color(0xFF3B1820),
      onErrorContainer: isLight ? const Color(0xFF7F1D1D) : const Color(0xFFFECACA),
      surface: neutrals.surface,
      onSurface: neutrals.textPrimary,
      onSurfaceVariant: neutrals.textSecondary,
      surfaceContainerLowest: isLight ? AppColors.lightSurface : AppColors.darkBackground,
      surfaceContainerLow: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      surfaceContainer: isLight ? AppColors.lightSurfaceMuted : AppColors.darkSurface,
      surfaceContainerHigh: isLight ? AppColors.lightSurfaceMuted : AppColors.darkSurfaceRaised,
      surfaceContainerHighest: isLight ? AppColors.lightBorder : AppColors.darkSurfaceRaised,
      outline: isLight ? const Color(0xFFCBD5E1) : const Color(0xFF3B4862),
      outlineVariant: neutrals.border,
      inverseSurface: isLight ? AppColors.lightTextPrimary : AppColors.darkTextPrimary,
      onInverseSurface: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      inversePrimary: isLight ? AppColors.indigoLight : AppColors.indigoDark,
      shadow: const Color(0xFF000000),
      scrim: const Color(0xFF000000),
      surfaceTint: Colors.transparent,
    );
  }

  static ThemeData _build(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    final scheme = colorScheme(brightness);
    final neutrals = isLight ? LifeColors.light : LifeColors.dark;
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: brightness);
    final text = AppTypography.textTheme(
      base.textTheme,
      primary: neutrals.textPrimary,
      secondary: neutrals.textSecondary,
    );
    const roundedMd = RoundedRectangleBorder(borderRadius: AppRadius.mdAll);

    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: neutrals.background,
      extensions: [isLight ? StatusColors.light : StatusColors.dark, neutrals],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ReducedMotionPageTransitionsBuilder(
            FadeForwardsPageTransitionsBuilder(),
          ),
          TargetPlatform.iOS: ReducedMotionPageTransitionsBuilder(
            CupertinoPageTransitionsBuilder(),
          ),
        },
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: neutrals.background,
        foregroundColor: neutrals.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: text.titleLarge,
        systemOverlayStyle: AppSystemUi.overlayFor(brightness),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: neutrals.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.lgAll,
          side: BorderSide(color: neutrals.border),
        ),
      ),
      dividerTheme: DividerThemeData(color: neutrals.border, space: 1, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, AppSizes.buttonHeight),
          shape: roundedMd,
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, AppSizes.buttonHeight),
          shape: roundedMd,
          side: BorderSide(color: neutrals.border),
          foregroundColor: neutrals.textPrimary,
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(AppSizes.minTouchTarget, AppSizes.minTouchTarget),
          shape: roundedMd,
          textStyle: text.labelLarge,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: neutrals.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        border: OutlineInputBorder(
          borderRadius: AppRadius.mdAll,
          borderSide: BorderSide(color: neutrals.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: AppRadius.mdAll,
          borderSide: BorderSide(color: neutrals.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppRadius.mdAll,
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: AppRadius.mdAll,
          borderSide: BorderSide(color: scheme.error),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.pillAll),
        side: BorderSide(color: neutrals.border),
        backgroundColor: neutrals.surface,
        selectedColor: scheme.primaryContainer,
        labelStyle: text.labelLarge,
        showCheckmark: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: neutrals.surface,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: const StadiumBorder(),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        // 64 dp + system gesture inset (NavigationBar applies SafeArea itself).
        height: 64,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: AppSizes.iconLg,
            color: states.contains(WidgetState.selected)
                ? scheme.onPrimaryContainer
                : neutrals.textSecondary,
          ),
        ),
        // Five labels share one phone width: no extra letter spacing, and the same
        // weight in both states so a label never widens (and wraps) when selected.
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => text.labelMedium?.copyWith(
            color: states.contains(WidgetState.selected) ? scheme.primary : neutrals.textSecondary,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: neutrals.surface,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: const StadiumBorder(),
        selectedIconTheme: IconThemeData(size: AppSizes.iconLg, color: scheme.onPrimaryContainer),
        unselectedIconTheme: IconThemeData(size: AppSizes.iconLg, color: neutrals.textSecondary),
        selectedLabelTextStyle: text.labelMedium?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(color: neutrals.textSecondary),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: neutrals.surface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: neutrals.border,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: neutrals.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.xlAll),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: roundedMd,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(color: scheme.onInverseSurface),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        iconColor: neutrals.textSecondary,
        shape: roundedMd,
      ),
      checkboxTheme: CheckboxThemeData(
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(6))),
        side: BorderSide(color: scheme.outline, width: 1.5),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: neutrals.accent),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: AppElevation.medium,
        highlightElevation: AppElevation.medium,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgAll),
      ),
    );
  }
}
