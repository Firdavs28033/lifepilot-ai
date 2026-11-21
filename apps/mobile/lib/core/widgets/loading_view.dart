import 'package:material_ui/material_ui.dart';

import '../theme/app_spacing.dart';

/// Reusable loading state. Pass [message] for screen-level loading;
/// omit it for inline spinners.
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.message, this.compact = false});

  final String? message;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final indicator = SizedBox.square(
      dimension: compact ? 16 : 32,
      child: CircularProgressIndicator(strokeWidth: compact ? 2 : 3),
    );
    if (message == null) return Center(child: indicator);

    return Semantics(
      liveRegion: true,
      label: message,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            indicator,
            AppSpacing.gapMd,
            Text(message!, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
