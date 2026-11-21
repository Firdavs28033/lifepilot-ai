// Guards placeholder ORDER in generated messages: a mismatch between the
// generated parameter order and call sites once swapped start/end times and
// this-week/last-week counts (found in Phase 02.1 previews).

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/l10n/generated/app_localizations.dart';

void main() {
  for (final code in ['en', 'uz', 'ru']) {
    final l = lookupAppLocalizations(Locale(code));

    test('$code: multi-placeholder messages keep argument meaning', () {
      final range = l.timeRange('09:00', '10:30');
      expect(range.indexOf('09:00'), lessThan(range.indexOf('10:30')));

      final trend = l.insightsTrendValue('7', '3');
      // "this week" value must be the one tied to the this-week wording.
      expect(trend, contains('7'));
      expect(trend, contains('3'));
      expect(l.insightsTrendValue('7', '3'), isNot(l.insightsTrendValue('3', '7')));

      expect(l.todayProgressValue('1', '4'), contains('1'));
      expect(l.goalProgressLabel('2', '5'), contains('5'));
      expect(l.durationHoursMinutes('2', '15'), contains('2'));
    });
  }

  test('en: exact wording proves the order', () {
    final l = lookupAppLocalizations(const Locale('en'));
    expect(l.timeRange('9:00 AM', '10:30 AM'), '9:00 AM – 10:30 AM');
    expect(l.insightsTrendValue('7', '3'), '7 tasks done this week · 3 last week');
    expect(
      l.insightsDailyReview('1', '2', '0', '1'),
      'Today: 1 of 2 tasks and 0 of 1 habits done.',
    );
    expect(l.todayProgressValue('1', '4'), '1 of 4 tasks done');
    expect(l.onbStepLabel('2', '4'), 'Step 2 of 4');
    expect(l.durationHoursMinutes('2', '15'), '2 h 15 min');
    expect(l.insightsHabitValue('5', '1', '2'), '5 done · 1 missed · 2 not recorded');
  });

  test('ru and uz put the same values in the right slots', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.insightsTrendValue('7', '3'), 'На этой неделе выполнено 7 · на прошлой 3');
    expect(ru.todayProgressValue('1', '4'), 'Выполнено 1 из 4');
    final uz = lookupAppLocalizations(const Locale('uz'));
    expect(uz.todayProgressValue('1', '4'), '4 ta vazifadan 1 tasi bajarildi');
    expect(uz.insightsTrendValue('7', '3'), 'Shu hafta 7 ta vazifa bajarildi · oʻtgan hafta 3 ta');
  });
}
