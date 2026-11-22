import 'package:material_ui/material_ui.dart';

/// Raw brand palette. Hex colors are allowed only in `core/theme/`
/// (this file, plus derived container tones in `app_theme.dart`).
///
/// Widgets read colors from `Theme.of(context).colorScheme`, [StatusColors]
/// or [LifeColors] — never from [AppColors] directly.
abstract final class AppColors {
  // Brand
  static const Color indigo = Color(0xFF6366F1);
  static const Color indigoDark = Color(0xFF4F46E5);
  static const Color indigoLight = Color(0xFF818CF8);

  // Status
  static const Color success = Color(0xFF22C55E);
  static const Color warning = Color(0xFFF59E0B);
  static const Color error = Color(0xFFEF4444);

  // Light neutrals
  static const Color lightBackground = Color(0xFFF8FAFC);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightTextPrimary = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF64748B);
  static const Color lightBorder = Color(0xFFE2E8F0);

  // Dark neutrals
  static const Color darkBackground = Color(0xFF0B1020);
  static const Color darkSurface = Color(0xFF151C2F);
  static const Color darkTextPrimary = Color(0xFFF8FAFC);
  static const Color darkTextSecondary = Color(0xFF94A3B8);
  static const Color darkBorder = Color(0xFF293548);

  // Derived surface steps (tonal elevation without heavy shadows).
  static const Color lightSurfaceMuted = Color(0xFFF1F5F9);
  static const Color darkSurfaceRaised = Color(0xFF1C2438);
  static const Color darkSurfaceMuted = Color(0xFF111729);

  // Status text tones with AA contrast on light surfaces.
  static const Color successText = Color(0xFF15803D);
  static const Color warningText = Color(0xFFB45309);
  static const Color errorText = Color(0xFFDC2626);

  /// Categorical chart palette (distinguishable in light and dark themes).
  static const List<Color> chartPalette = [
    indigo,
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    warning,
    Color(0xFFF43F5E),
    Color(0xFFA855F7),
    Color(0xFF94A3B8),
  ];

  // Third-party brand colors, used only for that provider's sign-in control.
  /// Telegram brand blue (sign-in button background; white mark and label on top).
  static const Color telegram = Color(0xFF2AABEE);

  /// Darker Telegram blue for the pressed/disabled state and dark mode borders.
  static const Color telegramDark = Color(0xFF229ED9);
}

/// Status colors not covered by [ColorScheme].
///
/// `success`/`warning`/`danger` are fill/icon colors; the `*Text` variants are
/// for text on surfaces. Never convey status by color alone.
@immutable
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({
    required this.success,
    required this.warning,
    required this.danger,
    required this.successText,
    required this.warningText,
    required this.dangerText,
  });

  static const light = StatusColors(
    success: AppColors.success,
    warning: AppColors.warning,
    danger: AppColors.error,
    successText: AppColors.successText,
    warningText: AppColors.warningText,
    dangerText: AppColors.errorText,
  );

  static const dark = StatusColors(
    success: AppColors.success,
    warning: AppColors.warning,
    danger: AppColors.error,
    successText: AppColors.success,
    warningText: AppColors.warning,
    dangerText: AppColors.error,
  );

  final Color success;
  final Color warning;
  final Color danger;
  final Color successText;
  final Color warningText;
  final Color dangerText;

  static StatusColors of(BuildContext context) =>
      Theme.of(context).extension<StatusColors>() ?? light;

  @override
  StatusColors copyWith({
    Color? success,
    Color? warning,
    Color? danger,
    Color? successText,
    Color? warningText,
    Color? dangerText,
  }) => StatusColors(
    success: success ?? this.success,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    successText: successText ?? this.successText,
    warningText: warningText ?? this.warningText,
    dangerText: dangerText ?? this.dangerText,
  );

  @override
  StatusColors lerp(ThemeExtension<StatusColors>? other, double t) {
    if (other is! StatusColors) return this;
    return StatusColors(
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      successText: Color.lerp(successText, other.successText, t)!,
      warningText: Color.lerp(warningText, other.warningText, t)!,
      dangerText: Color.lerp(dangerText, other.dangerText, t)!,
    );
  }
}

/// Semantic neutral tokens from the LifePilot palette.
@immutable
class LifeColors extends ThemeExtension<LifeColors> {
  const LifeColors({
    required this.background,
    required this.surface,
    required this.surfaceMuted,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.accent,
    this.chart = AppColors.chartPalette,
  });

  static const light = LifeColors(
    background: AppColors.lightBackground,
    surface: AppColors.lightSurface,
    surfaceMuted: AppColors.lightSurfaceMuted,
    textPrimary: AppColors.lightTextPrimary,
    textSecondary: AppColors.lightTextSecondary,
    border: AppColors.lightBorder,
    accent: AppColors.indigo,
  );

  static const dark = LifeColors(
    background: AppColors.darkBackground,
    surface: AppColors.darkSurface,
    surfaceMuted: AppColors.darkSurfaceMuted,
    textPrimary: AppColors.darkTextPrimary,
    textSecondary: AppColors.darkTextSecondary,
    border: AppColors.darkBorder,
    accent: AppColors.indigoLight,
  );

  final Color background;
  final Color surface;
  final Color surfaceMuted;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;

  /// Brand accent for progress, highlights and selection indicators.
  final Color accent;

  /// Categorical series colors; use [chartColor] to index safely.
  final List<Color> chart;

  Color chartColor(int index) => chart[index % chart.length];

  static LifeColors of(BuildContext context) => Theme.of(context).extension<LifeColors>() ?? light;

  @override
  LifeColors copyWith({
    Color? background,
    Color? surface,
    Color? surfaceMuted,
    Color? textPrimary,
    Color? textSecondary,
    Color? border,
    Color? accent,
  }) => LifeColors(
    background: background ?? this.background,
    surface: surface ?? this.surface,
    surfaceMuted: surfaceMuted ?? this.surfaceMuted,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    border: border ?? this.border,
    accent: accent ?? this.accent,
  );

  @override
  LifeColors lerp(ThemeExtension<LifeColors>? other, double t) {
    if (other is! LifeColors) return this;
    return LifeColors(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      border: Color.lerp(border, other.border, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
    );
  }
}
