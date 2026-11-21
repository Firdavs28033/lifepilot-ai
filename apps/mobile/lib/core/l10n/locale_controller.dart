import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../preferences/preferences_store.dart';

/// Supported app languages. English is the fallback.
abstract final class AppLocales {
  static const english = Locale('en');
  static const uzbek = Locale('uz'); // Uzbek, Latin script
  static const russian = Locale('ru');

  static const fallback = english;
  static const supported = [english, uzbek, russian];

  /// Language names shown in their own language (endonyms), never translated.
  static const endonyms = {'en': 'English', 'uz': 'Oʻzbekcha', 'ru': 'Русский'};
}

/// Picks the best supported locale for the device, falling back to English.
Locale resolveLocale(Locale? deviceLocale, Iterable<Locale> supportedLocales) {
  if (deviceLocale == null) return AppLocales.fallback;
  for (final locale in supportedLocales) {
    if (locale.languageCode == deviceLocale.languageCode) return locale;
  }
  return AppLocales.fallback;
}

/// `null` means "follow the device language". Persisted locally.
class LocaleController extends Notifier<Locale?> {
  @override
  Locale? build() {
    final code = ref.watch(preferencesStoreProvider).getString(PreferenceKeys.locale);
    for (final locale in AppLocales.supported) {
      if (locale.languageCode == code) return locale;
    }
    return null;
  }

  void setLocale(Locale? locale) {
    if (locale != null && !AppLocales.supported.contains(locale)) {
      throw ArgumentError.value(locale, 'locale', 'unsupported');
    }
    state = locale;
    final store = ref.read(preferencesStoreProvider);
    if (locale == null) {
      store.remove(PreferenceKeys.locale);
    } else {
      store.setString(PreferenceKeys.locale, locale.languageCode);
    }
  }
}

final localeControllerProvider = NotifierProvider<LocaleController, Locale?>(LocaleController.new);
