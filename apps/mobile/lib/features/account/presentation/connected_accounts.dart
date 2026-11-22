import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import '../domain/account.dart';
import 'account_errors.dart';
import 'account_forms.dart';

/// Ways to sign in to this account: connected, not connected, or not available yet.
/// The last remaining method can never be disconnected (the server enforces it too).
class ConnectedAccountsScreen extends ConsumerStatefulWidget {
  const ConnectedAccountsScreen({super.key});

  @override
  ConsumerState<ConnectedAccountsScreen> createState() => _ConnectedAccountsScreenState();
}

class _ConnectedAccountsScreenState extends ConsumerState<ConnectedAccountsScreen> {
  String? _busy;
  String? _error;

  Future<void> _run(String provider, Future<void> Function() action, String done) async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = provider;
      _error = null;
    });
    try {
      await action();
      if (mounted) LifeSnackbar.show(context, done);
    } on Object catch (e) {
      if (mounted) setState(() => _error = accountErrorMessage(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _connectTelegram(AccountUser user) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<_Confirmation>(
      context: context,
      builder: (_) => _ConfirmDialog(
        title: l10n.accountLinkTelegramTitle,
        body: l10n.accountLinkTelegramBody,
        action: l10n.accountConnect,
        needsPassword: user.hasPassword,
      ),
    );
    if (confirmed == null || !mounted) return;
    await _run(
      'telegram',
      () => ref.read(accountControllerProvider.notifier).linkTelegram(password: confirmed.password),
      l10n.accountTelegramLinked,
    );
  }

  Future<void> _disconnect(AccountUser user, String provider, String name) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<_Confirmation>(
      context: context,
      builder: (_) => _ConfirmDialog(
        title: l10n.accountUnlinkTitle(name),
        body: l10n.accountUnlinkBody(name),
        action: l10n.accountDisconnect,
        needsPassword: user.hasPassword,
        destructive: true,
      ),
    );
    if (confirmed == null || !mounted) return;
    await _run(
      provider,
      () => ref
          .read(accountControllerProvider.notifier)
          .unlinkProvider(provider, password: confirmed.password),
      l10n.accountProviderUnlinked,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final user = ref.watch(accountControllerProvider).user;
    final providers = ref.watch(signInProvidersProvider).value ?? SignInProviders.none;
    if (user == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.accountConnectedTitle)));
    }
    final onlyOne = user.signInMethodCount <= 1;

    Widget providerRow(String provider, String name, Widget leading, {required bool canLink}) {
      final linked = user.isLinked(provider);
      final Widget badge;
      Widget? action;
      if (linked) {
        badge = LifeBadge(label: l10n.accountConnected, tone: LifeTone.success);
        action = TextButton(
          key: Key('connected-$provider-disconnect'),
          onPressed: _busy != null || onlyOne ? null : () => _disconnect(user, provider, name),
          child: Text(l10n.accountDisconnect),
        );
      } else if (canLink) {
        badge = LifeBadge(label: l10n.accountNotConnected);
        action = TextButton(
          key: Key('connected-$provider-connect'),
          onPressed: _busy != null ? null : () => _connectTelegram(user),
          child: Text(l10n.accountConnect),
        );
      } else {
        badge = LifeBadge(label: l10n.accountProviderUnavailable);
      }
      return ListTile(
        key: Key('connected-$provider'),
        leading: leading,
        title: Text(name, style: text.bodyLarge),
        subtitle: Align(alignment: AlignmentDirectional.centerStart, child: badge),
        trailing: _busy == provider
            ? const SizedBox.square(
                dimension: AppSizes.iconMd,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : action,
      );
    }

    final emailConnected = user.email != null && user.hasPassword;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.accountConnectedTitle)),
      body: LifeScrollBody(
        children: [
          Text(l10n.accountConnectedBody, style: text.bodyMedium),
          AppSpacing.gapLg,
          LifeCard(
            child: Column(
              children: [
                ListTile(
                  key: const Key('connected-email'),
                  leading: const Icon(Icons.alternate_email, size: AppSizes.iconLg),
                  title: Text(l10n.accountMethodEmail, style: text.bodyLarge),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (user.email != null)
                        Text(user.email!, maxLines: 1, overflow: TextOverflow.ellipsis),
                      AppSpacing.gapXs,
                      LifeBadge(
                        label: emailConnected ? l10n.accountConnected : l10n.accountNotConnected,
                        tone: emailConnected ? LifeTone.success : LifeTone.neutral,
                      ),
                    ],
                  ),
                  trailing: user.email == null
                      ? TextButton(
                          key: const Key('connected-email-add'),
                          onPressed: () => context.push(AppRoutes.accountAddEmail),
                          child: Text(l10n.accountConnect),
                        )
                      : null,
                ),
                providerRow(
                  'telegram',
                  l10n.accountMethodTelegram,
                  const TelegramMark(),
                  canLink: providers.telegram,
                ),
                // No Google/Apple SDK in the app yet: never offered as working.
                providerRow(
                  'google',
                  l10n.accountMethodGoogle,
                  const Icon(Icons.account_circle_outlined, size: AppSizes.iconLg),
                  canLink: false,
                ),
                providerRow(
                  'apple',
                  l10n.accountMethodApple,
                  const Icon(Icons.account_circle_outlined, size: AppSizes.iconLg),
                  canLink: false,
                ),
              ],
            ),
          ),
          if (onlyOne) ...[
            AppSpacing.gapMd,
            Text(
              l10n.accountErrorLastMethod,
              key: const Key('connected-last-method'),
              style: text.bodySmall,
            ),
          ],
          if (_error != null) ...[
            AppSpacing.gapMd,
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                key: const Key('connected-error'),
                style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Confirmation {
  const _Confirmation(this.password);

  final String? password;
}

/// Explicit confirmation; asks for the password when the account has one.
class _ConfirmDialog extends StatefulWidget {
  const _ConfirmDialog({
    required this.title,
    required this.body,
    required this.action,
    required this.needsPassword,
    this.destructive = false,
  });

  final String title;
  final String body;
  final String action;
  final bool needsPassword;
  final bool destructive;

  @override
  State<_ConfirmDialog> createState() => _ConfirmDialogState();
}

class _ConfirmDialogState extends State<_ConfirmDialog> {
  final _password = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _confirm() {
    if (!(_formKey.currentState?.validate() ?? true)) return;
    Navigator.of(context).pop(_Confirmation(widget.needsPassword ? _password.text : null));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.body),
              if (widget.needsPassword) ...[
                AppSpacing.gapLg,
                PasswordField(
                  key: const Key('connected-password'),
                  controller: _password,
                  label: l10n.accountPassword,
                  validator: (v) => (v ?? '').isEmpty ? l10n.accountPasswordRequired : null,
                  onSubmitted: (_) => _confirm(),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        TextButton(
          key: const Key('connected-confirm'),
          onPressed: _confirm,
          child: Text(
            widget.action,
            style: widget.destructive ? TextStyle(color: scheme.error) : null,
          ),
        ),
      ],
    );
  }
}
