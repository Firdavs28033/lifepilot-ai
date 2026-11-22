import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/formatters.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import '../../sync/sync.dart';
import '../domain/account.dart';
import 'account_errors.dart';
import 'account_forms.dart';

/// Profile card: guest invitation, or the signed-in account with its actions.
class AccountSection extends ConsumerWidget {
  const AccountSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(accountControllerProvider);
    final user = state.user;
    final text = Theme.of(context).textTheme;

    if (user == null) {
      return LifeCard(
        key: const Key('account-guest-card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.accountGuestTitle, style: text.titleMedium),
            AppSpacing.gapXs,
            Text(l10n.accountGuestBody, style: text.bodySmall),
            AppSpacing.gapLg,
            LifePrimaryButton(
              key: const Key('account-open'),
              label: l10n.accountSignInOrCreate,
              icon: Icons.login,
              onPressed: () => context.push(AppRoutes.account),
            ),
          ],
        ),
      );
    }

    final controller = ref.read(accountControllerProvider.notifier);
    return LifeSettingsGroup(
      title: l10n.accountTitle,
      children: [
        ListTile(
          key: const Key('account-identity'),
          leading: const Icon(Icons.account_circle_outlined, size: AppSizes.iconLg),
          title: Text(
            user.email ??
                (user.isLinked('telegram')
                    ? (user.displayName ?? l10n.accountSignedInWithTelegram)
                    : l10n.accountNoEmail),
            style: text.bodyLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              if (user.email != null)
                LifeBadge(
                  label: user.emailVerified ? l10n.accountVerifiedBadge : l10n.accountUnverified,
                  tone: user.emailVerified ? LifeTone.success : LifeTone.warning,
                )
              else if (user.isLinked('telegram'))
                LifeBadge(label: l10n.accountSignedInWithTelegram),
              if (state.offline)
                LifeBadge(key: const Key('account-offline'), label: l10n.accountOffline),
            ],
          ),
        ),
        if (state.offline)
          LifeSettingsTile(
            key: const Key('account-retry'),
            icon: Icons.cloud_off_outlined,
            title: l10n.accountOfflineBody,
            subtitle: l10n.accountRetry,
            onTap: controller.resume,
          ),
        if (user.email == null)
          LifeSettingsTile(
            key: const Key('account-add-email'),
            icon: Icons.alternate_email,
            title: l10n.accountAddEmailTitle,
            onTap: () => context.push(AppRoutes.accountAddEmail),
          )
        else if (!user.emailVerified)
          LifeSettingsTile(
            key: const Key('account-verify'),
            icon: Icons.mark_email_unread_outlined,
            title: l10n.accountVerifyTitle,
            onTap: () => context.push(AppRoutes.accountVerifyEmail),
          ),
        LifeSettingsTile(
          key: const Key('account-connected'),
          icon: Icons.link,
          title: l10n.accountConnectedTitle,
          onTap: () => context.push(AppRoutes.accountConnected),
        ),
        LifeSettingsTile(
          key: const Key('account-sessions'),
          icon: Icons.devices_outlined,
          title: l10n.accountSessions,
          onTap: () => context.push(AppRoutes.accountSessions),
        ),
        if (user.hasPassword)
          LifeSettingsTile(
            key: const Key('account-change-password'),
            icon: Icons.password_outlined,
            title: l10n.accountChangePassword,
            onTap: () => context.push(AppRoutes.accountChangePassword),
          ),
        LifeSettingsTile(
          key: const Key('account-data'),
          icon: Icons.folder_shared_outlined,
          title: l10n.accountYourData,
          onTap: () => context.push(AppRoutes.accountData),
        ),
        LifeSettingsTile(
          key: const Key('account-sign-out'),
          icon: Icons.logout,
          title: l10n.accountSignOut,
          subtitle: l10n.accountSignOutBody,
          onTap: () async {
            await controller.signOut();
            if (context.mounted) LifeSnackbar.show(context, l10n.accountSignedOut);
          },
        ),
      ],
    );
  }
}

/// Asked once, on the first sign-in on a device that holds guest data.
Future<void> showWorkspaceChoice(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final useGuest = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      final text = Theme.of(context).textTheme;
      Widget option(Key key, String title, String body, bool value, {bool primary = false}) =>
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                primary
                    ? LifePrimaryButton(
                        key: key,
                        label: title,
                        onPressed: () => Navigator.of(context).pop(value),
                      )
                    : LifeSecondaryButton(
                        key: key,
                        label: title,
                        onPressed: () => Navigator.of(context).pop(value),
                      ),
                AppSpacing.gapXs,
                Text(body, style: text.bodySmall),
              ],
            ),
          );
      return AlertDialog(
        title: Text(l10n.accountWorkspaceTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.accountWorkspaceBody, style: text.bodyMedium),
              option(
                const Key('workspace-separate'),
                l10n.accountWorkspaceSeparate,
                l10n.accountWorkspaceSeparateBody,
                false,
                primary: true,
              ),
              option(
                const Key('workspace-import'),
                l10n.accountWorkspaceImport,
                l10n.accountWorkspaceImportBody,
                true,
              ),
            ],
          ),
        ),
      );
    },
  );
  if (useGuest == null) return;
  await ref.read(accountControllerProvider.notifier).chooseWorkspace();
  // Importing asks for its own consent (what is uploaded, to where) before anything moves.
  if (useGuest && context.mounted) await context.push(AppRoutes.syncImportGuest);
}

/// Signed-in devices; the user can end any of their own sessions.
class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({super.key});

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  late Future<List<AccountSession>> _sessions = _load();

  Future<List<AccountSession>> _load() => ref.read(accountApiProvider).sessions();

  Future<void> _revoke(AccountSession session) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(accountApiProvider).revokeSession(session.id);
      setState(() => _sessions = _load());
    } on Object catch (e) {
      if (mounted) LifeSnackbar.show(context, accountErrorMessage(l10n, e));
    }
  }

  Future<void> _everywhere() async {
    final l10n = AppLocalizations.of(context);
    final ok = await LifeConfirmationDialog.show(
      context,
      title: l10n.accountSignOutEverywhere,
      message: l10n.accountSignOutEverywhereConfirm,
      confirmLabel: l10n.accountSignOut,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(accountControllerProvider.notifier).signOutEverywhere();
      if (mounted) context.go(AppRoutes.profile);
    } on Object catch (e) {
      if (mounted) LifeSnackbar.show(context, accountErrorMessage(l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.accountSessions)),
      body: FutureBuilder<List<AccountSession>>(
        future: _sessions,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return LifeScrollBody(
              children: [
                Text(accountErrorMessage(l10n, snapshot.error!), style: text.bodyMedium),
                AppSpacing.gapLg,
                LifeSecondaryButton(
                  label: l10n.accountRetry,
                  onPressed: () => setState(() => _sessions = _load()),
                ),
              ],
            );
          }
          final sessions = snapshot.data;
          if (sessions == null) return const Center(child: CircularProgressIndicator());
          return LifeScrollBody(
            children: [
              for (final s in sessions)
                ListTile(
                  key: Key('session-${s.id}'),
                  leading: const Icon(Icons.smartphone_outlined, size: AppSizes.iconLg),
                  title: Text(
                    s.current ? l10n.accountThisDevice : (s.deviceLabel ?? l10n.accountTitle),
                    style: text.bodyLarge,
                  ),
                  subtitle: Text(
                    l10n.accountLastActive(LifeFormat.shortDate(context, s.lastUsedAt)),
                    style: text.bodySmall,
                  ),
                  trailing: s.current
                      ? null
                      : IconButton(
                          key: Key('session-revoke-${s.id}'),
                          tooltip: l10n.accountSignOut,
                          icon: const Icon(Icons.logout),
                          onPressed: () => _revoke(s),
                        ),
                ),
              AppSpacing.gapXl,
              LifeSecondaryButton(
                key: const Key('sessions-sign-out-all'),
                label: l10n.accountSignOutEverywhere,
                icon: Icons.logout,
                onPressed: _everywhere,
              ),
            ],
          );
        },
      ),
    );
  }
}

class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _next = TextEditingController();
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(accountControllerProvider.notifier).changePassword(_current.text, _next.text);
      if (!mounted) return;
      LifeSnackbar.show(context, l10n.accountChangePasswordDone);
      context.pop();
    } on Object catch (e) {
      if (mounted) setState(() => _error = accountErrorMessage(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.accountChangePassword)),
      body: Form(
        key: _form,
        child: LifeScrollBody(
          children: [
            PasswordField(
              key: const Key('password-current'),
              controller: _current,
              label: l10n.accountCurrentPassword,
              validator: (v) => (v ?? '').isEmpty ? l10n.accountPasswordRequired : null,
            ),
            AppSpacing.gapLg,
            PasswordField(
              key: const Key('password-new'),
              controller: _next,
              label: l10n.accountNewPassword,
              hint: l10n.accountPasswordRule,
              newPassword: true,
              validator: (v) => passwordProblem(l10n, v ?? ''),
            ),
            AppSpacing.gapLg,
            if (_error != null) ...[
              Text(
                _error!,
                key: const Key('account-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              AppSpacing.gapLg,
            ],
            LifePrimaryButton(
              key: const Key('password-submit'),
              label: l10n.accountChangePassword,
              loading: _busy,
              onPressed: _busy ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}

/// Export (view and copy) and account deletion.
class AccountDataScreen extends ConsumerStatefulWidget {
  const AccountDataScreen({super.key});

  @override
  ConsumerState<AccountDataScreen> createState() => _AccountDataScreenState();
}

class _AccountDataScreenState extends ConsumerState<AccountDataScreen> {
  String? _export;
  var _busy = false;

  Future<void> _loadExport() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final data = await ref.read(accountApiProvider).export();
      if (mounted) setState(() => _export = const JsonEncoder.withIndent('  ').convert(data));
    } on Object catch (e) {
      if (mounted) LifeSnackbar.show(context, accountErrorMessage(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeLocal() async {
    final l10n = AppLocalizations.of(context);
    final counts = ref.read(syncControllerProvider).counts;
    final waiting = counts.pending + counts.conflicts + counts.failed;
    final ok = await LifeConfirmationDialog.show(
      context,
      title: l10n.syncRemoveLocalTitle,
      message: waiting > 0
          ? '${l10n.syncRemoveLocalConfirm}\n\n${l10n.syncRemoveLocalUnsynced(waiting)}'
          : l10n.syncRemoveLocalConfirm,
      confirmLabel: l10n.syncRemoveLocalAction,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(accountControllerProvider.notifier).removeLocalData();
    if (!mounted) return;
    LifeSnackbar.show(context, l10n.syncRemoveLocalDone);
    context.go(AppRoutes.profile);
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final user = ref.read(accountControllerProvider).user;
    if (user == null) return;
    final confirmed = await showDialog<_DeleteConfirmation>(
      context: context,
      builder: (_) => _DeleteDialog(needsPassword: user.hasPassword),
    );
    if (confirmed == null || !mounted) return;
    try {
      await ref
          .read(accountControllerProvider.notifier)
          .deleteAccount(confirmed.password, removeLocalData: confirmed.removeLocal);
      if (!mounted) return;
      LifeSnackbar.show(context, l10n.accountDeleted);
      context.go(AppRoutes.profile);
    } on Object catch (e) {
      if (mounted) LifeSnackbar.show(context, accountErrorMessage(l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final export = _export;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.accountYourData)),
      body: LifeScrollBody(
        children: [
          Text(l10n.accountExport, style: text.titleMedium),
          AppSpacing.gapXs,
          Text(l10n.accountExportBody, style: text.bodySmall),
          AppSpacing.gapMd,
          if (export == null)
            LifeSecondaryButton(
              key: const Key('account-export'),
              label: l10n.accountExport,
              icon: Icons.download_outlined,
              onPressed: _busy ? null : _loadExport,
            )
          else ...[
            LifeCard(
              child: SelectableText(
                export,
                key: const Key('account-export-json'),
                style: text.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
            AppSpacing.gapMd,
            LifeSecondaryButton(
              label: l10n.accountExportCopy,
              icon: Icons.copy,
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: export));
                if (context.mounted) LifeSnackbar.show(context, l10n.accountExportCopied);
              },
            ),
          ],
          AppSpacing.gapXxl,
          Text(l10n.syncRemoveLocalTitle, style: text.titleMedium),
          AppSpacing.gapXs,
          Text(l10n.syncRemoveLocalBody, style: text.bodySmall),
          AppSpacing.gapMd,
          LifeSecondaryButton(
            key: const Key('account-remove-local'),
            label: l10n.syncRemoveLocalTitle,
            icon: Icons.phonelink_erase_outlined,
            onPressed: _removeLocal,
          ),
          AppSpacing.gapXxl,
          Text(
            l10n.accountDelete,
            style: text.titleMedium?.copyWith(color: StatusColors.of(context).dangerText),
          ),
          AppSpacing.gapXs,
          Text(l10n.accountDeleteBody, style: text.bodySmall),
          AppSpacing.gapMd,
          LifeSecondaryButton(
            key: const Key('account-delete'),
            label: l10n.accountDelete,
            icon: Icons.delete_forever_outlined,
            onPressed: _delete,
          ),
        ],
      ),
    );
  }
}

class _DeleteConfirmation {
  const _DeleteConfirmation(this.password, {required this.removeLocal});

  final String? password;
  final bool removeLocal;
}

class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({required this.needsPassword});

  final bool needsPassword;

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  final _password = TextEditingController();
  var _removeLocal = true;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.accountDeleteConfirmTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.accountDeleteBody),
          if (widget.needsPassword) ...[
            AppSpacing.gapLg,
            LifeTextField(
              key: const Key('delete-password'),
              controller: _password,
              label: l10n.accountPassword,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
            ),
          ],
          AppSpacing.gapMd,
          CheckboxListTile(
            key: const Key('delete-remove-local'),
            contentPadding: EdgeInsets.zero,
            value: _removeLocal,
            onChanged: (v) => setState(() => _removeLocal = v ?? true),
            title: Text(l10n.syncDeleteAlsoLocal),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        FilledButton(
          key: const Key('delete-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(
            _DeleteConfirmation(
              widget.needsPassword ? _password.text : null,
              removeLocal: _removeLocal,
            ),
          ),
          child: Text(l10n.accountDelete),
        ),
      ],
    );
  }
}
