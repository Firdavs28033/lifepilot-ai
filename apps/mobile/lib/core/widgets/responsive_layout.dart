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
