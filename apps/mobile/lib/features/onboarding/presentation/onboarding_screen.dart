import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/preferences/app_preferences.dart';
import '../../../core/preferences/preference_controls.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/ui/ui.dart';
import '../../../l10n/generated/app_localizations.dart';

String interestLabel(AppLocalizations l10n, LifeInterest i) => switch (i) {
  LifeInterest.productivity => l10n.interestProductivity,
  LifeInterest.healthyHabits => l10n.interestHealthyHabits,
  LifeInterest.learning => l10n.interestLearning,
  LifeInterest.personalGoals => l10n.interestPersonalGoals,
  LifeInterest.timeManagement => l10n.interestTimeManagement,
  LifeInterest.workLifeBalance => l10n.interestWorkLifeBalance,
  LifeInterest.everydayOrganization => l10n.interestEverydayOrganization,
};

/// First-launch flow: welcome → interests → how it helps → preferences.
///
/// Skippable at every step (defaults are kept). Asks for no permissions and
/// collects no personal data beyond optional, on-device preferences.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  static const stepCount = 4;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pages = PageController();
  int _step = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _finish() => ref.read(appPreferencesProvider.notifier).completeOnboarding();

  void _go(int step) {
    setState(() => _step = step);
    final duration = AppMotion.duration(context, AppMotion.slow);
    if (duration == Duration.zero) {
      _pages.jumpToPage(step);
    } else {
      _pages.animateToPage(step, duration: duration, curve: AppMotion.emphasized);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final last = _step == OnboardingScreen.stepCount - 1;

    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0) _go(_step - 1);
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: AppBreakpoints.maxContentWidth),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.sm,
                      AppSpacing.sm,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            label: l10n.onbStepLabel(
                              (_step + 1).toString(),
                              OnboardingScreen.stepCount.toString(),
                            ),
                            child: _StepDots(step: _step),
                          ),
                        ),
                        if (!last)
                          TextButton(
                            key: const Key('onboarding-skip'),
                            onPressed: _finish,
                            child: Text(l10n.skip),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PageView(
                      controller: _pages,
                      physics: const NeverScrollableScrollPhysics(),
                      children: const [_Welcome(), _Interests(), _Intro(), _Preferences()],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Row(
                      children: [
                        if (_step > 0) ...[
                          Expanded(
                            child: LifeSecondaryButton(
                              label: l10n.back,
                              onPressed: () => _go(_step - 1),
                            ),
                          ),
                          AppSpacing.gapMd,
                        ],
                        Expanded(
                          flex: 2,
                          child: LifePrimaryButton(
                            key: const Key('onboarding-next'),
                            label: switch (_step) {
                              0 => l10n.onbGetStarted,
                              _ when last => l10n.onbFinish,
                              _ => l10n.next,
                            },
                            onPressed: last ? _finish : () => _go(_step + 1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepDots extends StatelessWidget {
  const _StepDots({required this.step});

  final int step;

  @override
  Widget build(BuildContext context) {
    final colors = LifeColors.of(context);
    return ExcludeSemantics(
      child: Row(
        children: [
          for (var i = 0; i < OnboardingScreen.stepCount; i++)
            AnimatedContainer(
              duration: AppMotion.duration(context, AppMotion.medium),
              margin: const EdgeInsets.only(right: AppSpacing.xs),
              width: i == step ? AppSpacing.xl : AppSpacing.sm,
              height: AppSpacing.sm,
              decoration: BoxDecoration(
                color: i <= step ? colors.accent : colors.border,
                borderRadius: AppRadius.pillAll,
              ),
            ),
        ],
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl, vertical: AppSpacing.lg),
    children: children,
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final colors = LifeColors.of(context);
    return _Page(
      children: [
        AppSpacing.gapXxl,
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: AppRadius.xlAll,
            ),
            child: Icon(Icons.explore_outlined, size: 40, color: colors.accent),
          ),
        ),
        AppSpacing.gapXl,
        Text(l10n.appTitle, style: text.labelLarge?.copyWith(color: colors.accent)),
        AppSpacing.gapSm,
        Text(l10n.onbWelcomeTitle, style: text.displaySmall),
        AppSpacing.gapLg,
        Text(l10n.onbWelcomeSubtitle, style: text.bodyLarge),
      ],
    );
  }
}

class _Interests extends ConsumerWidget {
  const _Interests();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final selected = ref.watch(appPreferencesProvider.select((p) => p.interests));
    return _Page(
      children: [
        Text(l10n.onbGoalsTitle, style: text.headlineMedium),
        AppSpacing.gapSm,
        Text(l10n.onbGoalsSubtitle, style: text.bodyMedium),
        AppSpacing.gapXl,
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final i in LifeInterest.values)
              FilterChip(
                key: Key('interest-${i.name}'),
                label: Text(interestLabel(l10n, i)),
                selected: selected.contains(i),
                onSelected: (on) => ref
                    .read(appPreferencesProvider.notifier)
                    .setInterests(on ? {...selected, i} : ({...selected}..remove(i))),
              ),
          ],
        ),
      ],
    );
  }
}

class _Intro extends ConsumerWidget {
  const _Intro();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final interests = ref.watch(appPreferencesProvider.select((p) => p.interests));
    final items = [
      (Icons.event_note_outlined, l10n.onbIntroPlanTitle, l10n.onbIntroPlanBody),
      (Icons.task_alt, l10n.onbIntroTrackTitle, l10n.onbIntroTrackBody),
      (Icons.insights_outlined, l10n.onbIntroImproveTitle, l10n.onbIntroImproveBody),
    ];
    return _Page(
      children: [
        Text(l10n.onbIntroTitle, style: text.headlineMedium),
        AppSpacing.gapXl,
        for (final (i, (icon, title, body)) in items.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: LifeEntrance(
              delayIndex: i,
              child: LifeCard(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: LifeColors.of(context).accent),
                    AppSpacing.gapMd,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: text.titleMedium),
                          AppSpacing.gapXs,
                          Text(body, style: text.bodyMedium),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (interests.isNotEmpty) ...[
          AppSpacing.gapMd,
          Text(l10n.onbIntroFocus, style: text.labelLarge),
          AppSpacing.gapSm,
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final i in LifeInterest.values)
                if (interests.contains(i))
                  LifeBadge(label: interestLabel(l10n, i), tone: LifeTone.accent),
            ],
          ),
        ],
      ],
    );
  }
}

class _Preferences extends ConsumerWidget {
  const _Preferences();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final prefs = ref.watch(appPreferencesProvider);
    final controller = ref.read(appPreferencesProvider.notifier);
    return _Page(
      children: [
        Text(l10n.onbPrefsTitle, style: text.headlineMedium),
        AppSpacing.gapSm,
        Text(l10n.onbPrefsSubtitle, style: text.bodyMedium),
        AppSpacing.gapXl,
        Text(l10n.languageTitle, style: text.labelLarge),
        AppSpacing.gapSm,
        const LanguageSelector(),
        AppSpacing.gapXl,
        Text(l10n.themeTitle, style: text.labelLarge),
        AppSpacing.gapSm,
        const ThemeSelector(),
        AppSpacing.gapXl,
        Text(l10n.weekStartTitle, style: text.labelLarge),
        AppSpacing.gapSm,
        WeekStartSelector(value: prefs.weekStart, onChanged: controller.setWeekStart),
        AppSpacing.gapXl,
        TimePreferenceField(
          label: l10n.wakeUpTitle,
          minutes: prefs.wakeUpMinutes,
          fallback: const TimeOfDay(hour: 7, minute: 0),
          onChanged: controller.setWakeUpMinutes,
        ),
        AppSpacing.gapLg,
        TimePreferenceField(
          label: l10n.reviewTimeTitle,
          minutes: prefs.reviewMinutes,
          fallback: const TimeOfDay(hour: 21, minute: 0),
          onChanged: controller.setReviewMinutes,
        ),
        AppSpacing.gapLg,
        LifeNotice(message: l10n.onbNotificationsNote, icon: Icons.notifications_off_outlined),
      ],
    );
  }
}
