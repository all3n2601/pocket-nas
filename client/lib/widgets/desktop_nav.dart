import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/pocket_nas_theme.dart';
import 'pocket_nas_art.dart';

/// "⌘" on macOS and iOS, "Ctrl+" elsewhere, for shortcut hints in tooltips.
String get shortcutPrefix => switch (defaultTargetPlatform) {
      TargetPlatform.macOS || TargetPlatform.iOS => '⌘',
      _ => 'Ctrl+',
    };

/// A main tab: shown in the sidebar, the rail and the phone's bottom bar.
class NavTab {
  const NavTab({required this.label, required this.icon, required this.selectedIcon});

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// A tool that opens its own screen on top of the shell (Trash, Favorites, ...).
class NavTool {
  const NavTool({required this.label, required this.icon, required this.onOpen, this.shortcut});

  final String label;
  final IconData icon;
  final VoidCallback onOpen;
  final String? shortcut;
}

/// Name and avatar of the signed-in user, with a sign-out action.
class UserChip extends StatelessWidget {
  const UserChip({super.key, required this.username, required this.onSignOut, required this.signingOut});

  final String username;
  final VoidCallback onSignOut;
  final bool signingOut;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final initial = username.isEmpty ? '?' : username.substring(0, 1).toUpperCase();
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(PocketNasRadius.sm),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 15,
            backgroundColor: p.accent,
            child: Text(initial, style: TextStyle(color: p.onAccent, fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              username,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (signingOut)
            const Padding(
              padding: EdgeInsets.all(10),
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else
            IconButton(
              tooltip: 'Sign out',
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.logout_rounded, size: 20, color: p.muted),
              onPressed: onSignOut,
            ),
        ],
      ),
    );
  }
}

/// One row in the sidebar: hover highlight, pointer cursor, focus ring, tooltip.
class SidebarItem extends StatelessWidget {
  const SidebarItem({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.selected = false,
    this.shortcut,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;

  /// Key hint appended to the tooltip, e.g. "⌘2".
  final String? shortcut;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final color = selected ? p.accent : p.text;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: shortcut == null ? label : '$label  $shortcut',
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
          color: selected ? p.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            mouseCursor: SystemMouseCursors.click,
            hoverColor: p.raised,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: selected ? p.accent : p.muted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: color, fontWeight: selected ? FontWeight.w700 : FontWeight.w600, fontSize: 14.5),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The labelled sidebar of the expanded layout (about 240 px wide).
class DesktopSidebar extends StatelessWidget {
  const DesktopSidebar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelect,
    required this.tools,
    required this.username,
    required this.onSignOut,
    required this.signingOut,
  });

  static const double width = 240;

  final List<NavTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final List<NavTool> tools;
  final String username;
  final VoidCallback onSignOut;
  final bool signingOut;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    Widget label(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
          child: Text(
            text.toUpperCase(),
            style: TextStyle(color: p.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8),
          ),
        );
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(right: BorderSide(color: p.line)),
      ),
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 22, 20, 6),
            child: Row(
              children: [
                PocketNasMark(size: 30),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Pocket NAS',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.3),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                label('Workspace'),
                for (var i = 0; i < tabs.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: SidebarItem(
                      label: tabs[i].label,
                      icon: i == selectedIndex ? tabs[i].selectedIcon : tabs[i].icon,
                      selected: i == selectedIndex,
                      shortcut: '$shortcutPrefix${i + 1}',
                      onTap: () => onSelect(i),
                    ),
                  ),
                label('Tools'),
                for (final tool in tools)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: SidebarItem(label: tool.label, icon: tool.icon, shortcut: tool.shortcut, onTap: tool.onOpen),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: UserChip(username: username, onSignOut: onSignOut, signingOut: signingOut),
          ),
        ],
      ),
    );
  }
}

/// The collapsed icon rail of the medium layout.
class DesktopRail extends StatelessWidget {
  const DesktopRail({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelect,
    required this.tools,
    required this.username,
    required this.onSignOut,
    required this.signingOut,
  });

  final List<NavTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final List<NavTool> tools;
  final String username;
  final VoidCallback onSignOut;
  final bool signingOut;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final initial = username.isEmpty ? '?' : username.substring(0, 1).toUpperCase();
    return DecoratedBox(
      decoration: BoxDecoration(border: Border(right: BorderSide(color: p.line))),
      child: NavigationRail(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelect,
        labelType: NavigationRailLabelType.none,
        minWidth: 76,
        leading: const Padding(
          padding: EdgeInsets.only(top: 18, bottom: 14),
          child: Tooltip(message: 'Pocket NAS', child: PocketNasMark(size: 32)),
        ),
        destinations: [
          for (var i = 0; i < tabs.length; i++)
            NavigationRailDestination(
              icon: Tooltip(message: '${tabs[i].label}  $shortcutPrefix${i + 1}', child: Icon(tabs[i].icon)),
              selectedIcon: Tooltip(message: '${tabs[i].label}  $shortcutPrefix${i + 1}', child: Icon(tabs[i].selectedIcon)),
              label: Text(tabs[i].label),
            ),
        ],
        trailing: Expanded(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PopupMenuButton<NavTool>(
                    tooltip: 'Tools',
                    icon: Icon(Icons.apps_rounded, color: p.muted),
                    onSelected: (tool) => tool.onOpen(),
                    itemBuilder: (_) => [
                      for (final tool in tools)
                        PopupMenuItem<NavTool>(
                          value: tool,
                          child: Row(
                            children: [Icon(tool.icon, size: 20, color: p.muted), const SizedBox(width: 12), Text(tool.label)],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (signingOut)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else
                    IconButton(
                      tooltip: 'Sign out ($username)',
                      icon: CircleAvatar(
                        radius: 15,
                        backgroundColor: p.accent,
                        child: Text(initial, style: TextStyle(color: p.onAccent, fontWeight: FontWeight.w700, fontSize: 14)),
                      ),
                      onPressed: onSignOut,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
