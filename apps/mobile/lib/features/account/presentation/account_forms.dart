import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/locale_controller.dart';
import '../../../core/network/api_client.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/account_controller.dart';
import 'account_errors.dart';

/// Entry point from Profile: sign in, create an account, or stay a guest.
class AccountWelcomeScreen extends StatelessWidget {
  const AccountWelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);

    void unavailable(String title) => showLifeNotAvailableSheet(
      context,
      icon: Icons.key_outlined,
      title: title,
      message: l10n.accountProviderUnavailableBody,
      closeLabel: l10n.close,
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.accountTitle)),
      body: LifeScrollBody(
        children: [
          Icon(Icons.shield_outlined, size: 48, color: colors.accent),
          AppSpacing.gapLg,
          Text(l10n.accountWelcomeTitle, style: text.headlineSmall),
          AppSpacing.gapSm,
          Text(l10n.accountWelcomeBody, style: text.bodyMedium),
          AppSpacing.gapXl,
          LifePrimaryButton(
            key: const Key('account-create'),
            label: l10n.accountCreate,
            onPressed: () => context.push(AppRoutes.accountRegister),
          ),
          AppSpacing.gapMd,
          LifeSecondaryButton(
            key: const Key('account-sign-in'),
            label: l10n.accountSignIn,
            onPressed: () => context.push(AppRoutes.accountSignIn),
          ),
          AppSpacing.gapXl,
          const TelegramSignIn(),
          AppSpacing.gapLg,
          // Configuration-blocked: shown honestly as unavailable, never simulated.
          for (final (key, label) in [
            ('account-google', l10n.accountGoogle),
            ('account-apple', l10n.accountApple),
          ]) ...[
            ListTile(
              key: Key(key),
              leading: const Icon(Icons.account_circle_outlined, size: AppSizes.iconLg),
              title: Text(label, style: text.bodyLarge),
              // Badge below the title, not trailing: long labels at large text sizes fit.
              subtitle: Align(
                alignment: AlignmentDirectional.centerStart,
                child: LifeBadge(label: l10n.accountProviderUnavailable),
              ),
              onTap: () => unavailable(label),
            ),
          ],
          AppSpacing.gapLg,
          TextButton(
            key: const Key('account-continue-guest'),
            onPressed: () => context.pop(),
            child: Text(l10n.accountContinueGuest),
          ),
        ],
      ),
    );
  }
}

/// "Continue with Telegram" when the backend has Telegram configured; otherwise an honest
/// "Not available yet" row (never a button that cannot work).
class TelegramSignIn extends ConsumerStatefulWidget {
  const TelegramSignIn({super.key});

  @override
  ConsumerState<TelegramSignIn> createState() => _TelegramSignInState();
}

class _TelegramSignInState extends ConsumerState<TelegramSignIn> {
  var _busy = false;
  String? _message;

  Future<void> _signIn() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(accountControllerProvider.notifier).signInWithTelegram();
      if (mounted) context.go(AppRoutes.profile);
    } on Object catch (e) {
      if (mounted) setState(() => _message = accountErrorMessage(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final providers = ref.watch(signInProvidersProvider);
    final available = providers.value?.telegram ?? false;
    if (!available && !providers.isLoading) {
      return ListTile(
        key: const Key('account-telegram-unavailable'),
        leading: const TelegramMark(),
        title: Text(l10n.accountTelegram, style: text.bodyLarge),
        subtitle: Align(
          alignment: AlignmentDirectional.centerStart,
          child: LifeBadge(label: l10n.accountProviderUnavailable),
        ),
        onTap: () => showLifeNotAvailableSheet(
          context,
          icon: Icons.key_outlined,
          title: l10n.accountTelegram,
          message: l10n.accountTelegramUnavailableBody,
          closeLabel: l10n.close,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LifeTelegramButton(
          key: const Key('account-telegram'),
          label: l10n.accountTelegram,
          loading: _busy || providers.isLoading,
          onPressed: _signIn,
        ),
        AppSpacing.gapXs,
        Text(l10n.accountTelegramPrivacy, style: text.bodySmall),
        if (_message != null) ...[
          AppSpacing.gapSm,
          Semantics(
            liveRegion: true,
            child: Text(
              _message!,
              key: const Key('account-telegram-error'),
              style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ],
    );
  }
}

/// Shared form scaffold: title, intro text, fields, one primary action, error line.
class _AccountForm extends StatelessWidget {
  const _AccountForm({
    required this.formKey,
    required this.title,
    required this.intro,
    required this.fields,
    required this.actionLabel,
    required this.onSubmit,
    required this.busy,
    this.error,
    this.footer = const [],
    this.actionKey,
  });

  final GlobalKey<FormState> formKey;
  final String title;
  final String intro;
  final List<Widget> fields;
  final String actionLabel;
  final VoidCallback onSubmit;
  final bool busy;
  final String? error;
  final List<Widget> footer;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Form(
        key: formKey,
        child: AutofillGroup(
          child: LifeScrollBody(
            children: [
              Text(intro, style: text.bodyMedium),
              AppSpacing.gapXl,
              for (final field in fields) ...[field, AppSpacing.gapLg],
              if (error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    key: const Key('account-error'),
                    style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
                AppSpacing.gapLg,
              ],
              LifePrimaryButton(
                key: actionKey,
                label: actionLabel,
                loading: busy,
                onPressed: busy ? null : onSubmit,
              ),
              ...footer,
            ],
          ),
        ),
      ),
    );
  }
}

/// Password input with a show/hide toggle (no "confirm password" field: the toggle
/// prevents typos without doubling the work).
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    required this.validator,
    this.newPassword = false,
    this.hint,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String> validator;
  final bool newPassword;
  final String? hint;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  var _visible = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return LifeTextField(
      controller: widget.controller,
      label: widget.label,
      hint: widget.hint,
      validator: widget.validator,
      obscureText: !_visible,
      keyboardType: TextInputType.visiblePassword,
      autofillHints: [widget.newPassword ? AutofillHints.newPassword : AutofillHints.password],
      textInputAction: TextInputAction.done,
      onSubmitted: widget.onSubmitted,
      suffix: IconButton(
        tooltip: _visible ? l10n.accountHidePassword : l10n.accountShowPassword,
        icon: Icon(_visible ? Icons.visibility_off_outlined : Icons.visibility_outlined),
        onPressed: () => setState(() => _visible = !_visible),
      ),
    );
  }
}

LifeTextField _emailField(AppLocalizations l10n, TextEditingController c, {Key? key}) =>
    LifeTextField(
      key: key,
      controller: c,
      label: l10n.accountEmail,
      keyboardType: TextInputType.emailAddress,
      autofillHints: const [AutofillHints.email],
      autocorrect: false,
      textCapitalization: TextCapitalization.none,
      validator: (v) => emailProblem(l10n, v ?? ''),
    );

/// Base state for the forms: busy flag, error text, controller disposal.
abstract class _FormState<T extends ConsumerStatefulWidget> extends ConsumerState<T> {
  final formKey = GlobalKey<FormState>();
  final email = TextEditingController();
  final password = TextEditingController();
  var busy = false;
  String? error;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy || !(formKey.currentState?.validate() ?? false)) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => error = accountErrorMessage(AppLocalizations.of(context), e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends _FormState<SignInScreen> {
  Future<void> _submit() => run(() async {
    await ref.read(accountControllerProvider.notifier).signIn(email.text, password.text);
    TextInput.finishAutofillContext();
    if (mounted) context.go(AppRoutes.profile);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _AccountForm(
      formKey: formKey,
      title: l10n.accountSignIn,
      intro: l10n.accountSignInIntro,
      busy: busy,
      error: error,
      actionKey: const Key('sign-in-submit'),
      actionLabel: l10n.accountSignIn,
      onSubmit: _submit,
      fields: [
        _emailField(l10n, email, key: const Key('sign-in-email')),
        PasswordField(
          key: const Key('sign-in-password'),
          controller: password,
          label: l10n.accountPassword,
          validator: (v) => (v ?? '').isEmpty ? l10n.accountPasswordRequired : null,
          onSubmitted: (_) => _submit(),
        ),
      ],
      footer: [
        AppSpacing.gapMd,
        TextButton(
          key: const Key('sign-in-forgot'),
          onPressed: () => context.push(AppRoutes.accountForgotPassword),
          child: Text(l10n.accountForgotPassword),
        ),
        TextButton(
          onPressed: () => context.pushReplacement(AppRoutes.accountRegister),
          child: Text(l10n.accountNoAccount),
        ),
      ],
    );
  }
}

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends _FormState<RegisterScreen> {
  final name = TextEditingController();

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _submit() {
    final l10n = AppLocalizations.of(context);
    final language = ref.read(localeControllerProvider)?.languageCode;
    return run(() async {
      try {
        await ref
            .read(accountControllerProvider.notifier)
            .register(
              email: email.text,
              password: password.text,
              displayName: name.text.trim().isEmpty ? null : name.text.trim(),
              preferredLanguage: language,
            );
      } on ApiException catch (e) {
        // Registration is answered generically; a failed sign-in right after it means
        // the address already had an account. Say so without confirming it.
        if (e.code != 'invalid_credentials') rethrow;
        if (mounted) setState(() => error = l10n.accountRegisterExisting);
        return;
      }
      TextInput.finishAutofillContext();
      if (!mounted) return;
      context.go(AppRoutes.profile);
      await context.push(AppRoutes.accountVerifyEmail);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _AccountForm(
      formKey: formKey,
      title: l10n.accountCreate,
      intro: l10n.accountRegisterIntro,
      busy: busy,
      error: error,
      actionKey: const Key('register-submit'),
      actionLabel: l10n.accountCreate,
      onSubmit: _submit,
      fields: [
        LifeTextField(
          key: const Key('register-name'),
          controller: name,
          label: l10n.accountDisplayNameOptional,
          maxLength: 80,
          autofillHints: const [AutofillHints.name],
          textCapitalization: TextCapitalization.words,
        ),
        _emailField(l10n, email, key: const Key('register-email')),
        PasswordField(
          key: const Key('register-password'),
          controller: password,
          label: l10n.accountPassword,
          hint: l10n.accountPasswordRule,
          newPassword: true,
          validator: (v) => passwordProblem(l10n, v ?? ''),
          onSubmitted: (_) => _submit(),
        ),
      ],
    );
  }
}

class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key});

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends _FormState<VerifyEmailScreen> {
  final code = TextEditingController();

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _submit() => run(() async {
    await ref.read(accountControllerProvider.notifier).verifyEmail(code.text);
    if (!mounted) return;
    LifeSnackbar.show(context, AppLocalizations.of(context).accountVerified);
    context.pop();
  });

  Future<void> _resend() async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(accountControllerProvider.notifier).resendVerification();
      if (mounted) LifeSnackbar.show(context, l10n.accountCodeSent);
    } on Object catch (e) {
      if (mounted) setState(() => error = accountErrorMessage(l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final user = ref.watch(accountControllerProvider).user;
    return _AccountForm(
      formKey: formKey,
      title: l10n.accountVerifyTitle,
      intro: l10n.accountVerifyBody(user?.email ?? ''),
      busy: busy,
      error: error,
      actionKey: const Key('verify-submit'),
      actionLabel: l10n.accountVerify,
      onSubmit: _submit,
      fields: [_codeField(l10n, code, const Key('verify-code'))],
      footer: [
        AppSpacing.gapMd,
        TextButton(
          key: const Key('verify-resend'),
          onPressed: busy ? null : _resend,
          child: Text(l10n.accountResend),
        ),
        TextButton(onPressed: () => context.pop(), child: Text(l10n.accountVerifyLater)),
      ],
    );
  }
}

LifeTextField _codeField(AppLocalizations l10n, TextEditingController c, Key key) => LifeTextField(
  key: key,
  controller: c,
  label: l10n.accountCode,
  maxLength: 12,
  autocorrect: false,
  autofillHints: const [AutofillHints.oneTimeCode],
  textCapitalization: TextCapitalization.characters,
  keyboardType: TextInputType.visiblePassword,
  validator: (v) =>
      (v ?? '').replaceAll(RegExp('[^A-Za-z0-9]'), '').length == 8 ? null : l10n.accountErrorCode,
);

/// For accounts without an email (Telegram): add one, then confirm it with the code. The
/// address becomes the account email only after the code is verified.
class AddEmailScreen extends ConsumerStatefulWidget {
  const AddEmailScreen({super.key});

  @override
  ConsumerState<AddEmailScreen> createState() => _AddEmailScreenState();
}

class _AddEmailScreenState extends _FormState<AddEmailScreen> {
  final code = TextEditingController();
  var _changing = false;

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _send() => run(() async {
    await ref.read(accountControllerProvider.notifier).addEmail(email.text);
    if (mounted) setState(() => _changing = false);
  });

  Future<void> _confirm() {
    final l10n = AppLocalizations.of(context);
    return run(() async {
      await ref.read(accountControllerProvider.notifier).confirmEmail(code.text);
      if (!mounted) return;
      LifeSnackbar.show(context, l10n.accountEmailAdded);
      context.pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pending = ref.watch(accountControllerProvider).user?.pendingEmail;
    if (pending == null || _changing) {
      return _AccountForm(
        formKey: formKey,
        title: l10n.accountAddEmailTitle,
        intro: l10n.accountAddEmailBody,
        busy: busy,
        error: error,
        actionKey: const Key('add-email-send'),
        actionLabel: l10n.accountAddEmailSend,
        onSubmit: _send,
        fields: [_emailField(l10n, email, key: const Key('add-email-address'))],
      );
    }
    return _AccountForm(
      formKey: formKey,
      title: l10n.accountAddEmailTitle,
      intro: l10n.accountAddEmailCodeBody(pending),
      busy: busy,
      error: error,
      actionKey: const Key('add-email-confirm'),
      actionLabel: l10n.accountAddEmailConfirm,
      onSubmit: _confirm,
      fields: [_codeField(l10n, code, const Key('add-email-code'))],
      footer: [
        AppSpacing.gapMd,
        TextButton(
          key: const Key('add-email-change'),
          onPressed: busy ? null : () => setState(() => _changing = true),
          child: Text(l10n.accountAddEmailSend),
        ),
      ],
    );
  }
}

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends _FormState<ForgotPasswordScreen> {
  Future<void> _submit() => run(() async {
    final address = email.text.trim();
    await ref.read(accountApiProvider).forgotPassword(address);
    // The email travels as navigation state, never in the URL.
    if (mounted) await context.push(AppRoutes.accountResetPassword, extra: address);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _AccountForm(
      formKey: formKey,
      title: l10n.accountForgotTitle,
      intro: l10n.accountForgotBody,
      busy: busy,
      error: error,
      actionKey: const Key('forgot-submit'),
      actionLabel: l10n.accountSendCode,
      onSubmit: _submit,
      fields: [_emailField(l10n, email, key: const Key('forgot-email'))],
    );
  }
}

class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key, required this.email});

  final String email;

  @override
  ConsumerState<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends _FormState<ResetPasswordScreen> {
  final code = TextEditingController();

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _submit() => run(() async {
    await ref.read(accountApiProvider).resetPassword(widget.email, code.text, password.text);
    if (!mounted) return;
    LifeSnackbar.show(context, AppLocalizations.of(context).accountResetDone);
    context.go(AppRoutes.profile);
    await context.push(AppRoutes.accountSignIn);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _AccountForm(
      formKey: formKey,
      title: l10n.accountResetTitle,
      intro: l10n.accountResetBody(widget.email),
      busy: busy,
      error: error,
      actionKey: const Key('reset-submit'),
      actionLabel: l10n.accountResetSubmit,
      onSubmit: _submit,
      fields: [
        _codeField(l10n, code, const Key('reset-code')),
        PasswordField(
          key: const Key('reset-password'),
          controller: password,
          label: l10n.accountNewPassword,
          hint: l10n.accountPasswordRule,
          newPassword: true,
          validator: (v) => passwordProblem(l10n, v ?? ''),
        ),
      ],
    );
  }
}
