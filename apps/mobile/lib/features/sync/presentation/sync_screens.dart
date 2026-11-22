import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/data/app_database.dart';
import '../../../core/l10n/formatters.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/sync/sync_codec.dart';
import '../../../core/sync/sync_store.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/data_upload.dart';
import '../application/sync_controller.dart';

/// Rows of this workspace that were never synced (consent required to upload).
final unsyncedCountProvider = FutureProvider.autoDispose<int>((ref) async {
  final status = ref.watch(syncControllerProvider);
  if (!status.active) return 0;
  final rows = await SyncStore(ref.watch(appDatabaseProvider)).unsyncedRows();
  return rows.values.fold<int>(0, (sum, ids) => sum + ids.length);
});

final _conflictsProvider = StreamProvider.autoDispose<List<SyncConflictRow>>(
  (ref) => SyncStore(ref.watch(appDatabaseProvider)).watchConflicts(),
);

/// Compact sync block for Profile.
class SyncSection extends ConsumerWidget {
  const SyncSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(syncControllerProvider);
    final controller = ref.read(syncControllerProvider.notifier);
    final colors = LifeColors.of(context);
    final state = status.state;

    if (state == SyncState.localOnly) {
      return LifeSettingsGroup(
        title: l10n.syncTitle,
        children: [
          LifeSettingsTile(
            key: const Key('sync-status'),
            icon: Icons.phone_android_outlined,
            title: l10n.syncLocalOnly,
            subtitle: l10n.syncLocalOnlyBody,
          ),
        ],
      );
    }

    final (icon, label) = switch (state) {
      SyncState.synced => (Icons.cloud_done_outlined, l10n.syncSynced),
      SyncState.syncing => (Icons.sync, l10n.syncSyncing),
      SyncState.pending => (Icons.cloud_upload_outlined, l10n.syncPending),
      SyncState.offline => (Icons.cloud_off_outlined, l10n.syncOffline),
      SyncState.failed => (Icons.sync_problem_outlined, l10n.syncFailed),
      SyncState.attention => (Icons.report_outlined, l10n.syncAttention),
      SyncState.localOnly => (Icons.phone_android_outlined, l10n.syncLocalOnly),
    };
    final last = status.lastSyncedAt;
    final details = [
      last == null
          ? l10n.syncNever
          : l10n.syncLastSynced(
              LifeFormat.shortDate(context, last.toLocal()),
              LifeFormat.time(context, last.toLocal()),
            ),
      if (status.counts.pending > 0) l10n.syncPendingCount(status.counts.pending),
      if (state == SyncState.offline) l10n.syncOfflineBody,
      if (state == SyncState.failed) l10n.syncFailedBody,
    ].join('\n');
    final attention = status.counts.conflicts + status.counts.failed;
    final unsynced = ref.watch(unsyncedCountProvider).valueOrNull ?? 0;

    return LifeSettingsGroup(
      title: l10n.syncTitle,
      children: [
        LifeSettingsTile(
          key: const Key('sync-status'),
          icon: icon,
          title: label,
          subtitle: details,
          trailing: status.running
              ? const SizedBox.square(
                  dimension: AppSizes.iconMd,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : IconButton(
                  key: const Key('sync-now'),
                  tooltip: l10n.syncNow,
                  icon: Icon(Icons.sync, color: colors.accent),
                  onPressed: () => unawaited(controller.syncNow(userInitiated: true)),
                ),
        ),
        if (attention > 0)
          LifeSettingsTile(
            key: const Key('sync-attention'),
            icon: Icons.report_outlined,
            title: l10n.syncAttentionCount(attention),
            onTap: () => context.push(AppRoutes.syncConflicts),
          ),
        if (unsynced > 0)
          LifeSettingsTile(
            key: const Key('sync-upload-device'),
            icon: Icons.upload_outlined,
            title: l10n.syncUploadDeviceTitle,
            subtitle: l10n.syncUploadDeviceCount(unsynced),
            onTap: () => context.push(AppRoutes.syncUploadDevice),
          ),
        LifeSettingsTile(
          key: const Key('sync-import-guest'),
          icon: Icons.move_to_inbox_outlined,
          title: l10n.syncImportGuestTitle,
          onTap: () => context.push(AppRoutes.syncImportGuest),
        ),
      ],
    );
  }
}

/// Explicit consent before anything is uploaded: what, from where, to where.
class UploadConsentScreen extends ConsumerStatefulWidget {
  const UploadConsentScreen({super.key, required this.source});

  final UploadSource source;

  @override
  ConsumerState<UploadConsentScreen> createState() => _UploadConsentScreenState();
}

class _UploadConsentScreenState extends ConsumerState<UploadConsentScreen> {
  late final Future<UploadPreview> _preview = ref
      .read(dataUploadServiceProvider)
      .preview(widget.source);
  final _selected = {...UploadCategory.values};
  var _busy = false;

  Future<void> _confirm() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final service = ref.read(dataUploadServiceProvider);
      final count = widget.source == UploadSource.guest
          ? await service.importGuest(_selected)
          : await service.uploadDevice(_selected);
      unawaited(ref.read(syncControllerProvider.notifier).syncNow());
      if (!mounted) return;
      LifeSnackbar.show(context, l10n.syncUploadQueued(count));
      context.pop();
    } on Object {
      if (mounted) LifeSnackbar.show(context, l10n.accountErrorGeneric);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final guest = widget.source == UploadSource.guest;
    String label(UploadCategory c) => switch (c) {
      UploadCategory.tasks => l10n.syncCategoryTasks,
      UploadCategory.goals => l10n.syncCategoryGoals,
      UploadCategory.habits => l10n.syncCategoryHabits,
    };
    return Scaffold(
      appBar: AppBar(title: Text(guest ? l10n.syncImportGuestTitle : l10n.syncUploadDeviceTitle)),
      body: FutureBuilder<UploadPreview>(
        future: _preview,
        builder: (context, snapshot) {
          final preview = snapshot.data;
          if (preview == null) return const Center(child: CircularProgressIndicator());
          final total = preview.values.fold<int>(0, (a, b) => a + b);
          return LifeScrollBody(
            children: [
              Text(
                guest ? l10n.syncImportGuestBody : l10n.syncUploadDeviceBody,
                style: text.bodyMedium,
              ),
              AppSpacing.gapMd,
              Text(l10n.syncUploadServerNote, style: text.bodySmall),
              AppSpacing.gapXl,
              if (total == 0)
                Text(
                  l10n.syncNothingToUpload,
                  key: const Key('upload-nothing'),
                  style: text.bodyLarge,
                )
              else ...[
                for (final c in UploadCategory.values)
                  CheckboxListTile(
                    key: Key('upload-${c.name}'),
                    value: _selected.contains(c),
                    onChanged: preview[c] == 0
                        ? null
                        : (v) => setState(() => v! ? _selected.add(c) : _selected.remove(c)),
                    title: Text(label(c)),
                    subtitle: Text(l10n.syncItemCount(preview[c] ?? 0)),
                  ),
                AppSpacing.gapXl,
                LifePrimaryButton(
                  key: const Key('upload-confirm'),
                  label: guest ? l10n.syncImportConfirm : l10n.syncUploadConfirm,
                  loading: _busy,
                  onPressed: _busy || _selected.isEmpty ? null : _confirm,
                ),
              ],
              AppSpacing.gapMd,
              TextButton(onPressed: () => context.pop(), child: Text(l10n.cancel)),
            ],
          );
        },
      ),
    );
  }
}

/// Items the server did not accept, with the user's choices (docs/CONFLICT_RESOLUTION.md §4).
class SyncConflictsScreen extends ConsumerWidget {
  const SyncConflictsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final conflicts = ref.watch(_conflictsProvider).valueOrNull;
    final store = SyncStore(ref.watch(appDatabaseProvider));
    final sync = ref.read(syncControllerProvider.notifier);

    Future<void> act(Future<void> Function() action) async {
      await action();
      unawaited(sync.syncNow());
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.syncConflictsTitle)),
      body: conflicts == null
          ? const Center(child: CircularProgressIndicator())
          : conflicts.isEmpty
          ? LifeEmptyState(
              icon: Icons.cloud_done_outlined,
              title: l10n.syncConflictsEmpty,
              message: l10n.syncConflictsEmptyBody,
            )
          : LifeScrollBody(
              children: [
                Text(l10n.syncConflictsIntro, style: Theme.of(context).textTheme.bodyMedium),
                AppSpacing.gapLg,
                for (final c in conflicts) ...[
                  _ConflictCard(
                    conflict: c,
                    onKeepLocal: () => act(() => store.keepLocal(c)),
                    onUseServer: () => act(() => store.useServer(c)),
                    onRetry: () => act(() => store.retryFailed(c)),
                  ),
                  AppSpacing.gapMd,
                ],
              ],
            ),
    );
  }
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({
    required this.conflict,
    required this.onKeepLocal,
    required this.onUseServer,
    required this.onRetry,
  });

  final SyncConflictRow conflict;
  final VoidCallback onKeepLocal;
  final VoidCallback onUseServer;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final c = conflict;
    final local = c.localPayload == null ? null : jsonDecode(c.localPayload!) as Map;
    final server = c.serverPayload == null ? null : jsonDecode(c.serverPayload!) as Map;
    final name =
        (local?['title'] ?? server?['title'] ?? local?['record_date'] ?? server?['record_date'])
            as String? ??
        l10n.syncDeletedItem;
    final type = switch (c.entityType) {
      SyncEntity.task => l10n.syncTypeTask,
      SyncEntity.goal => l10n.syncTypeGoal,
      SyncEntity.milestone => l10n.syncTypeMilestone,
      SyncEntity.habit => l10n.syncTypeHabit,
      _ => l10n.syncTypeHabitRecord,
    };
    final explanation = switch ((c.kind, c.reason)) {
      ('conflict', 'deleted') => l10n.syncReasonDeleted,
      ('conflict', 'parent_deleted') => l10n.syncReasonParentDeleted,
      ('conflict', _) => l10n.syncReasonEdited,
      ('rejected', _) => l10n.syncReasonRejected,
      _ => l10n.syncReasonFailed,
    };
    final choice = c.kind == 'conflict' && c.reason != 'parent_deleted';
    return LifeCard(
      key: Key('conflict-${c.operationId}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$type · $name', style: text.titleMedium),
          AppSpacing.gapXs,
          Text(explanation, style: text.bodySmall),
          if (choice && server != null) ...[
            AppSpacing.gapSm,
            Text(
              l10n.syncOtherVersion(
                server['title'] as String? ?? server['status'] as String? ?? '',
              ),
              style: text.bodySmall,
            ),
          ],
          AppSpacing.gapMd,
          if (choice) ...[
            LifePrimaryButton(
              key: Key('keep-${c.operationId}'),
              label: l10n.syncKeepLocal,
              onPressed: onKeepLocal,
            ),
            AppSpacing.gapSm,
            LifeSecondaryButton(
              key: Key('use-server-${c.operationId}'),
              label: c.serverDeleted ? l10n.syncAcceptDeletion : l10n.syncUseServer,
              onPressed: onUseServer,
            ),
          ] else ...[
            if (c.kind == 'failed') ...[
              LifePrimaryButton(
                key: Key('retry-${c.operationId}'),
                label: l10n.accountRetry,
                onPressed: onRetry,
              ),
              AppSpacing.gapSm,
            ],
            LifeSecondaryButton(
              key: Key('use-server-${c.operationId}'),
              label: l10n.syncDiscardLocal,
              onPressed: onUseServer,
            ),
          ],
        ],
      ),
    );
  }
}

/// Syncs when the app returns to the foreground (no background sync in this phase).
class SyncLifecycleListener extends ConsumerStatefulWidget {
  const SyncLifecycleListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SyncLifecycleListener> createState() => _SyncLifecycleListenerState();
}

class _SyncLifecycleListenerState extends ConsumerState<SyncLifecycleListener> {
  late final AppLifecycleListener _listener = AppLifecycleListener(
    onResume: () => ref
        .read(syncControllerProvider.notifier)
        .requestSync(delay: const Duration(milliseconds: 300), userInitiated: true),
  );

  @override
  void initState() {
    super.initState();
    _listener; // created eagerly
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(syncControllerProvider); // keeps sync alive while the app runs
    return widget.child;
  }
}
