import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:switchboard/dart/MemoryState.dart';
import 'package:switchboard/globalHelpers.dart';
import 'package:switchboard/theme.dart';

/// What can be on the navigation bar of a phone. The names are saved.
enum NavItem {
  alters("Alters", Icons.people_alt),
  fronting("Fronting", Icons.person_pin),
  history("History", Icons.history),
  journal("Journal", Icons.book),
  friends("Friends", Icons.group, "/friends"),
  settings("Settings", Icons.settings, "/settings"),
  images("Images", Icons.photo_library, "/images"),
  folders("Folders", Icons.folder, "/organize");

  const NavItem(this.label, this.icon, [this.route]);
  final String label;
  final IconData icon;

  /// Null for what is part of the main page itself.
  final String? route;

  /// More don't fit on small phones.
  static const most = 5;

  /// Those that were chosen, in order.
  static List<NavItem> get chosen {
    final names = values.asNameMap();
    return {
      for (final n in MemoryState.A.navigation) ?names[n],
    }.take(most).toList();
  }

  /// What the bar shows. A single one leads nowhere, so there is no bar then.
  static List<NavItem> get shown => switch (chosen) {
    final items when items.length < 2 => const [],
    final items => items,
  };
}

/// The bar at the bottom of a page. Its page needs `extendBody: isGlass`.
class BottomBar extends StatelessWidget {
  final List<(String, IconData)> items;

  /// Null if none of them is what is shown.
  final int? selected;
  final void Function(int i) onTap;
  const BottomBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final here = selected != null;
    if (isGlass) {
      return GlassTabBar.bottom(
        selectedIndex: selected ?? 0,
        showIndicator: here,
        onTabSelected: onTap,
        selectedIconColor: here ? getNavSelColor() : Colors.white70,
        unselectedIconColor: Colors.white70,
        tabs: [
          for (final (label, icon) in items)
            GlassTab(label: label, icon: Icon(icon)),
        ],
      );
    }
    return BottomNavigationBar(
      type: BottomNavigationBarType.fixed,
      currentIndex: selected ?? 0,
      onTap: onTap,
      selectedItemColor: here ? getNavSelColor() : getNavUnselColor(),
      unselectedItemColor: getNavUnselColor(),
      items: [
        for (final (label, icon) in items)
          BottomNavigationBarItem(icon: Icon(icon), label: label),
      ],
    );
  }
}

/// Chooses what is on the navigation bar, and in which order.
class NavigationSettings extends StatefulWidget {
  const NavigationSettings({super.key});

  @override
  State<StatefulWidget> createState() => _NavigationSettingsState();
}

class _NavigationSettingsState extends State<NavigationSettings> {
  void _set(List<NavItem> items) {
    setState(() => MemoryState.A.navigation = [for (final i in items) i.name]);
    setAppSettings();
  }

  @override
  Widget build(BuildContext context) {
    final chosen = NavItem.chosen;
    final full = chosen.length >= NavItem.most;
    final others = [
      for (final i in NavItem.values)
        if (!chosen.contains(i)) i,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            chosen.length < 2
                ? "With fewer than two pages there is no bar. The menu at the "
                      "top left has everything."
                : "This is the bar at the bottom on phones. What isn't on it "
                      "is in the menu at the top left.",
          ),
        ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: chosen.length,
          onReorderItem: (from, to) {
            final items = [...chosen];
            items.insert(to, items.removeAt(from));
            _set(items);
          },
          itemBuilder: (_, i) => ListTile(
            key: ValueKey(chosen[i]),
            leading: Icon(chosen[i].icon),
            title: Text(chosen[i].label),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: "Remove ${chosen[i].label}",
                  onPressed: () => _set([...chosen]..removeAt(i)),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.drag_handle),
                  ),
                ),
              ],
            ),
          ),
        ),
        const Divider(),
        for (final item in others)
          ListTile(
            enabled: !full,
            leading: Icon(item.icon),
            title: Text(item.label),
            trailing: IconButton(
              tooltip: "Add ${item.label}",
              onPressed: full ? null : () => _set([...chosen, item]),
              icon: const Icon(Icons.add_circle_outline),
            ),
          ),
        if (full)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text("The bar is full. Remove a page to add another."),
          ),
      ],
    );
  }
}
