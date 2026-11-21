import 'package:material_ui/material_ui.dart';

import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';

/// Honest placeholder: LifePilot sends no notifications in Phase 02.
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.notificationsTitle)),
      body: LifeScrollBody(
        children: [
          LifeEmptyState(
            icon: Icons.notifications_none,
            title: l10n.notificationsEmptyTitle,
            message: l10n.notificationsEmptyMessage,
          ),
        ],
      ),
    );
  }
}
