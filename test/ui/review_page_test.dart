import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/daily_earnings.dart';
import 'package:asset_tracker/domain/performance_metrics.dart';
import 'package:asset_tracker/domain/portfolio_calculator.dart';
import 'package:asset_tracker/domain/range_stats.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_page.dart'
    show summaryProvider;
import 'package:asset_tracker/ui/pages/review/review_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('短区间(<30天)不年化 XIRR 与夏普比率，完整区间正常计算并支持起始日截断', () {
    final calc = const PerformanceCalculator();
    final shortSnaps = [
      for (var i = 0; i < 10; i++)
        SnapshotRow(
          date: '2026-06-${(i + 1).toString().padLeft(2, '0')}',
          currency: 'CNY',
          totalValue: 100000 + i * 500,
          totalCost: 100000,
          liabilities: 0,
          createdAt: DateTime(2026, 6, i + 1),
        ),
    ];
    final shortPerf = calc.compute(shortSnaps, riskFreeRate: 0.01);
    expect(shortPerf.days, 10);
    expect(shortPerf.spanDays, 9);
    expect(shortPerf.twr, isNotNull);
    expect(shortPerf.xirr, isNull);
    expect(shortPerf.sharpeRatio, isNull);

    final fullSnaps = [
      SnapshotRow(
        date: '2025-05-01',
        currency: 'CNY',
        totalValue: 50000,
        totalCost: 50000,
        liabilities: 0,
        createdAt: DateTime(2025, 5, 1),
      ),
      for (var i = 0; i < 45; i++)
        SnapshotRow(
          date: DateTime(2026, 1, 1)
              .add(Duration(days: i))
              .toIso8601String()
              .substring(0, 10),
          currency: 'CNY',
          totalValue: 100000 + i * 200 + (i.isEven ? 150 : -80),
          totalCost: 100000,
          liabilities: 0,
          createdAt: DateTime(2026, 1, 1).add(Duration(days: i)),
        ),
    ];
    final filtered = const RangeStatsCalculator().filterForRange(
      fullSnaps,
      range: RangeOption.all,
      now: DateTime(2026, 2, 20),
      effectiveStartDate: '2026-01-01',
    );
    expect(filtered.length, 45);
    expect(filtered.first.date, '2026-01-01');
    final perf = calc.compute(filtered, riskFreeRate: 0.01);
    expect(perf.spanDays, 44);
    expect(perf.xirr, isNotNull);
    expect(perf.sharpeRatio, isNotNull);
  });

  testWidgets('复盘页联动趋势区间与统计起始日，展示合并绩效、内嵌日历与并列归因卡片', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final now = DateTime.now();
    final prevYear = DateTime(now.year - 1, 6, 1);
    final thisYearStart = '${now.year}-01-01';

    final snaps = [
      SnapshotRow(
        date: prevYear.toIso8601String().substring(0, 10),
        currency: 'CNY',
        totalValue: 20000,
        totalCost: 20000,
        liabilities: 0,
        createdAt: prevYear,
      ),
      for (var i = 0; i < 10; i++)
        SnapshotRow(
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
    ];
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

    // AppBar has no 收益日历 action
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

    // Default YTD excludes last year's snapshot (10 days, short window -> no annualization)
    expect(find.text('今年以来 · 10天'), findsOneWidget);
    expect(find.text('不足30天暂不年化'), findsNWidgets(2));

    // Switch trend range to 全部 -> Performance card syncs to 11 days and chart shows last year's start date
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('全部 · 11天'), findsOneWidget);
    expect(find.textContaining('(${snaps.first.date} ~'), findsOneWidget);

    // Open 口径设置 from the unified top scope bar and set 今年初 start date ->
    // even 全部 filters out last year (10 days), hides redundant 近1年/近3年
    // trend pills, and displays the shared scope bar above both cards.
    expect(find.text('近1年'), findsOneWidget);
    expect(find.text('近3年'), findsOneWidget);
    await tester.tap(find.text('口径设置'));
    await tester.pumpAndSettle();
    expect(find.text('复盘口径设置'), findsOneWidget);
    await tester.tap(find.text('今年初 ($thisYearStart)'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('复盘口径：$thisYearStart 起（趋势与绩效共用）'), findsOneWidget);
    expect(find.text('全部 · 10天'), findsOneWidget);
    expect(find.text('近1年'), findsNothing);
    expect(find.text('近3年'), findsNothing);
    expect(find.textContaining('(${snaps.first.date} ~'), findsNothing);
    expect(find.textContaining('(${snaps[1].date} ~'), findsOneWidget);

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

  testWidgets('复盘页在存在待重建历史标记时展示手动重建提示条', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        historySyncProvider.overrideWith((ref) => null),
        historyDirtyFlagProvider.overrideWith(
          (ref) => Stream.value(historyDirtySet),
        ),
        historyFullRebuildFlagProvider.overrideWith((ref) => Stream.value('0')),
        snapshotsProvider.overrideWith((ref) => Stream.value(const [])),
        dailyEarningsProvider.overrideWith((ref) => Future.value(const [])),
        summaryProvider.overrideWith(
          (ref) => const PortfolioSummary(
            totalAssets: 0,
            totalLiabilities: 0,
            totalCost: 0,
            todayChange: 0,
            todayChangePct: 0,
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
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('历史流水或持仓已变更，历史曲线与日历待手动同步'), findsOneWidget);
    expect(find.text('立即重建'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  test('visibleRangeOptions hides presets fully covered by effectiveStartDate', () {
    const calc = RangeStatsCalculator();
    final now = DateTime(2026, 12, 28);
    expect(
      calc.visibleRangeOptions(now: now, effectiveStartDate: null),
      RangeOption.values,
    );
    expect(
      calc.visibleRangeOptions(now: now, effectiveStartDate: '2026-01-01'),
      [
        RangeOption.month1,
        RangeOption.month3,
        RangeOption.ytd,
        RangeOption.all,
        RangeOption.custom,
      ],
    );
    expect(
      calc.visibleRangeOptions(now: now, effectiveStartDate: '2026-06-01'),
      [
        RangeOption.month1,
        RangeOption.month3,
        RangeOption.all,
        RangeOption.custom,
      ],
    );
  });
}
