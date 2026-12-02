import 'dart:math' as math;

import 'package:flutter/material.dart';

class MobileNavEntry {
  const MobileNavEntry({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Scrollable navigation used by the mobile dashboard and feature sections.
/// Long feature labels remain readable on narrow phones without overflow.
class MobileBottomNavigation extends StatelessWidget {
  const MobileBottomNavigation({
    super.key,
    required this.entries,
    required this.selectedIndex,
    required this.onSelected,
    this.minimumItemWidth = 112,
    this.compact = false,
  });

  final List<MobileNavEntry> entries;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double minimumItemWidth;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        height: compact ? 58 : 66,
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFDCE8DD))),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final itemWidth = math.max(
              minimumItemWidth,
              constraints.maxWidth / entries.length,
            );
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const ClampingScrollPhysics(),
              child: Row(
                children: [
                  for (var index = 0; index < entries.length; index++)
                    SizedBox(
                      width: itemWidth,
                      height: compact ? 58 : 66,
                      child: _NavigationItem(
                        entry: entries[index],
                        selected: selectedIndex == index,
                        compact: compact,
                        selectedColor: colorScheme.primary,
                        onTap: () => onSelected(index),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem({
    required this.entry,
    required this.selected,
    required this.compact,
    required this.selectedColor,
    required this.onTap,
  });

  final MobileNavEntry entry;
  final bool selected;
  final bool compact;
  final Color selectedColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? selectedColor : const Color(0xFF65736A);
    return Semantics(
      button: true,
      selected: selected,
      label: entry.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 6, vertical: 5),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  selected ? entry.selectedIcon : entry.icon,
                  size: compact ? 20 : 22,
                  color: foreground,
                ),
                const SizedBox(height: 2),
                Text(
                  entry.label,
                  textAlign: TextAlign.center,
                  maxLines: compact ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: compact ? 9.5 : 11,
                    height: 1.05,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
