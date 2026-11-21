import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../l10n/formatters.dart';
import '../l10n/locale_controller.dart';
import '../theme/app_spacing.dart';
import '../theme/theme_mode_controller.dart';
import '../ui/ui.dart';
import 'app_preferences.dart';

// Preference controls shared by Onboarding and Profile.

class LanguageSelector extends ConsumerWidget {
  const LanguageSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final selected = ref.watch(localeControllerProvider);
    final controller = ref.read(localeControllerProvider.notifier);
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        ChoiceChip(
          label: Text(l10n.languageSystem),
          selected: selected == null,
          onSelected: (_) => controller.setLocale(null),
        ),
        for (final locale in AppLocales.supported)
          ChoiceChip(
            key: Key('locale-${locale.languageCode}'),
            label: Text(AppLocales.endonyms[locale.languageCode]!),
            selected: selected == locale,
            onSelected: (_) => controller.setLocale(locale),
          ),
      ],
    );
  }
}

class ThemeSelector extends ConsumerWidget {
  const ThemeSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final mode = ref.watch(themeModeControllerProvider);
    return LifeSegmentedControl<ThemeMode>(
      key: const Key('theme-selector'),
      options: [
        LifeSegmentOption(
          value: ThemeMode.system,
          icon: Icons.brightness_auto_outlined,
          label: l10n.themeSystem,
        ),
        LifeSegmentOption(
          value: ThemeMode.light,
          icon: Icons.light_mode_outlined,
          label: l10n.themeLight,
        ),
        LifeSegmentOption(
          value: ThemeMode.dark,
          icon: Icons.dark_mode_outlined,
          label: l10n.themeDark,
        ),
      ],
      selected: mode,
      onChanged: (v) => ref.read(themeModeControllerProvider.notifier).setThemeMode(v),
    );
  }
}

class WeekStartSelector extends StatelessWidget {
  const WeekStartSelector({super.key, required this.value, required this.onChanged});

  final WeekStartPreference value;
  final ValueChanged<WeekStartPreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String label(WeekStartPreference p) => switch (p) {
      WeekStartPreference.locale => l10n.weekStartLocale,
      WeekStartPreference.monday => l10n.weekStartMonday,
      WeekStartPreference.sunday => l10n.weekStartSunday,
      WeekStartPreference.saturday => l10n.weekStartSaturday,
    };
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final p in WeekStartPreference.values)
          ChoiceChip(label: Text(label(p)), selected: value == p, onSelected: (_) => onChanged(p)),
      ],
    );
  }
}

class TimePreferenceField extends StatelessWidget {
  const TimePreferenceField({
    super.key,
    required this.label,
    required this.minutes,
    required this.fallback,
    required this.onChanged,
  });

  final String label;
  final int? minutes;
  final TimeOfDay fallback;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = minutes;
    return LifePickerField(
      label: l10n.optionalField(label),
      value: value == null ? l10n.notSet : LifeFormat.minutesOfDay(context, value),
      icon: Icons.schedule,
      onTap: () async {
        final picked = await showTimePicker(
          context: context,
          initialTime: value == null ? fallback : TimeOfDay(hour: value ~/ 60, minute: value % 60),
        );
        if (picked != null) onChanged(picked.hour * 60 + picked.minute);
      },
      onClear: value == null ? null : () => onChanged(null),
      clearLabel: l10n.clearValue,
    );
  }
}
