import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/data/data_error.dart';
import '../features/account/account.dart';
import '../features/sync/sync.dart';
import '../core/theme/app_spacing.dart';
import '../core/ui/ui.dart';
import '../l10n/generated/app_localizations.dart';
import 'bootstrap.dart';

/// Shell around the five tabs: bottom bar on phones, rail on wide screens.
///
/// Back behavior: on any tab other than Today, system back returns to Today
/// instead of leaving the app.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static List<LifeNavDestination> destinations(AppLocalizations l10n) => [
    LifeNavDestination(
      icon: Icons.wb_sunny_outlined,
      selectedIcon: Icons.wb_sunny,
      label: l10n.navToday,
    ),
    LifeNavDestination(
      icon: Icons.calendar_today_outlined,
      selectedIcon: Icons.calendar_today,
      label: l10n.navPlanner,
    ),
    LifeNavDestination(
      icon: Icons.auto_awesome_outlined,
      selectedIcon: Icons.auto_awesome,
      label: l10n.navCoach,
      shortLabel: l10n.navCoachShort,
    ),
    LifeNavDestination(
      icon: Icons.insights_outlined,
      selectedIcon: Icons.insights,
      label: l10n.navInsights,
    ),
    LifeNavDestination(
      icon: Icons.person_outline,
      selectedIcon: Icons.person,
      label: l10n.navProfile,
    ),
  ];

  void _select(int index) {
    if (index != navigationShell.currentIndex) HapticFeedback.selectionClick();
    // Re-tapping the current tab returns it to its root.
    navigationShell.goBranch(index, initialLocation: index == navigationShell.currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final items = destinations(l10n);
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.medium;
    final index = navigationShell.currentIndex;

    return SyncLifecycleListener(
      child: _DataErrorListener(
        child: PopScope(
          canPop: index == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && index != 0) _select(0);
          },
          child: Scaffold(
            body: wide
                ? Row(
                    children: [
                      SafeArea(
                        right: false,
                        child: LifeNavigationRail(
                          destinations: items,
                          selectedIndex: index,
                          onSelected: _select,
                        ),
                      ),
                      Expanded(child: navigationShell),
                    ],
                  )
                : navigationShell,
            bottomNavigationBar: wide
                ? null
                : LifeBottomNavigation(
                    destinations: items,
                    selectedIndex: index,
                    onSelected: _select,
                  ),
          ),
        ),
      ),
    );
  }
}

/// Shows local-storage problems to the user; nothing fails silently.
class _DataErrorListener extends ConsumerStatefulWidget {
  const _DataErrorListener({required this.child});

  final Widget child;

  @override
  ConsumerState<_DataErrorListener> createState() => _DataErrorListenerState();
}

class _DataErrorListenerState extends ConsumerState<_DataErrorListener> {
  @override
  void initState() {
    super.initState();
    if (ref.read(startupLoadFailedProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) LifeSnackbar.show(context, AppLocalizations.of(context).dataLoadFailed);
      });
    }
    // A session restored before the choice was made asks again.
    if (ref.read(accountControllerProvider).workspaceChoicePending) _askWorkspace();
  }

  var _asking = false;

  /// After the frame, so the sign-in screen has navigated away first.
  void _askWorkspace() => WidgetsBinding.instance.addPostFrameCallback((_) async {
    if (!mounted || _asking || !ref.read(accountControllerProvider).workspaceChoicePending) return;
    _asking = true;
    try {
      await showWorkspaceChoice(context, ref);
    } finally {
      _asking = false;
    }
  });

  @override
  Widget build(BuildContext context) {
    ref.listen(accountControllerProvider.select((s) => s.workspaceChoicePending), (_, pending) {
      if (pending) _askWorkspace();
    });
    ref.listen(dataErrorProvider, (_, error) {
      if (error == null) return;
      final l10n = AppLocalizations.of(context);
      LifeSnackbar.show(
        context,
        error.kind == DataErrorKind.saveFailed ? l10n.dataSaveFailed : l10n.dataLoadFailed,
      );
    });
    return widget.child;
  }
}
