import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/ai_controller.dart';

String aiErrorText(AppLocalizations l10n, AiErrorKind kind) => switch (kind) {
  AiErrorKind.offline => l10n.aiErrorOffline,
  AiErrorKind.unavailable => l10n.aiErrorUnavailable,
  AiErrorKind.consent => l10n.aiErrorConsent,
  AiErrorKind.quota => l10n.aiErrorQuota,
  AiErrorKind.busy => l10n.aiErrorBusy,
  AiErrorKind.failed => l10n.aiErrorFailed,
};

String aiActionLabel(AppLocalizations l10n, String type) => switch (type) {
  'create_task' => l10n.aiActionCreateTask,
  'update_task' => l10n.aiActionUpdateTask,
  'reschedule_task' => l10n.aiActionRescheduleTask,
  'update_priority' => l10n.aiActionUpdatePriority,
  'create_goal' => l10n.aiActionCreateGoal,
  'create_milestone' => l10n.aiActionCreateMilestone,
  'create_habit' => l10n.aiActionCreateHabit,
  'create_memory' => l10n.aiActionCreateMemory,
  _ => type,
};

/// Explains why AI is not available and what the user can do.
class AiUnavailableNotice extends StatelessWidget {
  const AiUnavailableNotice({super.key, required this.availability, this.onAction});

  final AiAvailability availability;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (icon, message, action) = switch (availability) {
      AiAvailability.signedOut => (
        Icons.person_outline,
        l10n.aiNeedsAccount,
        l10n.accountSignInOrCreate,
      ),
      AiAvailability.notConfigured => (Icons.cloud_off_outlined, l10n.aiNotConfigured, null),
      AiAvailability.needsConsent => (
        Icons.privacy_tip_outlined,
        l10n.aiNeedsConsent,
        l10n.aiTurnOn,
      ),
      AiAvailability.offline => (Icons.cloud_off_outlined, l10n.aiErrorOffline, l10n.accountRetry),
      _ => (Icons.hourglass_empty, l10n.coachWaiting, null),
    };
    return Column(
      key: Key('ai-unavailable-${availability.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LifeNotice(icon: icon, message: message),
        if (action != null && onAction != null) ...[
          AppSpacing.gapMd,
          LifeSecondaryButton(
            key: const Key('ai-unavailable-action'),
            label: action,
            onPressed: onAction,
          ),
        ],
      ],
    );
  }
}
