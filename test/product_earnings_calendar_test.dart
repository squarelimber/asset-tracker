import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/earnings_breakdown.dart';
import 'package:asset_tracker/domain/product_monthly_earnings.dart';
import 'package:asset_tracker/ui/components/sparkline.dart';
import 'package:asset_tracker/ui/pages/assets/instrument_detail_page.dart';
import 'package:asset_tracker/ui/pages/calendar/product_earnings_calendar_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

ProductEarnings _product(
  String name,
  List<double> monthlyProfits,
  int year, {
  bool closed = false,
  List<int> holdingIds = const [],
}) {
  final daily = <({String date, double value, double cost})>[];
  var value = 10000.0;
  for (var m = 1; m <= 12; m++) {
    final mm = m.toString().padLeft(2, '0');
    daily.add((date: '$year-$mm-01', value: value, cost: 10000));
    value += monthlyProfits[m - 1];
    daily.add((date: '$year-$mm-15', value: value, cost: 10000));
  }
  return ProductEarnings(
    name: name,
    type: AssetType.mutualFund,
    closed: closed,
    holdingIds: holdingIds,
    daily: daily,
  );
}

Future<void> _pump(
  WidgetTester tester,
  List<ProductEarnings> products, {
  int year = 2025,
  List<EarningsAttributionIssue> issues = const [],
  List<HoldingRow> holdings = const [],
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final nowYear = DateTime.now().year;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        hideAmountsProvider.overrideWith((ref) => false),
        alertEventsProvider.overrideWith((ref) => Stream.value(<AlertEventRow>[])),
        holdingsProvider.overrideWith((ref) => Stream.value(holdings)),
        if (nowYear != year)
          productEarningsReportProvider(
            nowYear,
          ).overrideWith((ref) => const ProductEarningsReport([])),
        productEarningsReportProvider(year).overrideWith(
          (ref) => ProductEarningsReport(products, issues: issues),
        ),
      ],
      child: const MaterialApp(home: ProductEarningsCalendarPage()),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'affected months show verification banner and repair actions',
    (tester) async {
      final year = DateTime.now().year;
      final date = '$year-01-15';
      await _pump(
        tester,
        [_product('用例产品', List.filled(12, 100), year)],
        year: year,
        issues: [
          EarningsAttributionIssue(
            date: date,
            message: '缺少快照详细数据',
            canRebuild: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('用例产品'), findsWidgets);
      final banner = find.text('1 个月待核对 · 汇总仅计已核对月份');
      expect(banner, findsOneWidget);
      await tester.tap(banner);
      await tester.pumpAndSettle();
      expect(find.text('受影响：$date'), findsOneWidget);
      expect(find.text('重建快照'), findsOneWidget);
    },
  );

  testWidgets('privacy masks leaderboard profit amounts in year and month views', (
    tester,
  ) async {
    final year = DateTime.now().year;
    await _pump(
      tester,
      [_product('产品甲', List.filled(12, 100), year)],
      year: year,
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ProductEarningsCalendarPage)),
    );
    expect(find.text(Formats.signedAmount(1200)), findsOneWidget);

    container.read(hideAmountsProvider.notifier).state = true;
    await tester.pump();
    expect(find.text(Formats.signedAmount(1200)), findsNothing);
    expect(find.text('****'), findsWidgets);

    await tester.tap(find.text('按月'));
    await tester.pumpAndSettle();
    expect(find.text('****'), findsWidgets);

    container.read(hideAmountsProvider.notifier).state = false;
    await tester.pump();
    expect(find.text(Formats.signedAmount(100)), findsOneWidget);
  });

  testWidgets(
    'leaderboard ranks winners vs losers, filters held, and shows sparklines',
    (tester) async {
      final year = DateTime.now().year;
      await _pump(
        tester,
        [
          _product('赢家基金', [500, 300, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], year),
          _product(
            '回撤标的',
            [-400, -100, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            year,
            closed: true,
          ),
          _product('稳健理财', [50, 50, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], year),
        ],
        year: year,
      );
      await tester.pumpAndSettle();

      // Default red list (descending): 赢家基金 > 稳健理财 > 回撤标的
      expect(find.byType(Sparkline), findsNWidgets(3));
      expect(
        tester.getTopLeft(find.text('赢家基金').last).dy,
        lessThan(tester.getTopLeft(find.text('回撤标的').last).dy),
      );

      // Flip to black list (ascending): 回撤标的 on top
      await tester.tap(find.text('红榜'));
      await tester.pumpAndSettle();
      expect(find.text('黑榜'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('回撤标的').last).dy,
        lessThan(tester.getTopLeft(find.text('赢家基金').last).dy),
      );

      // Filter to held only hides closed product
      await tester.tap(find.text('在持'));
      await tester.pumpAndSettle();
      expect(find.text('回撤标的'), findsNothing);
      expect(find.text('赢家基金'), findsWidgets);
    },
  );

  testWidgets('tapping a ranked product opens InstrumentDetailPage directly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '券商账户', type: 'general'),
    );
    final holdingId = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '沪深300ETF',
        assetType: 'etf',
        symbol: const Value('sh510300'),
        quantity: const Value(1000),
        costPrice: const Value(4.0),
        latestPrice: const Value(4.5),
      ),
    );
    final year = DateTime.now().year;
    final holdings = await dao.getHoldings();
    final accounts = await dao.getAccounts();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          accountsProvider.overrideWith((ref) => Stream.value(accounts)),
          holdingsProvider.overrideWith((ref) => Stream.value(holdings)),
          snapshotsProvider.overrideWith((ref) => Stream.value(const [])),
          transactionsProvider.overrideWith((ref) => Stream.value(const [])),
          cnyRatesProvider.overrideWith((ref) async => const {}),
          hideAmountsProvider.overrideWith((ref) => false),
          productEarningsReportProvider(year).overrideWith(
            (ref) => ProductEarningsReport([
              _product(
                '沪深300ETF',
                List.filled(12, 100),
                year,
                holdingIds: [holdingId],
              ),
            ]),
          ),
        ],
        child: const MaterialApp(home: ProductEarningsCalendarPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('沪深300ETF').last);
    await tester.pumpAndSettle();

    expect(find.byType(InstrumentDetailPage), findsOneWidget);
    expect(find.text('持仓跟踪'), findsOneWidget);
    expect(find.text('收益曲线'), findsOneWidget);
    expect(find.text('月度盈亏'), findsOneWidget);
  });
}
