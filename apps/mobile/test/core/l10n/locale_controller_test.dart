import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/l10n/locale_controller.dart';
import 'package:lifepilot/core/preferences/preferences_store.dart';

import '../../helpers/test_app.dart';

void main() {
  group('resolveLocale', () {
    test('matches a supported language regardless of region', () {
      expect(resolveLocale(const Locale('ru', 'RU'), AppLocales.supported), AppLocales.russian);
      expect(resolveLocale(const Locale('uz', 'UZ'), AppLocales.supported), AppLocales.uzbek);
    });

    test('falls back to English for unsupported or missing locales', () {
      expect(resolveLocale(const Locale('de'), AppLocales.supported), AppLocales.english);
      expect(resolveLocale(null, AppLocales.supported), AppLocales.english);
    });
  });

  group('LocaleController', () {
    test('defaults to the system language and persists explicit choices', () {
      final store = InMemoryPreferencesStore();
      final container = testContainer(store: store);

      expect(container.read(localeControllerProvider), isNull);
      container.read(localeControllerProvider.notifier).setLocale(AppLocales.uzbek);
      expect(container.read(localeControllerProvider), AppLocales.uzbek);
      expect(store.values[PreferenceKeys.locale], 'uz');

      container.read(localeControllerProvider.notifier).setLocale(null);
      expect(container.read(localeControllerProvider), isNull);
      expect(store.values.containsKey(PreferenceKeys.locale), isFalse);
    });

    test('restores the stored language on startup', () {
      final container = testContainer(
        store: InMemoryPreferencesStore({PreferenceKeys.locale: 'ru'}),
      );
      expect(container.read(localeControllerProvider), AppLocales.russian);
    });

    test('ignores an unknown stored language', () {
      final container = testContainer(
        store: InMemoryPreferencesStore({PreferenceKeys.locale: 'xx'}),
      );
      expect(container.read(localeControllerProvider), isNull);
    });

    test('rejects unsupported locales', () {
      final container = testContainer();
      expect(
        () => container.read(localeControllerProvider.notifier).setLocale(const Locale('fr')),
        throwsArgumentError,
      );
    });
  });
}
