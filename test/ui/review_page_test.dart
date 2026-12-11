import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/daily_earnings.dart';
import 'package:asset_tracker/domain/portfolio_calculator.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_page.dart'
    show summaryProvider;
import 'package:asset_tracker/ui/pages/review/review_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('复盘页展示合并组合绩效、内嵌收益日历与并列归因卡片，无旧统计报表与右上角日历', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final now = DateTime.now();
    final snaps = List.generate(
      10,
      (i) => SnapshotRow(
        date: now
            .subtract(Duration(days: 9 - i))
            .toIso8601String()
            .substring(0, 10),
        currency: 'CNY',
        totalValue: 100000 + i * 1000,
        totalCost: 100000,
        liabilities: 0,
        createdAt: now,
      ),
    );
    final earnings = [
      DailyEarning(
        date: now.toIso8601String().substring(0, 10),
        profit: 1000,
        totalValue: 109000,
        totalCost: 100000,
        liabilities: 0,
      ),
    ];

    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        historySyncProvider.overrideWith((ref) => null),
        snapshotsProvider.overrideWith((ref) => Stream.value(snaps)),
        dailyEarningsProvider.overrideWith((ref) => Future.value(earnings)),
        summaryProvider.overrideWith(
          (ref) => const PortfolioSummary(
            totalAssets: 109000,
            totalLiabilities: 0,
            totalCost: 100000,
            todayChange: 1000,
            todayChangePct: 0.01,
            breakdown: [],
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.dark(), home: const ReviewPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // AppBar has no 收益日历 action, only settings
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('收益日历'),
      ),
      findsNothing,
    );
    expect(find.text('净值趋势'), findsOneWidget);
    expect(find.text('组合绩效'), findsOneWidget);
    expect(find.text('估算夏普比率'), findsNothing);
    expect(find.text('交易统计报表'), findsNothing);
    expect(find.text('收益日历'), findsOneWidget);

    // Scroll down to verify side-by-side attribution cards
    await tester.scrollUntilVisible(find.text('分类收益'), 250);
    await tester.pump();
    expect(find.text('分类收益'), findsOneWidget);
    expect(find.text('标的收益'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Switch to 账户健康度 tab and verify no overflow
    await tester.tap(find.text('账户健康度'));
    await tester.pumpAndSettle();
    expect(find.text('账户健康度体检'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
