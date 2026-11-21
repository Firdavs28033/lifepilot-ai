import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/l10n/formatters.dart';
import '../core/l10n/locale_controller.dart';
import '../core/preferences/app_preferences.dart';
import '../core/theme/app_system_ui.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/theme_mode_controller.dart';
import '../l10n/generated/app_localizations.dart';
import 'router.dart';

/// Root widget: wires theme, localization, time format and routing to Riverpod state.
class LifePilotApp extends ConsumerWidget {
  const LifePilotApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeControllerProvider);
    final locale = ref.watch(localeControllerProvider);
    final timeFormat = ref.watch(appPreferencesProvider.select((p) => p.timeFormat));

    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      localeResolutionCallback: resolveLocale,
      routerConfig: router,
      // Applies the 12/24-hour preference app-wide (pickers and formatters).
      builder: (context, child) {
        final media = MediaQuery.of(context);
        // Transparent, scrim-free system bars matching the active theme.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: AppSystemUi.overlayFor(Theme.of(context).brightness),
          child: MediaQuery(
            data: media.copyWith(
              alwaysUse24HourFormat: resolveUse24h(
                timeFormat,
                platformValue: media.alwaysUse24HourFormat,
              ),
            ),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}
