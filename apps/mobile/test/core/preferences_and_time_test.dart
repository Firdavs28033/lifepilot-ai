import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/l10n/formatters.dart';
import 'package:lifepilot/core/preferences/app_preferences.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';
import 'package:lifepilot/core/routing/app_routes.dart';
import 'package:lifepilot/core/time/clock.dart';

import '../helpers/test_app.dart';

void main() {
  group('AppPreferences', () {
    test('persist and restore across containers', () {
      final store = InMemoryPreferencesStore();
      final c = testContainer(store: store);
      final ctl = c.read(appPreferencesProvider.notifier)
        ..setInterests({LifeInterest.learning, LifeInterest.productivity})
        ..setWeekStart(WeekStartPreference.sunday)
        ..setWakeUpMinutes(6 * 60 + 30)
        ..setReviewMinutes(21 * 60)
        ..setTimeFormat(TimeFormatPreference.h24)
        ..setDailyReviewReminder(true);
      ctl.completeOnboarding();

      final p = testContainer(store: store).read(appPreferencesProvider);
      expect(p.onboardingCompleted, isTrue);
      expect(p.interests, {LifeInterest.learning, LifeInterest.productivity});
      expect(p.weekStart, WeekStartPreference.sunday);
      expect(p.wakeUpMinutes, 390);
      expect(p.reviewMinutes, 1260);
      expect(p.timeFormat, TimeFormatPreference.h24);
      expect(p.dailyReviewReminder, isTrue);
    });

    test('clearing a time removes it from storage', () {
      final store = InMemoryPreferencesStore();
      final ctl = testContainer(store: store).read(appPreferencesProvider.notifier)
        ..setWakeUpMinutes(420);
      ctl.setWakeUpMinutes(null);
      expect(store.values.containsKey(PreferenceKeys.wakeUpMinutes), isFalse);
    });

    test('display name is trimmed, capped and cleared when blank', () {
      final store = InMemoryPreferencesStore();
      final c = testContainer(store: store);
      final ctl = c.read(appPreferencesProvider.notifier)..setDisplayName('  Aziza  ');
      expect(c.read(appPreferencesProvider).displayName, 'Aziza');

      ctl.setDisplayName('x' * 100);
      expect(
        c.read(appPreferencesProvider).displayName!.length,
        AppPreferencesController.maxDisplayNameLength,
      );

      ctl.setDisplayName('   ');
      expect(c.read(appPreferencesProvider).displayName, isNull);
      expect(store.values.containsKey(PreferenceKeys.displayName), isFalse);
    });

    test('unknown stored enum values fall back to defaults', () {
      final p = testContainer(
        store: InMemoryPreferencesStore({
          PreferenceKeys.weekStart: 'friday',
          PreferenceKeys.timeFormat: 'h36',
        }),
      ).read(appPreferencesProvider);
      expect(p.weekStart, WeekStartPreference.locale);
      expect(p.timeFormat, TimeFormatPreference.system);
    });

    test('24-hour resolution honors the preference', () {
      expect(resolveUse24h(TimeFormatPreference.system, platformValue: true), isTrue);
      expect(resolveUse24h(TimeFormatPreference.h12, platformValue: true), isFalse);
      expect(resolveUse24h(TimeFormatPreference.h24, platformValue: false), isTrue);
    });
  });

  group('time helpers', () {
    test('greeting boundaries come from local time', () {
      expect(dayPartFor(DateTime(2026, 1, 1, 4, 59)), DayPart.evening);
      expect(dayPartFor(DateTime(2026, 1, 1, 5)), DayPart.morning);
      expect(dayPartFor(DateTime(2026, 1, 1, 11, 59)), DayPart.morning);
      expect(dayPartFor(DateTime(2026, 1, 1, 12)), DayPart.afternoon);
      expect(dayPartFor(DateTime(2026, 1, 1, 17, 59)), DayPart.afternoon);
      expect(dayPartFor(DateTime(2026, 1, 1, 18)), DayPart.evening);
    });

    test('startOfWeek respects the first weekday', () {
      final sat = DateTime(2026, 11, 21); // Saturday
      expect(LocalDates.startOfWeek(sat, DateTime.monday), DateTime(2026, 11, 16));
      expect(LocalDates.startOfWeek(sat, DateTime.sunday), DateTime(2026, 11, 15));
      expect(LocalDates.startOfWeek(sat, DateTime.saturday), sat);
      expect(LocalDates.weekOf(sat, DateTime.monday).length, 7);
    });

    test('addDays crosses month boundaries by calendar day', () {
      expect(LocalDates.addDays(DateTime(2026, 11, 30), 1), DateTime(2026, 12, 1));
    });
  });

  group('AppRoutes date params', () {
    test('round-trip and reject invalid input', () {
      final d = DateTime(2026, 3, 9);
      expect(AppRoutes.parseDateParam(AppRoutes.formatDateParam(d)), d);
      expect(AppRoutes.parseDateParam('2026-02-30'), isNull);
      expect(AppRoutes.parseDateParam('../etc'), isNull);
      expect(AppRoutes.parseDateParam(null), isNull);
      expect(AppRoutes.newTaskOn(d), '/tasks/new?date=2026-03-09');
    });
  });
}
