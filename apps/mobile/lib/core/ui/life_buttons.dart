import 'package:material_ui/material_ui.dart';

import '../theme/app_motion.dart';
import '../theme/app_spacing.dart';

/// Subtle press-down scale for tappable surfaces. Instant when reduced
/// motion is on; never blocks the tap itself.
class LifePressFeedback extends StatefulWidget {
  const LifePressFeedback({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<LifePressFeedback> createState() => _LifePressFeedbackState();
}

class _LifePressFeedbackState extends State<LifePressFeedback> {
  bool _pressed = false;

  void _set(bool value) {
    if (widget.enabled && _pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: AppMotion.duration(context, AppMotion.fast),
        curve: AppMotion.standard,
        child: widget.child,
      ),
    );
  }
}

/// Primary call to action (filled).
class LifePrimaryButton extends StatelessWidget {
  const LifePrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = true,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expand;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final child = loading
        ? SizedBox.square(
            dimension: AppSizes.iconMd,
            child: CircularProgressIndicator(strokeWidth: 2, color: onPrimary),
          )
        : Text(label, textAlign: TextAlign.center);
    final button = icon == null || loading
        ? FilledButton(onPressed: loading ? null : onPressed, child: child)
        : FilledButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: AppSizes.iconMd),
            label: child,
          );
    return LifePressFeedback(
      enabled: onPressed != null && !loading,
      child: expand ? SizedBox(width: double.infinity, child: button) : button,
    );
  }
}

/// Secondary action (outlined).
class LifeSecondaryButton extends StatelessWidget {
  const LifeSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, textAlign: TextAlign.center);
    final button = icon == null
        ? OutlinedButton(onPressed: onPressed, child: text)
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: AppSizes.iconMd),
            label: text,
          );
    return LifePressFeedback(
      enabled: onPressed != null,
      child: expand ? SizedBox(width: double.infinity, child: button) : button,
    );
  }
}
