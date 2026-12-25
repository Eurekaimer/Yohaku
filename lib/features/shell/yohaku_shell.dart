import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';

/// Root three-tab navigation shell for Yohaku.
///
/// Uses [IndexedStack] so switching between `Library`, `Statistics`, and
/// `Settings` preserves scroll position and state without reloading.
/// Renders a flat, minimalist bottom navigation bar separated by a crisp
/// 0.75px hairline — zero pill indicators, zero glass blur, zero bounce.
class YohakuShell extends StatefulWidget {
  const YohakuShell({
    super.key,
    required this.libraryPage,
    required this.statisticsPage,
    required this.settingsPage,
    this.initialIndex = 0,
    this.onTabChanged,
  });

  final Widget libraryPage;
  final Widget statisticsPage;
  final Widget settingsPage;
  final int initialIndex;
  final ValueChanged<int>? onTabChanged;

  @override
  State<YohakuShell> createState() => _YohakuShellState();
}

class _YohakuShellState extends State<YohakuShell> {
  static const List<_YohakuTabSpec> _tabs = <_YohakuTabSpec>[
    _YohakuTabSpec(label: 'Library', icon: Icons.menu_book_outlined),
    _YohakuTabSpec(label: 'Statistics', icon: Icons.grid_view_outlined),
    _YohakuTabSpec(label: 'Settings', icon: Icons.tune_outlined),
  ];

  late int _currentIndex = widget.initialIndex.clamp(0, _tabs.length - 1);

  void _selectTab(int index) {
    if (index == _currentIndex || index < 0 || index >= _tabs.length) return;
    setState(() => _currentIndex = index);
    widget.onTabChanged?.call(index);
  }

  @override
  Widget build(BuildContext context) {
    final colors = YohakuColors.of(context);
    return Scaffold(
      backgroundColor: colors.background,
      body: IndexedStack(
        index: _currentIndex,
        children: <Widget>[
          widget.libraryPage,
          widget.statisticsPage,
          widget.settingsPage,
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.background,
          border: Border(
            top: BorderSide(
              color: colors.divider,
              width: YohakuSpacing.hairline,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 58,
            child: Row(
              children: <Widget>[
                for (var i = 0; i < _tabs.length; i++)
                  Expanded(
                    child: _YohakuNavItem(
                      spec: _tabs[i],
                      selected: i == _currentIndex,
                      colors: colors,
                      onTap: () => _selectTab(i),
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

class _YohakuTabSpec {
  const _YohakuTabSpec({required this.label, required this.icon});

  final String label;
  final IconData icon;
}

class _YohakuNavItem extends StatelessWidget {
  const _YohakuNavItem({
    required this.spec,
    required this.selected,
    required this.colors,
    required this.onTap,
  });

  final _YohakuTabSpec spec;
  final bool selected;
  final YohakuColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? colors.accent : colors.secondaryText;
    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(spec.icon, size: 21, color: foreground),
            const SizedBox(height: 3),
            Text(
              spec.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: YohakuTypography.caption(foreground).copyWith(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                letterSpacing: 0.2,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
