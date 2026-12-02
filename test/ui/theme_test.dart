import 'package:asset_tracker/app/app.dart';
import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/router.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/ui_prefs.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/ui/components/app_bar_actions.dart';
import 'package:asset_tracker/ui/components/delta_text.dart';
import 'package:asset_tracker/ui/components/terminal_card.dart';
import 'package:asset_tracker/ui/pages/settings/settings_page.dart';
import 'package:asset_tracker/ui/shell/shell_page.dart';
import 'package:asset_tracker/ui/tokens.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  test('dark theme uses terminal tokens', () {
    final t = AppTheme.dark();
    expect(t.scaffoldBackgroundColor, const Color(0xFF131517));
    expect(t.appBarTheme.backgroundColor, const Color(0xFF1B1E22));
    expect(t.colorScheme.primary, const Color(0xFFD5B276));
    expect(t.cardTheme.color, const Color(0xFF1B1E22));
  });

  test('high-contrast preset separates panels and uses a distinct accent', () {
    final theme = AppTheme.dark(AppColorPreset.highContrast);
    final palette = theme.extension<AppPalette>()!;
    expect(theme.scaffoldBackgroundColor, palette.bg);
    expect(theme.appBarTheme.backgroundColor, palette.surface);
    expect(theme.colorScheme.primary, palette.accent);
    final separation =
        palette.surface.computeLuminance() - palette.bg.computeLuminance();
    final graphite = AppPalette.graphite;
    expect(
      separation,
      greaterThan(
        graphite.surface.computeLuminance() - graphite.bg.computeLuminance(),
      ),
    );
  });

  test(
    'light theme provides readable text and profit colors on its panels',
    () {
      final theme = AppTheme.forPreset(AppColorPreset.light);
      final palette = theme.extension<AppPalette>()!;
      expect(theme.brightness, Brightness.light);
      expect(theme.colorScheme.onPrimary, Colors.white);

      for (final canvas in [palette.bg, palette.surface, palette.surface2]) {
        for (final ink in [
          palette.text1,
          palette.text2,
          palette.text3,
          palette.up,
          palette.down,
          palette.warning,
        ]) {
          final contrast =
              (canvas.computeLuminance() + 0.05) /
              (ink.computeLuminance() + 0.05);
          expect(contrast, greaterThanOrEqualTo(4.5));
        }
      }
    },
  );

  for (final preset in [AppColorPreset.highContrast, AppColorPreset.light]) {
    testWidgets(
      'changing to ${preset.label} recolors the app and saves the choice',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final router = GoRouter(
          initialLocation: '/settings',
          routes: [
            GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
            GoRoute(
              path: '/portfolio',
              builder: (_, _) => const Scaffold(
                body: TerminalCard(
                  child: Column(
                    children: [
                      Text('配色测试页面'),
                      DeltaText(value: 1, text: '正收益'),
                      DeltaText(value: -1, text: '负收益'),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              routerProvider.overrideWithValue(router),
            ],
            child: const AssetTrackerApp(),
          ),
        );
        await tester.pumpAndSettle();
        final row = find.text('配色方案');
        await tester.scrollUntilVisible(row, 160);
        expect(find.text('石墨灰'), findsOneWidget);
        await tester.tap(row);
        await tester.pumpAndSettle();
        await tester.tap(find.text(preset.label));
        await tester.pumpAndSettle();
        expect(find.text(preset.label), findsOneWidget);
        expect(
          await AssetDao(db).getSetting(appColorPresetKey),
          preset.storageKey,
        );

        router.go('/portfolio');
        await tester.pumpAndSettle();
        final page = tester.element(find.text('配色测试页面'));
        final palette = AppPalette.forPreset(preset);
        expect(Theme.of(page).scaffoldBackgroundColor, palette.bg);
        expect(Theme.of(page).colorScheme.primary, palette.accent);
        expect(Theme.of(page).brightness, palette.brightness);
        expect(tester.widget<Text>(find.text('正收益')).style?.color, palette.up);
        expect(
          tester.widget<Text>(find.text('负收益')).style?.color,
          palette.down,
        );
        final card = find.descendant(
          of: find.byType(TerminalCard),
          matching: find.byType(Material),
        );
        expect(tester.widget<Material>(card).color, palette.surface);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  }

  Future<void> pumpShell(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final router = GoRouter(
      initialLocation: '/portfolio',
      routes: [
        ShellRoute(
          builder: (context, state, child) => ShellPage(child: child),
          routes: [
            GoRoute(
              path: '/portfolio',
              builder: (_, _) => const Scaffold(body: Text('组合')),
            ),
            GoRoute(
              path: '/holdings',
              builder: (_, _) => const Scaffold(body: Text('持仓')),
            ),
            GoRoute(
              path: '/accounts',
              builder: (_, _) => const Scaffold(body: Text('账户')),
            ),
            GoRoute(
              path: '/markets',
              builder: (_, _) => const Scaffold(body: Text('行情')),
            ),
            GoRoute(
              path: '/stats',
              builder: (_, _) => const Scaffold(body: Text('统计')),
            ),
            GoRoute(
              path: '/alerts',
              builder: (_, _) => const Scaffold(body: Text('提醒')),
            ),
            GoRoute(
              path: '/settings',
              builder: (_, _) => const Scaffold(body: Text('设置')),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp.router(routerConfig: router, theme: AppTheme.dark()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('phone shell shows 5 bottom destinations', (tester) async {
    await pumpShell(tester, const Size(360, 640));
    expect(find.byType(NavigationBar), findsOneWidget);
    for (final name in ['总览', '持仓', '账户', '行情', '统计']) {
      expect(find.text(name), findsWidgets, reason: 'missing $name');
    }
  });

  testWidgets('desktop sidebar exposes primary and secondary destinations', (
    tester,
  ) async {
    await pumpShell(tester, const Size(1400, 900));
    expect(find.byType(NavigationBar), findsNothing);
    for (final label in ['交易流水', '提醒', '设置']) {
      expect(find.text(label), findsWidgets);
    }
    for (final name in ['总览', '持仓', '账户', '行情', '统计']) {
      expect(find.text(name), findsWidgets, reason: 'missing $name');
    }
  });

  testWidgets('app bar actions show bell and gear', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          alertEventsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TerminalAppBarActions(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
  });
}
