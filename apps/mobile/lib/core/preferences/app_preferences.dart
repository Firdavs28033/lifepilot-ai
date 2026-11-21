import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'preferences_store.dart';

/// 12/24-hour clock preference. [system] follows the device setting.
enum TimeFormatPreference { system, h12, h24 }

/// First day of the week. [locale] follows the active language's convention.
enum WeekStartPreference { locale, monday, sunday, saturday }

/// User interests chosen during onboarding. Used only on-device to
/// personalise copy; never sent anywhere.
enum LifeInterest {
  productivity,
  healthyHabits,
  learning,
  personalGoals,
  timeManagement,
  workLifeBalance,
  everydayOrganization,
}

/// Non-sensitive app preferences (theme and language live in their own controllers).
class AppPreferences {
  const AppPreferences({
    this.onboardingCompleted = false,
    this.interests = const {},
    this.weekStart = WeekStartPreference.locale,
    this.wakeUpMinutes,
    this.reviewMinutes,
    this.timeFormat = TimeFormatPreference.system,
    this.displayName,
    this.dailyReviewReminder = false,
  });

  final bool onboardingCompleted;
  final Set<LifeInterest> interests;
  final WeekStartPreference weekStart;

  /// Minutes after midnight, or null when not set.
  final int? wakeUpMinutes;
  final int? reviewMinutes;
  final TimeFormatPreference timeFormat;
  final String? displayName;

  /// Stored preference only. No notification is scheduled in Phase 02 and no
  /// notification permission is requested.
  final bool dailyReviewReminder;

  AppPreferences copyWith({
    bool? onboardingCompleted,
    Set<LifeInterest>? interests,
    WeekStartPreference? weekStart,
    int? Function()? wakeUpMinutes,
    int? Function()? reviewMinutes,
    TimeFormatPreference? timeFormat,
    String? Function()? displayName,
    bool? dailyReviewReminder,
  }) => AppPreferences(
    onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    interests: interests ?? this.interests,
    weekStart: weekStart ?? this.weekStart,
    wakeUpMinutes: wakeUpMinutes != null ? wakeUpMinutes() : this.wakeUpMinutes,
    reviewMinutes: reviewMinutes != null ? reviewMinutes() : this.reviewMinutes,
    timeFormat: timeFormat ?? this.timeFormat,
    displayName: displayName != null ? displayName() : this.displayName,
    dailyReviewReminder: dailyReviewReminder ?? this.dailyReviewReminder,
  );
}

T _enumByName<T extends Enum>(List<T> values, String? name, T fallback) =>
    values.firstWhere((v) => v.name == name, orElse: () => fallback);

class AppPreferencesController extends Notifier<AppPreferences> {
  static const maxDisplayNameLength = 40;

  PreferencesStore get _store => ref.read(preferencesStoreProvider);

  @override
  AppPreferences build() {
    final s = ref.watch(preferencesStoreProvider);
    final interestNames = s.getStringList(PreferenceKeys.interests) ?? const [];
    return AppPreferences(
      onboardingCompleted: s.getBool(PreferenceKeys.onboardingCompleted) ?? false,
      interests: {
        for (final i in LifeInterest.values)
          if (interestNames.contains(i.name)) i,
      },
      weekStart: _enumByName(
        WeekStartPreference.values,
        s.getString(PreferenceKeys.weekStart),
        WeekStartPreference.locale,
      ),
      wakeUpMinutes: s.getInt(PreferenceKeys.wakeUpMinutes),
      reviewMinutes: s.getInt(PreferenceKeys.reviewMinutes),
      timeFormat: _enumByName(
        TimeFormatPreference.values,
        s.getString(PreferenceKeys.timeFormat),
        TimeFormatPreference.system,
      ),
      displayName: s.getString(PreferenceKeys.displayName),
      dailyReviewReminder: s.getBool(PreferenceKeys.dailyReviewReminder) ?? false,
    );
  }

  void completeOnboarding() {
    state = state.copyWith(onboardingCompleted: true);
    _store.setBool(PreferenceKeys.onboardingCompleted, true);
  }

  void setInterests(Set<LifeInterest> interests) {
    state = state.copyWith(interests: Set.unmodifiable(interests));
    _store.setStringList(PreferenceKeys.interests, [for (final i in interests) i.name]);
  }

  void setWeekStart(WeekStartPreference value) {
    state = state.copyWith(weekStart: value);
    _store.setString(PreferenceKeys.weekStart, value.name);
  }

  void setWakeUpMinutes(int? minutes) {
    state = state.copyWith(wakeUpMinutes: () => minutes);
    _setOrRemoveInt(PreferenceKeys.wakeUpMinutes, minutes);
  }

  void setReviewMinutes(int? minutes) {
    state = state.copyWith(reviewMinutes: () => minutes);
    _setOrRemoveInt(PreferenceKeys.reviewMinutes, minutes);
  }

  void setTimeFormat(TimeFormatPreference value) {
    state = state.copyWith(timeFormat: value);
    _store.setString(PreferenceKeys.timeFormat, value.name);
  }

  /// Trims, caps length, and clears the name when empty.
  void setDisplayName(String? name) {
    var value = name?.trim();
    if (value != null && value.length > maxDisplayNameLength) {
      value = value.substring(0, maxDisplayNameLength);
    }
    final cleaned = (value == null || value.isEmpty) ? null : value;
    state = state.copyWith(displayName: () => cleaned);
    if (cleaned == null) {
      _store.remove(PreferenceKeys.displayName);
    } else {
      _store.setString(PreferenceKeys.displayName, cleaned);
    }
  }

  void setDailyReviewReminder(bool enabled) {
    state = state.copyWith(dailyReviewReminder: enabled);
    _store.setBool(PreferenceKeys.dailyReviewReminder, enabled);
  }

  void _setOrRemoveInt(String key, int? value) {
    if (value == null) {
      _store.remove(key);
    } else {
      _store.setInt(key, value);
    }
  }
}

final appPreferencesProvider = NotifierProvider<AppPreferencesController, AppPreferences>(
  AppPreferencesController.new,
);
