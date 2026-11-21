import 'package:material_ui/material_ui.dart';

/// One navigation destination (icon pair + localized label).
class LifeNavDestination {
  const LifeNavDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.shortLabel,
  });

  final IconData icon;
  final IconData selectedIcon;

  /// Full name: rail label, tooltip and screen-reader label.
  final String label;

  /// Single-line label for the bottom bar when [label] is too long for 1/5 of a phone.
  final String? shortLabel;
}

/// Text scale cap for bottom-bar labels. Five labels share one phone width; measured
/// with the real font, Russian "Аналитика" wraps on a 360 dp phone above 1.0, so the
/// labels keep a fixed size (as iOS tab bars do). The rest of the app still follows
/// the system text size, and tooltips and screen readers expose the full label.
const lifeNavLabelMaxTextScale = 1.0;

/// Bottom navigation for compact/medium widths.
/// Labels double as accessibility labels; tooltips come from Material.
class LifeBottomNavigation extends StatelessWidget {
  const LifeBottomNavigation({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<LifeNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
      ),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: lifeNavLabelMaxTextScale,
        child: NavigationBar(
          selectedIndex: selectedIndex,
          onDestinationSelected: onSelected,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: [
            for (final d in destinations)
              NavigationDestination(
                icon: Icon(d.icon),
                selectedIcon: Icon(d.selectedIcon),
                label: d.shortLabel ?? d.label,
                tooltip: d.label,
              ),
          ],
        ),
      ),
    );
  }
}

/// Side rail for expanded widths (tablets, landscape).
class LifeNavigationRail extends StatelessWidget {
  const LifeNavigationRail({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<LifeNavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
      ),
      child: NavigationRail(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelected,
        labelType: NavigationRailLabelType.all,
        groupAlignment: -0.6,
        destinations: [
          for (final d in destinations)
            NavigationRailDestination(
              icon: Icon(d.icon),
              selectedIcon: Icon(d.selectedIcon),
              label: Text(d.label),
            ),
        ],
      ),
    );
  }
}
