import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/instrument_registry.dart';
import 'package:asset_tracker/domain/tracking_series.dart';
import 'package:asset_tracker/ui/components/tracking_charts.dart';
import 'package:asset_tracker/ui/pages/accounts/account_detail_page.dart';
import 'package:asset_tracker/ui/pages/assets/instrument_detail_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

SnapshotRow _snap(String date, List<DayHoldingValue> values) {
  final assets = values
      .where((v) => !v.liability)
      .fold(0.0, (s, v) => s + v.value);
  final cost = values
      .where((v) => !v.liability)
      .fold(0.0, (s, v) => s + v.cost);
  final debt = values
      .where((v) => v.liability)
      .fold(0.0, (s, v) => s + v.value);
  final realized = values.fold(0.0, (s, v) => s + v.realizedProfit);
  final adj = values.fold(0.0, (s, v) => s + v.profitAdjustment);
  return SnapshotRow(
    date: date,
    currency: 'CNY',
    totalValue: assets - debt,
    totalCost: cost,
    liabilities: debt,
    realizedProfit: realized == 0 ? null : realized,
    profitAdjustment: adj == 0 ? null : adj,
    holdingValues: encodeHoldingValues(values),
    createdAt: DateTime.parse(date),
  );
}

void main() {
  group('tracking_series domain', () {
    test(
      'computes flow-adjusted daily & cumulative profit without deposit distortion',
      () {
        final snaps = [
          _snap('2026-10-01', [
            const DayHoldingValue(
              holdingId: 1,
              name: '黄金ETF',
              type: AssetType.etf,
              value: 10000,
              cost: 10000,
              liability: false,
            ),
          ]),
          // User buys +5000 more (cost +5000, value +5000) AND price rises +200.
          _snap('2026-10-02', [
            const DayHoldingValue(
              holdingId: 1,
              name: '黄金ETF',
              type: AssetType.etf,
              value: 15200,
              cost: 15000,
              liability: false,
            ),
          ]),
          // Price drops -100, plus a liability enters the same account.
          _snap('2026-11-05', [
            const DayHoldingValue(
              holdingId: 1,
              name: '黄金ETF',
              type: AssetType.etf,
              value: 15100,
              cost: 15000,
              liability: false,
            ),
            const DayHoldingValue(
              holdingId: 2,
              name: '招行信用卡',
              type: AssetType.liability,
              value: 2000,
              cost: 2000,
              liability: true,
            ),
          ]),
        ];

        final series = buildHoldingSetTrackingSeries(
          snapshots: snaps,
          holdingIds: const {1, 2},
        );
        expect(series, hasLength(3));
        expect(series[0].dailyProfit, 0);
        expect(series[0].cumulativeProfit, 0);
        expect(series[1].dailyProfit, closeTo(200, 1e-6));
        expect(series[1].cumulativeProfit, closeTo(200, 1e-6));
        // Liability reduces netWorth by 2000 but does not alter investment profit.
        expect(series[2].netWorth, closeTo(13100, 1e-6));
        expect(series[2].dailyProfit, closeTo(-100, 1e-6));
        expect(series[2].cumulativeProfit, closeTo(100, 1e-6));

        // Monthly bars split October (+200) and November (-100) cleanly.
        final bars = buildMonthlyProfitBars(series, 2026);
        expect(bars, hasLength(12));
        expect(bars[9].profit, closeTo(200, 1e-6)); // Oct
        expect(bars[9].days, 2);
        expect(bars[10].profit, closeTo(-100, 1e-6)); // Nov
        expect(bars[10].days, 1);
        expect(bars[0].days, 0); // Jan empty
        expect(trackingAvailableYears(series), [2026]);
      },
    );

    test('uses delta of cumulative realizedProfit and profitAdjustment', () {
      final snaps = [
        _snap('2026-11-01', [
          const DayHoldingValue(
            holdingId: 1,
            name: '基金A',
            type: AssetType.mutualFund,
            value: 1000,
            cost: 1000,
            liability: false,
            realizedProfit: 50,
            profitAdjustment: 10,
          ),
        ]),
        // Same cumulative realizedProfit & profitAdjustment on day 2: delta = 0.
        _snap('2026-11-02', [
          const DayHoldingValue(
            holdingId: 1,
            name: '基金A',
            type: AssetType.mutualFund,
            value: 1030,
            cost: 1000,
            liability: false,
            realizedProfit: 50,
            profitAdjustment: 10,
          ),
        ]),
      ];

      final series = buildHoldingSetTrackingSeries(
        snapshots: snaps,
        holdingIds: const {1},
      );
      expect(series[1].dailyProfit, closeTo(30, 1e-6));
      expect(series[1].cumulativeProfit, closeTo(30, 1e-6));
    });

    test('sliceTrackingSeries re-bases cumulative profit to zero', () {
      final snaps = [
        _snap('2026-08-01', [
          const DayHoldingValue(
            holdingId: 1,
            name: '沪深300',
            type: AssetType.etf,
            value: 10000,
            cost: 10000,
            liability: false,
          ),
        ]),
        _snap('2026-10-01', [
          const DayHoldingValue(
            holdingId: 1,
            name: '沪深300',
            type: AssetType.etf,
            value: 10500,
            cost: 10000,
            liability: false,
          ),
        ]),
        _snap('2026-10-15', [
          const DayHoldingValue(
            holdingId: 1,
            name: '沪深300',
            type: AssetType.etf,
            value: 10800,
            cost: 10000,
            liability: false,
          ),
        ]),
      ];
      final full = buildHoldingSetTrackingSeries(
        snapshots: snaps,
        holdingIds: const {1},
      );
      final sliced = sliceTrackingSeries(full, TrackingRange.m1);
      expect(sliced.map((p) => p.date), ['2026-10-01', '2026-10-15']);
      expect(sliced.first.cumulativeProfit, 0);
      expect(sliced.last.cumulativeProfit, closeTo(300, 1e-6));
    });
  });

  group('tracking UI widgets', () {
    testWidgets(
      'InstrumentDetailPage renders tracking curve, value/cost toggle, and monthly bars',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final now = DateTime(2026, 11, 15);
        final account = AccountRow(
          id: 1,
          name: '华泰证券',
          type: 'general',
          currency: 'CNY',
          createdAt: now,
          updatedAt: now,
        );
        final holding = HoldingRow(
          id: 1,
          accountId: 1,
          name: '黄金ETF',
          assetType: 'etf',
          marketSource: 'sina',
          symbol: 'sh518880',
          quantity: 1000,
          costPrice: 5.0,
          latestPrice: 5.5,
          currency: 'CNY',
          archived: false,
          costRecorded: true,
          createdAt: now,
          updatedAt: now,
        );
        final snaps = [
          _snap('2026-10-10', [
            const DayHoldingValue(
              holdingId: 1,
              name: '黄金ETF',
              type: AssetType.etf,
              value: 5000,
              cost: 5000,
              liability: false,
            ),
          ]),
          _snap('2026-11-10', [
            const DayHoldingValue(
              holdingId: 1,
              name: '黄金ETF',
              type: AssetType.etf,
              value: 5500,
              cost: 5000,
              liability: false,
            ),
          ]),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountsProvider.overrideWith((ref) => Stream.value([account])),
              holdingsProvider.overrideWith((ref) => Stream.value([holding])),
              snapshotsProvider.overrideWith((ref) => Stream.value(snaps)),
              transactionsProvider.overrideWith((ref) => Stream.value(const [])),
              cnyRatesProvider.overrideWith((ref) async => const {}),
              hideAmountsProvider.overrideWith((ref) => false),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: InstrumentDetailPage(
                instrumentKey: instrumentKeyForHolding(holding),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('持仓跟踪'), findsOneWidget);
        expect(find.byType(TrackingCurveChart), findsOneWidget);
        expect(find.text('切换市值/成本'), findsOneWidget);

        await tester.tap(find.text('切换市值/成本'));
        await tester.pumpAndSettle();
        expect(find.text('切换累计收益'), findsOneWidget);

        await tester.tap(find.text('月度盈亏'));
        await tester.pumpAndSettle();
        expect(find.byType(MonthlyProfitBarChart), findsOneWidget);
        expect(find.text('2026年11月'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AccountDetailPage renders net worth & PnL tracking curve and opens InstrumentDetailPage',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final now = DateTime(2026, 11, 15);
        final account = AccountRow(
          id: 1,
          name: '招商银行',
          type: 'general',
          currency: 'CNY',
          createdAt: now,
          updatedAt: now,
        );
        final holding = HoldingRow(
          id: 1,
          accountId: 1,
          name: '朝朝宝',
          assetType: 'liquid_wealth',
          marketSource: 'manual',
          quantity: 50500,
          costPrice: 50000,
          latestPrice: 1,
          currency: 'CNY',
          archived: false,
          costRecorded: true,
          createdAt: now,
          updatedAt: now,
        );
        final snaps = [
          _snap('2026-10-15', [
            const DayHoldingValue(
              holdingId: 1,
              name: '朝朝宝',
              type: AssetType.liquidWealth,
              value: 50000,
              cost: 50000,
              liability: false,
            ),
          ]),
          _snap('2026-11-15', [
            const DayHoldingValue(
              holdingId: 1,
              name: '朝朝宝',
              type: AssetType.liquidWealth,
              value: 50500,
              cost: 50000,
              liability: false,
            ),
          ]),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              historySyncProvider.overrideWith((ref) => null),
              accountProvider(1).overrideWith((ref) async => account),
              accountsProvider.overrideWith((ref) => Stream.value([account])),
              holdingsProvider.overrideWith((ref) => Stream.value([holding])),
              holdingsByAccountProvider(1).overrideWith(
                (ref) => Stream.value([holding]),
              ),
              transactionsByAccountProvider(1).overrideWith(
                (ref) => Stream.value(const []),
              ),
              transactionsProvider.overrideWith((ref) => Stream.value(const [])),
              snapshotsProvider.overrideWith((ref) => Stream.value(snaps)),
              cnyRatesProvider.overrideWith((ref) async => const {}),
              hideAmountsProvider.overrideWith((ref) => false),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const AccountDetailPage(accountId: 1),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('账户跟踪曲线'), findsOneWidget);
        expect(find.byType(TrackingCurveChart), findsOneWidget);

        await tester.tap(find.text('累计收益'));
        await tester.pumpAndSettle();
        expect(find.textContaining('区间收益'), findsOneWidget);

        await tester.ensureVisible(find.text('朝朝宝'));
        await tester.tap(find.text('朝朝宝'));
        await tester.pumpAndSettle();
        expect(find.byType(InstrumentDetailPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
