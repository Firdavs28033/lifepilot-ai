import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Key-value storage for NON-SENSITIVE preferences only (theme, language,
/// onboarding flags, display preferences).
///
/// Backed by `shared_preferences`, which is not encrypted: never store
/// tokens, passwords, or user content (tasks, goals, notes) here.
abstract interface class PreferencesStore {
  String? getString(String key);
  bool? getBool(String key);
  int? getInt(String key);
  List<String>? getStringList(String key);

  Future<void> setString(String key, String value);
  Future<void> setBool(String key, bool value);
  Future<void> setInt(String key, int value);
  Future<void> setStringList(String key, List<String> value);
  Future<void> remove(String key);
}

class SharedPreferencesStore implements PreferencesStore {
  SharedPreferencesStore(this._prefs);

  final SharedPreferences _prefs;

  @override
  String? getString(String key) => _prefs.getString(key);
  @override
  bool? getBool(String key) => _prefs.getBool(key);
  @override
  int? getInt(String key) => _prefs.getInt(key);
  @override
  List<String>? getStringList(String key) => _prefs.getStringList(key);

  @override
  Future<void> setString(String key, String value) => _prefs.setString(key, value);
  @override
  Future<void> setBool(String key, bool value) => _prefs.setBool(key, value);
  @override
  Future<void> setInt(String key, int value) => _prefs.setInt(key, value);
  @override
  Future<void> setStringList(String key, List<String> value) => _prefs.setStringList(key, value);
  @override
  Future<void> remove(String key) => _prefs.remove(key);
}

/// Must be overridden at startup (see `main.dart`) or in tests.
final preferencesStoreProvider = Provider<PreferencesStore>(
  (ref) => throw UnimplementedError('preferencesStoreProvider must be overridden'),
);

/// All preference keys in one place.
abstract final class PreferenceKeys {
  static const themeMode = 'pref.theme_mode';
  static const locale = 'pref.locale';
  static const onboardingCompleted = 'pref.onboarding_completed';
  static const interests = 'pref.interests';
  static const weekStart = 'pref.week_start';
  static const wakeUpMinutes = 'pref.wake_up_minutes';
  static const reviewMinutes = 'pref.review_minutes';
  static const timeFormat = 'pref.time_format';
  static const displayName = 'pref.display_name';
  static const dailyReviewReminder = 'pref.daily_review_reminder';
}
