import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'life_buttons.dart';

/// Telegram's paper-plane mark on its brand-blue circle, drawn in code (no network asset).
///
/// A simplified rendering of the mark; replace it with the official asset from Telegram's
/// brand resources once downloaded with approval (docs/TELEGRAM_AUTH_SETUP.md §7).
class TelegramMark extends StatelessWidget {
  const TelegramMark({super.key, this.size = AppSizes.iconLg});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: const _TelegramMarkPainter()),
  );
}

class _TelegramMarkPainter extends CustomPainter {
  const _TelegramMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 240;
    canvas.drawCircle(Offset(120 * s, 120 * s), 120 * s, Paint()..color = AppColors.telegram);
    final plane = Path()
      ..moveTo(54 * s, 119 * s)
      ..lineTo(170 * s, 72 * s)
      ..lineTo(151 * s, 172 * s)
      ..lineTo(117 * s, 149 * s)
      ..lineTo(100 * s, 165 * s)
      ..lineTo(97 * s, 139 * s)
      ..lineTo(146 * s, 94 * s)
      ..lineTo(85 * s, 131 * s)
      ..close();
    canvas.drawPath(plane, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// "Continue with Telegram": Telegram blue with white mark and label, same size and
/// press feedback as the other LifePilot buttons.
class LifeTelegramButton extends StatelessWidget {
  const LifeTelegramButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final button = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.telegram,
        foregroundColor: Colors.white,
        disabledBackgroundColor: AppColors.telegramDark,
        disabledForegroundColor: Colors.white,
        minimumSize: const Size.fromHeight(AppSizes.buttonHeight),
      ),
      onPressed: enabled ? onPressed : null,
      child: loading
          ? const SizedBox.square(
              dimension: AppSizes.iconMd,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // White disc behind the blue mark keeps it visible on the blue button.
                const DecoratedBox(
                  decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Padding(
                    padding: EdgeInsets.all(1),
                    child: TelegramMark(size: AppSizes.iconMd),
                  ),
                ),
                AppSpacing.gapSm,
                Flexible(child: Text(label, textAlign: TextAlign.center)),
              ],
            ),
    );
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      enabled: enabled,
      onTap: enabled ? onPressed : null,
      child: LifePressFeedback(
        enabled: enabled,
        child: SizedBox(width: double.infinity, child: button),
      ),
    );
  }
}
