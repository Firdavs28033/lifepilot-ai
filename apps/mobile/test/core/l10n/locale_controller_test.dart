import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/l10n/locale_controller.dart';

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
    test('defaults to following the system and accepts supported locales', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(localeControllerProvider), isNull);
      container.read(localeControllerProvider.notifier).setLocale(AppLocales.uzbek);
      expect(container.read(localeControllerProvider), AppLocales.uzbek);
      container.read(localeControllerProvider.notifier).setLocale(null);
      expect(container.read(localeControllerProvider), isNull);
    });

    test('rejects unsupported locales', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        () => container.read(localeControllerProvider.notifier).setLocale(const Locale('fr')),
        throwsArgumentError,
      );
    });
  });
}
