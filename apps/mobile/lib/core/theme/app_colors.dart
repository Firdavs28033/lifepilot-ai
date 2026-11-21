import 'package:material_ui/material_ui.dart';

/// Centralised color tokens. Widgets must read colors from
/// `Theme.of(context).colorScheme` (or [StatusColors]), never from raw hex.
abstract final class AppColors {
  /// Brand seed for Material 3 tonal palettes: a calm, trustworthy teal-blue.
  static const Color brandSeed = Color(0xFF2563EB);

  // Semantic status tokens (light / dark variants).
  static const Color successLight = Color(0xFF15803D);
  static const Color successDark = Color(0xFF4ADE80);
  static const Color warningLight = Color(0xFFB45309);
  static const Color warningDark = Color(0xFFFBBF24);
  static const Color dangerLight = Color(0xFFB91C1C);
  static const Color dangerDark = Color(0xFFF87171);
}

/// Semantic colors not covered by [ColorScheme], exposed as a theme extension.
@immutable
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({required this.success, required this.warning, required this.danger});

  static const light = StatusColors(
    success: AppColors.successLight,
    warning: AppColors.warningLight,
    danger: AppColors.dangerLight,
  );

  static const dark = StatusColors(
    success: AppColors.successDark,
    warning: AppColors.warningDark,
    danger: AppColors.dangerDark,
  );

  final Color success;
  final Color warning;
  final Color danger;

  static StatusColors of(BuildContext context) =>
      Theme.of(context).extension<StatusColors>() ?? light;

  @override
  StatusColors copyWith({Color? success, Color? warning, Color? danger}) => StatusColors(
    success: success ?? this.success,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
  );

  @override
  StatusColors lerp(ThemeExtension<StatusColors>? other, double t) {
    if (other is! StatusColors) return this;
    return StatusColors(
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}
