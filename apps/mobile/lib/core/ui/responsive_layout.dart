import 'package:material_ui/material_ui.dart';

import '../theme/app_spacing.dart';

enum WindowSize { compact, medium, expanded }

WindowSize windowSizeForWidth(double width) {
  if (width < AppBreakpoints.compact) return WindowSize.compact;
  if (width < AppBreakpoints.medium) return WindowSize.medium;
  return WindowSize.expanded;
}

/// Centers content, caps its width on large screens and applies
/// size-appropriate horizontal padding.
class ResponsiveBody extends StatelessWidget {
  const ResponsiveBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = windowSizeForWidth(constraints.maxWidth);
        final horizontal = switch (size) {
          WindowSize.compact => AppSpacing.lg,
          WindowSize.medium => AppSpacing.xl,
          WindowSize.expanded => AppSpacing.xxl,
        };
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: AppBreakpoints.maxContentWidth),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontal, vertical: AppSpacing.xl),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// Horizontal page padding for a given width.
double pagePaddingForWidth(double width) => switch (windowSizeForWidth(width)) {
  WindowSize.compact => AppSpacing.lg,
  WindowSize.medium => AppSpacing.xl,
  WindowSize.expanded => AppSpacing.xxl,
};

/// Scrollable page body: width-capped, centered, size-aware padding, and
/// extra bottom space so content never hides behind navigation or the keyboard.
class LifeScrollBody extends StatelessWidget {
  const LifeScrollBody({
    super.key,
    required this.children,
    this.controller,
    this.bottomPadding = AppSpacing.xxxl,
  });

  final List<Widget> children;
  final ScrollController? controller;

  /// Space below the last item. Use [AppSpacing.fabClearance] on screens with a FAB.
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal = pagePaddingForWidth(constraints.maxWidth);
        final extra = (constraints.maxWidth - AppBreakpoints.maxContentWidth) / 2;
        final side = extra > horizontal ? extra : horizontal;
        return ListView(
          controller: controller,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          // Edge-to-edge: on screens without a bottom bar (forms, details) the system
          // navigation inset is still in MediaQuery padding, so keep content above it.
          // Inside the tab shell the Scaffold already removed it (no double padding).
          padding: EdgeInsets.fromLTRB(
            side,
            AppSpacing.sm,
            side,
            bottomPadding + MediaQuery.paddingOf(context).bottom,
          ),
          children: children,
        );
      },
    );
  }
}
