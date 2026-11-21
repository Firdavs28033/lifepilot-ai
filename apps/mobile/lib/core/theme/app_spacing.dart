import 'package:flutter/widgets.dart';

/// 8-point spacing scale. `xs` (4) and `md` (12) are half-steps for tight
/// inline spacing; everything else is a multiple of 8.
abstract final class AppSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;

  /// Bottom space so the last list item can scroll clear of a FAB.
  static const double fabClearance = 96;

  static const SizedBox gapXs = SizedBox(width: xs, height: xs);
  static const SizedBox gapSm = SizedBox(width: sm, height: sm);
  static const SizedBox gapMd = SizedBox(width: md, height: md);
  static const SizedBox gapLg = SizedBox(width: lg, height: lg);
  static const SizedBox gapXl = SizedBox(width: xl, height: xl);
  static const SizedBox gapXxl = SizedBox(width: xxl, height: xxl);
}

/// Corner radius tokens.
abstract final class AppRadius {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double pill = 999;

  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlAll = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
}

/// Elevation levels. LifePilot prefers borders and tonal surfaces over shadows.
abstract final class AppElevation {
  static const double none = 0;
  static const double low = 1;
  static const double medium = 3;
}

/// Soft shadows for floating elements (light theme only; dark uses borders).
abstract final class AppShadows {
  static List<BoxShadow> soft(Brightness brightness) => brightness == Brightness.dark
      ? const []
      : const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 16, offset: Offset(0, 4))];
}

/// Component dimensions.
abstract final class AppSizes {
  static const double minTouchTarget = 48;
  static const double buttonHeight = 52;
  static const double iconSm = 16;
  static const double iconMd = 20;
  static const double iconLg = 24;
  static const double avatar = 40;
  static const double avatarLg = 72;
  static const double progressRingSm = 44;
  static const double progressRingLg = 128;
  static const double priorityDot = 8;
  static const double chartHeight = 140;
}

/// Width breakpoints for responsive layouts.
abstract final class AppBreakpoints {
  static const double compact = 600;
  static const double medium = 840;

  /// Max readable content width on large screens.
  static const double maxContentWidth = 720;
}
