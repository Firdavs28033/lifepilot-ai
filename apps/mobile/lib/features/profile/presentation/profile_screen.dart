import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/app_info/app_version_provider.dart';
import '../../../core/l10n/formatters.dart';
import '../../../core/l10n/locale_controller.dart';
import '../../../core/preferences/app_preferences.dart';
import '../../../core/preferences/preference_controls.dart';
import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../account/account.dart';
import '../../ai/ai.dart';
import '../../sync/sync.dart';

String weekStartLabel(AppLocalizations l10n, WeekStartPreference p) => switch (p) {
  WeekStartPreference.locale => l10n.weekStartLocale,
  WeekStartPreference.monday => l10n.weekStartMonday,
  WeekStartPreference.sunday => l10n.weekStartSunday,
  WeekStartPreference.saturday => l10n.weekStartSaturday,
};

/// Profile & settings, grouped into Appearance, Preferences, Privacy and About.
/// Every control persists locally; unavailable features are marked compactly.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _editName(BuildContext context, WidgetRef ref, String? current) async {
    final l10n = AppLocalizations.of(context);
    final result = await showLifeTextPrompt(
      context,
      title: l10n.profileNameLabel,
      initial: current ?? '',
      hint: l10n.profileNameHint,
      note: l10n.profileNameNote,
      saveLabel: l10n.save,
      cancelLabel: l10n.cancel,
      maxLength: AppPreferencesController.maxDisplayNameLength,
      capitalization: TextCapitalization.words,
      inputKey: const Key('profile-name-input'),
      saveKey: const Key('profile-name-save'),
    );
    if (result == null) return;
    if (!ref.read(accountControllerProvider).isSignedIn) {
      ref.read(appPreferencesProvider.notifier).setDisplayName(result);
      return;
    }
    // Signed in: the name belongs to the account profile on the server.
    try {
      final name = result.trim();
      await ref
          .read(accountControllerProvider.notifier)
          .updateDisplayName(name.isEmpty ? null : name);
    } on Object {
      if (context.mounted) LifeSnackbar.show(context, l10n.accountErrorGeneric);
    }
  }

  Future<void> _chooseLanguage(BuildContext context, WidgetRef ref, Locale? current) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showLifeOptionSheet<Locale?>(
      context,
      title: l10n.languageSheetTitle,
      selected: current,
      selectedLabel: l10n.selectedLabel,
      options: [
        LifeOption(value: null, label: l10n.languageSystem, key: const Key('locale-system')),
        for (final locale in AppLocales.supported)
          LifeOption(
            value: locale,
            label: AppLocales.endonyms[locale.languageCode]!,
            key: Key('locale-${locale.languageCode}'),
          ),
      ],
    );
    if (picked != null) ref.read(localeControllerProvider.notifier).setLocale(picked.value);
  }

  Future<void> _chooseWeekStart(
    BuildContext context,
    WidgetRef ref,
    WeekStartPreference current,
  ) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showLifeOptionSheet<WeekStartPreference>(
      context,
      title: l10n.weekStartSheetTitle,
      selected: current,
      selectedLabel: l10n.selectedLabel,
      options: [
        for (final p in WeekStartPreference.values)
          LifeOption(value: p, label: weekStartLabel(l10n, p), key: Key('week-start-${p.name}')),
      ],
    );
    if (picked != null) ref.read(appPreferencesProvider.notifier).setWeekStart(picked.value);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final prefs = ref.watch(appPreferencesProvider);
    final locale = ref.watch(localeControllerProvider);
    final controller = ref.read(appPreferencesProvider.notifier);
    final version = ref.watch(appVersionProvider).valueOrNull ?? '—';
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    final account = ref.watch(accountControllerProvider).user;
    final name = account != null ? account.displayName : prefs.displayName;

    void legal(String title) => showLifeNotAvailableSheet(
      context,
      icon: Icons.description_outlined,
      title: title,
      message: l10n.aboutLegalUnavailable,
      closeLabel: l10n.close,
    );

    Widget later(IconData icon, String title, String body) => ListTile(
      leading: Icon(icon, size: AppSizes.iconLg),
      title: Text(title, style: text.bodyLarge),
      subtitle: Text(body, style: text.bodySmall),
      trailing: LifeBadge(label: l10n.comingLater),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.profileTitle)),
      body: LifeScrollBody(
        children: [
          // ---- Identity ----
          LifeCard(
            onTap: () => _editName(context, ref, name),
            child: Row(
              children: [
                Semantics(
                  label: l10n.profileAvatarLabel,
                  child: CircleAvatar(
                    radius: AppSizes.avatarLg / 2,
                    backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                    child: name == null
                        ? Icon(Icons.person_outline, size: 32, color: colors.accent)
                        : Text(
                            name.characters.first.toUpperCase(),
                            style: text.headlineMedium?.copyWith(color: colors.accent),
                          ),
                  ),
                ),
                AppSpacing.gapLg,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name ?? l10n.profileNameNotSet,
                        key: const Key('profile-name'),
                        style: text.headlineSmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      AppSpacing.gapXs,
                      Text(l10n.profileNameLabel, style: text.bodySmall),
                    ],
                  ),
                ),
                Icon(Icons.edit_outlined, color: colors.textSecondary, semanticLabel: l10n.edit),
              ],
            ),
          ),
          AppSpacing.gapXl,
          // ---- Account ----
          const AccountSection(),
          AppSpacing.gapXl,
          // ---- Sync ----
          const SyncSection(),
          AppSpacing.gapXl,
          // ---- Appearance ----
          LifeSettingsGroup(
            title: l10n.settingsAppearance,
            children: [
              LifeSettingsTile(
                key: const Key('profile-language'),
                icon: Icons.translate,
                title: l10n.languageTitle,
                value: locale == null
                    ? l10n.languageSystem
                    : AppLocales.endonyms[locale.languageCode]!,
                onTap: () => _chooseLanguage(context, ref, locale),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.contrast,
                          size: AppSizes.iconLg,
                          color: Theme.of(context).listTileTheme.iconColor,
                        ),
                        AppSpacing.gapLg,
                        Expanded(child: Text(l10n.themeTitle, style: text.bodyLarge)),
                      ],
                    ),
                    AppSpacing.gapMd,
                    const ThemeSelector(),
                  ],
                ),
              ),
            ],
          ),
          AppSpacing.gapXl,
          // ---- Preferences ----
          LifeSettingsGroup(
            title: l10n.sectionPreferences,
            children: [
              LifeSettingsTile(
                key: const Key('profile-week-start'),
                icon: Icons.calendar_view_week_outlined,
                title: l10n.weekStartTitle,
                value: weekStartLabel(l10n, prefs.weekStart),
                onTap: () => _chooseWeekStart(context, ref, prefs.weekStart),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.schedule,
                          size: AppSizes.iconLg,
                          color: Theme.of(context).listTileTheme.iconColor,
                        ),
                        AppSpacing.gapLg,
                        Expanded(child: Text(l10n.timeFormatTitle, style: text.bodyLarge)),
                      ],
                    ),
                    AppSpacing.gapMd,
                    LifeSegmentedControl<TimeFormatPreference>(
                      key: const Key('pref-time-format'),
                      options: [
                        LifeSegmentOption(
                          value: TimeFormatPreference.system,
                          label: l10n.timeFormatSystem,
                        ),
                        LifeSegmentOption(
                          value: TimeFormatPreference.h12,
                          label: l10n.timeFormat12,
                        ),
                        LifeSegmentOption(
                          value: TimeFormatPreference.h24,
                          label: l10n.timeFormat24,
                        ),
                      ],
                      selected: prefs.timeFormat,
                      onChanged: (v) => controller.setTimeFormat(v),
                    ),
                  ],
                ),
              ),
              _TimeTile(
                icon: Icons.nightlight_outlined,
                title: l10n.reviewTimeTitle,
                minutes: prefs.reviewMinutes,
                fallback: const TimeOfDay(hour: 21, minute: 0),
                onChanged: controller.setReviewMinutes,
              ),
              _TimeTile(
                icon: Icons.wb_twilight_outlined,
                title: l10n.wakeUpTitle,
                minutes: prefs.wakeUpMinutes,
                fallback: const TimeOfDay(hour: 7, minute: 0),
                onChanged: controller.setWakeUpMinutes,
              ),
              SwitchListTile(
                key: const Key('pref-reminder'),
                secondary: const Icon(Icons.notifications_none, size: AppSizes.iconLg),
                title: Text(l10n.prefReminder, style: text.bodyLarge),
                subtitle: Text(l10n.prefReminderNote, style: text.bodySmall),
                value: prefs.dailyReviewReminder,
                onChanged: controller.setDailyReviewReminder,
              ),
            ],
          ),
          AppSpacing.gapXl,
          // ---- Privacy (placeholders, compact) ----
          LifeSettingsGroup(
            title: l10n.sectionPrivacy,
            children: [
              later(Icons.folder_outlined, l10n.privacyData, l10n.privacyDataBody),
              LifeSettingsTile(
                key: const Key('profile-ai'),
                icon: Icons.auto_awesome_outlined,
                title: l10n.aiSettingsTitle,
                subtitle: l10n.aiSettingsSubtitle,
                onTap: () => context.push(
                  ref.read(aiAccessProvider).availability == AiAvailability.needsConsent
                      ? AppRoutes.aiConsent
                      : AppRoutes.aiSettings,
                ),
              ),
              later(
                Icons.verified_user_outlined,
                l10n.privacyPermissions,
                l10n.privacyPermissionsBody,
              ),
            ],
          ),
          AppSpacing.gapXl,
          // ---- About ----
          LifeSettingsGroup(
            title: l10n.sectionAbout,
            children: [
              LifeSettingsTile(
                icon: Icons.info_outline,
                title: l10n.aboutVersion,
                trailing: Text(version, key: const Key('app-version'), style: text.bodyMedium),
              ),
              LifeSettingsTile(
                icon: Icons.explore_outlined,
                title: l10n.aboutApp,
                subtitle: l10n.aboutAppBody,
              ),
              LifeSettingsTile(
                icon: Icons.gavel_outlined,
                title: l10n.aboutTerms,
                onTap: () => legal(l10n.aboutTerms),
              ),
              LifeSettingsTile(
                icon: Icons.privacy_tip_outlined,
                title: l10n.aboutPrivacyPolicy,
                onTap: () => legal(l10n.aboutPrivacyPolicy),
              ),
              LifeSettingsTile(
                icon: Icons.dns_outlined,
                title: l10n.aboutSystemStatus,
                subtitle: l10n.aboutSystemStatusSubtitle,
                onTap: () => context.push(AppRoutes.systemStatus),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TimeTile extends StatelessWidget {
  const _TimeTile({
    required this.icon,
    required this.title,
    required this.minutes,
    required this.fallback,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final int? minutes;
  final TimeOfDay fallback;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = minutes;
    return LifeSettingsTile(
      icon: icon,
      title: title,
      value: value == null ? l10n.notSet : LifeFormat.minutesOfDay(context, value),
      trailing: value == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  LifeFormat.minutesOfDay(context, value),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                IconButton(
                  tooltip: l10n.clearValue,
                  icon: const Icon(Icons.close, size: AppSizes.iconMd),
                  onPressed: () => onChanged(null),
                ),
              ],
            ),
      onTap: () async {
        final picked = await showTimePicker(
          context: context,
          initialTime: value == null ? fallback : TimeOfDay(hour: value ~/ 60, minute: value % 60),
        );
        if (picked != null) onChanged(picked.hour * 60 + picked.minute);
      },
    );
  }
}
