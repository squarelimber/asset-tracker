import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/responsive.dart';
import '../components/key_shortcuts.dart';
import '../pages/assets/quick_record_sheet.dart';
import '../tokens.dart';

/// App shell with adaptive navigation:
/// - Phone: symmetric 2 + 1 + 2 bottom bar (总览 · 资产 · [+] · 行情 · 复盘)
/// - Desktop: persistent side rail with top `+ 记一笔` button + 4 main tabs
class ShellPage extends StatelessWidget {
  const ShellPage({super.key, required this.child});

  final Widget child;

  static const _destinations = [
    (
      icon: Icons.donut_large_outlined,
      activeIcon: Icons.donut_large,
      label: '总览',
      path: '/portfolio',
    ),
    (
      icon: Icons.account_balance_wallet_outlined,
      activeIcon: Icons.account_balance_wallet,
      label: '资产',
      path: '/assets',
    ),
    (
      icon: Icons.candlestick_chart_outlined,
      activeIcon: Icons.candlestick_chart,
      label: '行情',
      path: '/markets',
    ),
    (
      icon: Icons.assessment_outlined,
      activeIcon: Icons.assessment,
      label: '复盘',
      path: '/review',
    ),
  ];

  static const _rootTabPaths = {
    '/portfolio',
    '/assets',
    '/markets',
    '/review',
  };

  static const _secondaryPaths = {
    '/transactions',
    '/alerts',
    '/settings',
    '/portfolio-analysis',
    '/analysis-settings',
    '/instrument',
  };
  static const _analysisPaths = {
    '/earnings-calendar',
    '/product-earnings',
    '/category-earnings',
  };

  static void _openDestination(BuildContext context, String path) {
    final router = GoRouter.of(context);
    if (router.state.uri.path == path) {
      final nav = Navigator.of(context);
      if (nav.canPop()) nav.popUntil((route) => route.isFirst);
      return;
    }
    if (_rootTabPaths.contains(path)) {
      router.go(path);
    } else {
      router.push(path);
    }
  }

  static int _tabIndexForPath(String path) {
    if (path.startsWith('/assets') ||
        path.startsWith('/holdings') ||
        path.startsWith('/accounts')) {
      return 1;
    }
    if (path.startsWith('/markets')) return 2;
    if (path.startsWith('/review') ||
        path.startsWith('/stats') ||
        path.startsWith('/alerts')) {
      return 3;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final currentPath = GoRouterState.of(context).uri.path;
    final fallback = switch (currentPath) {
      _ when _rootTabPaths.contains(currentPath) => null,
      _ when _analysisPaths.contains(currentPath) => '/review',
      _ => '/portfolio',
    };
    final router = GoRouter.of(context);
    final matches = router.routerDelegate.currentConfiguration.matches;
    final shellMatch = matches.lastOrNull;
    final hasHistory =
        matches.length > 1 ||
        (shellMatch is ShellRouteMatch && shellMatch.matches.length > 1);
    return PopScope(
      canPop: fallback == null || hasHistory,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && fallback != null && !router.canPop()) {
          router.go(fallback);
        }
      },
      child: _shellBody(context),
    );
  }

  Widget _shellBody(BuildContext context) {
    if (!Responsive.isDesktop(context)) {
      return _PhoneShell(child: child);
    }
    return KeyShortcuts(
      onKeyDown: (key) {
        final i = switch (key) {
          LogicalKeyboardKey.digit1 => 0,
          LogicalKeyboardKey.digit2 => 1,
          LogicalKeyboardKey.digit3 => 2,
          LogicalKeyboardKey.digit4 => 3,
          LogicalKeyboardKey.digit5 => -2,
          LogicalKeyboardKey.digit6 => -2,
          _ => -1,
        };
        if (i >= 0) {
          _openDestination(context, _destinations[i].path);
        } else if (i == -2) {
          _openDestination(context, '/transactions');
        }
      },
      child: _DesktopShell(child: child),
    );
  }
}

class _PhoneShell extends StatelessWidget {
  const _PhoneShell({required this.child});

  final Widget child;

  void _selectTab(BuildContext context, int index) {
    final router = GoRouter.of(context);
    final path = ShellPage._destinations[index].path;
    if (router.state.uri.path == path) {
      final nav = Navigator.of(context);
      if (nav.canPop()) nav.popUntil((route) => route.isFirst);
      return;
    }
    router.go(path);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final path = GoRouterState.of(context).uri.path;
    final hideNavigation =
        ShellPage._secondaryPaths.contains(path) ||
        ShellPage._analysisPaths.contains(path);
    final selected = ShellPage._tabIndexForPath(path);

    return Scaffold(
      body: child,
      bottomNavigationBar: hideNavigation
          ? null
          : Container(
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(top: BorderSide(color: palette.borderSoft)),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: 58,
                  child: Row(
                    children: [
                      _PhoneNavItem(
                        icon: ShellPage._destinations[0].icon,
                        activeIcon: ShellPage._destinations[0].activeIcon,
                        label: ShellPage._destinations[0].label,
                        selected: selected == 0,
                        onTap: () => _selectTab(context, 0),
                      ),
                      _PhoneNavItem(
                        icon: ShellPage._destinations[1].icon,
                        activeIcon: ShellPage._destinations[1].activeIcon,
                        label: ShellPage._destinations[1].label,
                        selected: selected == 1,
                        onTap: () => _selectTab(context, 1),
                      ),
                      SizedBox(
                        width: 64,
                        child: Center(
                          child: Semantics(
                            button: true,
                            label: '记一笔',
                            child: Tooltip(
                              message: '记一笔',
                              child: Material(
                                color: palette.accent,
                                borderRadius: BorderRadius.circular(T.rCard),
                                child: _QuickRecordTapTarget(
                                  borderRadius: BorderRadius.circular(T.rCard),
                                  child: SizedBox(
                                    width: 40,
                                    height: 34,
                                    child: Icon(
                                      Icons.add,
                                      size: 22,
                                      color: palette.onAccent,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      _PhoneNavItem(
                        icon: ShellPage._destinations[2].icon,
                        activeIcon: ShellPage._destinations[2].activeIcon,
                        label: ShellPage._destinations[2].label,
                        selected: selected == 2,
                        onTap: () => _selectTab(context, 2),
                      ),
                      _PhoneNavItem(
                        icon: ShellPage._destinations[3].icon,
                        activeIcon: ShellPage._destinations[3].activeIcon,
                        label: ShellPage._destinations[3].label,
                        selected: selected == 3,
                        onTap: () => _selectTab(context, 3),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _PhoneNavItem extends StatelessWidget {
  const _PhoneNavItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = selected ? palette.accent : palette.text3;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(selected ? activeIcon : icon, size: 22, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Persistent desktop navigation with top `+ 记一笔` CTA and 4 primary tabs.
class _DesktopShell extends StatelessWidget {
  const _DesktopShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final path = GoRouterState.of(context).uri.path;
    final palette = context.palette;
    final isSecondary =
        path.startsWith('/transactions') || path.startsWith('/settings');
    final activeMainIdx = isSecondary ? -1 : ShellPage._tabIndexForPath(path);

    return Scaffold(
      body: Row(
        children: [
          if (!ShellPage._analysisPaths.contains(path))
            Container(
              width: MediaQuery.sizeOf(context).width < 1280 ? 184 : 196,
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(right: BorderSide(color: palette.borderSoft)),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 12, 16),
                      child: Row(
                        children: [
                          Image.asset(
                            'assets/branding/logo.png',
                            width: 28,
                            height: 28,
                            semanticLabel: 'Asset Tracker',
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Asset Tracker',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
                      child: SizedBox(
                        width: double.infinity,
                        child: _DesktopQuickRecordButton(),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        children: [
                          _groupLabel(context, '核心视图'),
                          for (final (index, d)
                              in ShellPage._destinations.indexed)
                            _SidebarItem(
                              icon: d.icon,
                              activeIcon: d.activeIcon,
                              label: d.label,
                              selected: activeMainIdx == index,
                              shortcut: '${index + 1}',
                              onTap: () =>
                                  ShellPage._openDestination(context, d.path),
                            ),
                          const SizedBox(height: 20),
                          _groupLabel(context, '记录与系统'),
                          _SidebarItem(
                            icon: Icons.receipt_long_outlined,
                            activeIcon: Icons.receipt_long,
                            label: '交易流水',
                            selected: path.startsWith('/transactions'),
                            shortcut: '6',
                            onTap: () => ShellPage._openDestination(
                              context,
                              '/transactions',
                            ),
                          ),
                          _SidebarItem(
                            icon: Icons.settings_outlined,
                            activeIcon: Icons.settings,
                            label: '设置',
                            selected: path.startsWith('/settings'),
                            onTap: () => ShellPage._openDestination(
                              context,
                              '/settings',
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: palette.borderSoft),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
                      child: Row(
                        children: [
                          Icon(
                            Icons.storage_outlined,
                            size: 15,
                            color: palette.text3,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '本地数据',
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.text2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _groupLabel(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
    child: Text(
      text,
      style: context.palette.label(size: 10, color: context.palette.text3),
    ),
  );
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.shortcut,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? shortcut;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = selected ? palette.text1 : palette.text2;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Semantics(
        selected: selected,
        child: Material(
          color: selected ? palette.surface2 : Colors.transparent,
          borderRadius: BorderRadius.circular(T.rInput),
          child: InkWell(
            borderRadius: BorderRadius.circular(T.rInput),
            onTap: onTap,
            overlayColor: Theme.of(context).textButtonTheme.style?.overlayColor,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (selected)
                  SizedBox(
                    width: 2,
                    height: 16,
                    child: ColoredBox(color: palette.accent),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        selected ? activeIcon : icon,
                        color: selected ? palette.accent : palette.text3,
                        size: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(
                            color: color,
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (shortcut != null)
                        ExcludeSemantics(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(color: palette.border),
                              borderRadius: BorderRadius.circular(T.rInput),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              child: Text(
                                shortcut!,
                                style: palette.mono(
                                  size: 10,
                                  color: palette.text3,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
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

class _QuickRecordTapTarget extends StatelessWidget {
  const _QuickRecordTapTarget({
    required this.borderRadius,
    required this.child,
  });

  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hasScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    if (!hasScope) {
      return InkWell(borderRadius: borderRadius, onTap: () {}, child: child);
    }
    return Consumer(
      builder: (context, ref, _) => InkWell(
        borderRadius: borderRadius,
        onTap: () => showQuickRecordSheet(context, ref),
        child: child,
      ),
    );
  }
}

class _DesktopQuickRecordButton extends StatelessWidget {
  const _DesktopQuickRecordButton();

  @override
  Widget build(BuildContext context) {
    final hasScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    if (!hasScope) {
      return FilledButton.icon(
        onPressed: () {},
        icon: const Icon(Icons.add, size: 17),
        label: const Text('记一笔'),
      );
    }
    return Consumer(
      builder: (context, ref, _) => FilledButton.icon(
        onPressed: () => showQuickRecordSheet(context, ref),
        icon: const Icon(Icons.add, size: 17),
        label: const Text('记一笔'),
      ),
    );
  }
}
