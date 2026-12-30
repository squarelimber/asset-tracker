import 'dart:convert';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/passive_cashflow.dart';
import 'package:asset_tracker/domain/portfolio_calculator.dart';
import 'package:asset_tracker/domain/rebalance_calculator.dart';
import 'package:asset_tracker/domain/rule_engine.dart';
import 'package:asset_tracker/domain/target_allocation.dart';
import 'package:asset_tracker/services/market/kline_source.dart';
import 'package:asset_tracker/ui/components/kline_chart.dart';
import 'package:asset_tracker/ui/components/rebalance_calculator_sheet.dart';
import 'package:asset_tracker/ui/pages/accounts/account_detail_page.dart';
import 'package:asset_tracker/ui/pages/assets/quick_record_sheet.dart';
import 'package:asset_tracker/ui/pages/markets/kline_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Rebalance calculator domain', () {
    test('buy-only allocates new cash strictly to underweight categories', () {
      final plan = computeRebalancePlan(
        currentByCategory: const {
          AssetCategory.equity: 70000,
          AssetCategory.bond: 20000,
          AssetCategory.cash: 10000,
        },
        targetPctByCategory: const {
          AssetCategory.equity: 50,
          AssetCategory.bond: 30,
          AssetCategory.cash: 20,
        },
        newContribution: 10000,
        buyOnly: true,
      );

      expect(plan.postTotal, closeTo(110000, 1e-6));
      expect(plan.totalBuy, closeTo(10000, 1e-6));
      expect(plan.totalSell, closeTo(0, 1e-6));
      final byCat = {for (final a in plan.actions) a.category: a};
      // Equity is overweight (70k > 55k target), so 0 allocation.
      expect(byCat[AssetCategory.equity]!.suggestedDelta, closeTo(0, 1e-6));
      // Deficits: bond 33k - 20k = 13k, cash 22k - 10k = 12k (sum 25k).
      expect(
        byCat[AssetCategory.bond]!.suggestedDelta,
        closeTo(10000 * 13 / 25, 1e-4),
      );
      expect(
        byCat[AssetCategory.cash]!.suggestedDelta,
        closeTo(10000 * 12 / 25, 1e-4),
      );
    });

    test('full rebalance recommends buys and sells hitting exact targets', () {
      final plan = computeRebalancePlan(
        currentByCategory: const {
          AssetCategory.equity: 70000,
          AssetCategory.bond: 30000,
        },
        targetPctByCategory: const {
          AssetCategory.equity: 50,
          AssetCategory.bond: 50,
        },
        newContribution: 0,
        buyOnly: false,
      );
      final byCat = {for (final a in plan.actions) a.category: a};
      expect(byCat[AssetCategory.equity]!.suggestedDelta, closeTo(-20000, 1e-6));
      expect(byCat[AssetCategory.bond]!.suggestedDelta, closeTo(20000, 1e-6));
      expect(byCat[AssetCategory.equity]!.afterPct, closeTo(50, 1e-6));
      expect(byCat[AssetCategory.bond]!.afterPct, closeTo(50, 1e-6));
    });
  });

  group('Passive cashflow domain', () {
    test('aggregates dividends + non-operating yield calibrations and excludes operating cashflows', () {
      final now = DateTime(2026, 6, 15);
      final etf = HoldingRow(
        id: 1,
        accountId: 1,
        name: '红利ETF',
        assetType: AssetType.etf.storageName,
        marketSource: 'sina',
        symbol: 'sh510880',
        quantity: 1000,
        costPrice: 3,
        latestPrice: 3.1,
        currency: 'CNY',
        costRecorded: true,
        archived: false,
        createdAt: now,
        updatedAt: now,
      );
      final liquid = HoldingRow(
        id: 2,
        accountId: 1,
        name: '余额宝',
        assetType: AssetType.liquidWealth.storageName,
        marketSource: 'manual',
        quantity: 50000,
        costPrice: 49500,
        latestPrice: 1,
        currency: 'CNY',
        costRecorded: true,
        archived: false,
        createdAt: now,
        updatedAt: now,
      );
      final card = HoldingRow(
        id: 3,
        accountId: 1,
        name: '招行信用卡',
        assetType: AssetType.liability.storageName,
        marketSource: 'manual',
        quantity: 1000,
        costPrice: 1,
        latestPrice: 1,
        currency: 'CNY',
        costRecorded: true,
        archived: false,
        createdAt: now,
        updatedAt: now,
      );
      TransactionRow txn({
        required int id,
        required String type,
        required int holdingId,
        required double amount,
        double? quantity,
        required DateTime at,
        bool costMoved = false,
      }) => TransactionRow(
        id: id,
        accountId: 1,
        holdingId: holdingId,
        cashTargetId: holdingId,
        type: type,
        quantity: quantity,
        amount: amount,
        currency: 'CNY',
        occurredAt: at,
        costMoved: costMoved,
        internalMove: false,
        updatedAt: at,
      );

      final summary = computePassiveCashflow(
        transactions: [
          txn(id: 1, type: 'dividend', holdingId: 1, amount: 320, at: DateTime(2026, 5, 10)),
          // Non-operating yield calibration -> counts as interest!
          txn(id: 2, type: 'calibration', holdingId: 2, amount: 85.5, quantity: 85.5, at: DateTime(2026, 5, 20), costMoved: false),
          // Operating balance calibration -> excluded!
          txn(id: 3, type: 'calibration', holdingId: 2, amount: 5000, quantity: 5000, at: DateTime(2026, 5, 22), costMoved: true),
          // Opening/deposit `income` principal contribution -> excluded!
          txn(id: 6, type: 'income', holdingId: 2, amount: 100000, at: DateTime(2026, 5, 1)),
          // Liability calibration -> excluded!
          txn(id: 4, type: 'calibration', holdingId: 3, amount: 200, quantity: 200, at: DateTime(2026, 5, 23), costMoved: false),
          // Out-of-window dividend -> excluded!
          txn(id: 5, type: 'dividend', holdingId: 1, amount: 999, at: DateTime(2025, 12, 31)),
        ],
        holdingsById: {1: etf, 2: liquid, 3: card},
        cnyRates: const {'CNY': 1.0},
        fromDate: '2026-01-01',
        toDate: '2026-12-31',
      );

      expect(summary.dividendCny, closeTo(320, 1e-6));
      expect(summary.interestCny, closeTo(85.5, 1e-6));
      expect(summary.totalCny, closeTo(405.5, 1e-6));
      expect(summary.totalCount, 2);
      expect(summary.missingCurrencies, isEmpty);
      expect(summary.topSources.first.name, '红利ETF');
    });
  });

  group('PriceTargetEvaluator', () {
    test('fires on above/below target prices using canonical symbol matching', () {
      final now = DateTime(2026, 12, 30);
      final holding = HoldingRow(
        id: 7,
        accountId: 1,
        name: '沪深300ETF',
        assetType: AssetType.etf.storageName,
        marketSource: 'sina',
        symbol: '510300',
        quantity: 1000,
        costPrice: 3.8,
        latestPrice: 4.25,
        currency: 'CNY',
        costRecorded: true,
        archived: false,
        createdAt: now,
        updatedAt: now,
      );
      final ctx = RuleContext(
        summary: const PortfolioSummary(
          totalAssets: 4250,
          totalCost: 3800,
          totalLiabilities: 0,
          todayChange: 0,
          todayChangePct: 0,
          breakdown: [
            TypeBreakdown(
              type: AssetType.etf,
              marketValue: 4250,
              cost: 3800,
            ),
          ],
          categoryBreakdown: [
            CategoryBreakdown(
              category: AssetCategory.equity,
              marketValue: 4250,
              cost: 3800,
            ),
          ],
        ),
        holdings: [holding],
        priceCache: const {},
        cnyRates: const {'CNY': 1.0},
        now: now,
      );

      final aboveRule = AlertRuleRow(
        id: 1,
        name: '沪深300ETF 涨破 4.2',
        type: AlertRuleType.priceTarget.storageName,
        params: jsonEncode({
          'symbol': 'sh510300',
          'name': '沪深300ETF',
          'direction': 'above',
          'targetPrice': 4.2,
        }),
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      final belowRule = AlertRuleRow(
        id: 2,
        name: '沪深300ETF 跌破 4.0',
        type: AlertRuleType.priceTarget.storageName,
        params: jsonEncode({
          'symbol': 'sh510300',
          'name': '沪深300ETF',
          'direction': 'below',
          'targetPrice': 4.0,
        }),
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );

      final evaluator = ruleEvaluators[AlertRuleType.priceTarget]!;
      final aboveRes = evaluator.evaluate(aboveRule, ctx);
      expect(aboveRes, hasLength(1));
      expect(aboveRes.single.message, contains('涨破目标价 4.2'));
      expect(aboveRes.single.dedupPrefix, isNotNull);
      expect(evaluator.evaluate(belowRule, ctx), isEmpty);

      // Namespaced `quote:sina:...` cache key matches unheld watchlist symbols,
      // and stale `holdingId` from another symbol is ignored.
      final cacheCtx = RuleContext(
        summary: ctx.summary,
        holdings: [holding],
        priceCache: {
          'quote:sina:usAAPL': PriceCacheRow(
            symbol: 'quote:sina:usAAPL',
            name: '苹果',
            price: 215.0,
            currency: 'USD',
            source: 'sina',
            fetchedAt: now,
          ),
        },
        cnyRates: const {'CNY': 1.0},
        now: now,
      );
      final unheldRule = AlertRuleRow(
        id: 3,
        name: '苹果 涨破 210',
        type: AlertRuleType.priceTarget.storageName,
        params: jsonEncode({
          'symbol': 'usAAPL.OQ',
          'name': '苹果',
          'direction': 'above',
          'targetPrice': 210.0,
          'holdingId': 7, // stale holdingId pointing to sh510300
        }),
        enabled: true,
        createdAt: now,
        updatedAt: now,
      );
      final unheldRes = evaluator.evaluate(unheldRule, cacheCtx);
      expect(unheldRes, hasLength(1));
      expect(unheldRes.single.message, contains('苹果'));
      expect(unheldRes.single.message, contains('215'));
    });
  });

  testWidgets('AccountDetailPage shows hero metrics, sort pills, quick actions, and collapsible closed holdings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    final accId = await dao.createAccount(
      AccountsCompanion.insert(name: '招行主账户', type: 'bank'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '活期存款',
        assetType: 'bank_deposit',
        quantity: const Value(50000),
        costPrice: const Value(49500),
        costRecorded: const Value(true),
        latestPrice: const Value(1),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '沪深300ETF',
        assetType: 'etf',
        symbol: const Value('sh510300'),
        quantity: const Value(1000),
        costPrice: const Value(3.5),
        costRecorded: const Value(true),
        latestPrice: const Value(4.0),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '已清仓旧股',
        assetType: 'stock',
        quantity: const Value(0),
        costPrice: const Value(10),
        latestPrice: const Value(12),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          cnyRatesProvider.overrideWith((_) async => const {'CNY': 1.0}),
          historySyncProvider.overrideWith((_) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: AccountDetailPage(accountId: accId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('账户净值 (CNY)'), findsOneWidget);
    expect(find.text('新增持仓'), findsOneWidget);
    expect(find.text('校准余额'), findsOneWidget);
    expect(find.text('已清仓 / 已归档 (1)'), findsOneWidget);
    expect(find.text('已清仓旧股'), findsNothing);

    await tester.tap(find.text('已清仓 / 已归档 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('已清仓旧股'), findsOneWidget);

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('KlinePage passes costPrice line, shows 距成本, and saves quick price alert', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    final accId = await dao.createAccount(
      AccountsCompanion.insert(name: '华泰证券', type: 'broker'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '沪深300ETF',
        assetType: 'etf',
        marketSource: const Value('sina'),
        symbol: const Value('sh510300'),
        quantity: const Value(1000),
        costPrice: const Value(3.6),
        costRecorded: const Value(true),
        latestPrice: const Value(4.0),
      ),
    );
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'code': 0,
          'data': {
            'sh510300': {
              'day': [
                ['2026-12-28', '3.9', '3.95', '4.02', '3.85', '1000'],
                ['2026-12-29', '3.95', '4.00', '4.05', '3.90', '1200'],
              ],
            },
          },
        }),
        200,
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          hideAmountsProvider.overrideWith((_) => false),
          historySyncProvider.overrideWith((_) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: KlinePage(
            initialSymbol: 'sh510300',
            initialName: '沪深300ETF',
            source: KlineSource(client: client),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final chart = tester.widget<KlineChart>(find.byType(KlineChart));
    expect(chart.costPrice, closeTo(3.6, 1e-6));
    expect(find.textContaining('距成本 +11.11%'), findsOneWidget);

    await tester.tap(find.byTooltip('价格预警'));
    await tester.pumpAndSettle();
    expect(find.text('沪深300ETF · 价格预警'), findsOneWidget);
    await tester.tap(find.text('保存价格预警'));
    await tester.pumpAndSettle();

    final rules = await dao.getAlertRules();
    expect(rules, hasLength(1));
    expect(rules.single.type, AlertRuleType.priceTarget.storageName);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('QuickRecord buy/sell picker filters by search and supports quick repeat buy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    final accId = await dao.createAccount(
      AccountsCompanion.insert(name: '华泰证券', type: 'broker'),
    );
    final h1 = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '沪深300ETF',
        assetType: 'etf',
        symbol: const Value('sh510300'),
        quantity: const Value(1000),
        costPrice: const Value(3.5),
        latestPrice: const Value(4.0),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '纳指ETF',
        assetType: 'etf',
        symbol: const Value('sh513100'),
        quantity: const Value(500),
        costPrice: const Value(1.5),
        latestPrice: const Value(1.6),
      ),
    );
    await dao.createTransaction(
      TransactionsCompanion.insert(
        accountId: accId,
        holdingId: Value(h1),
        type: 'buy',
        quantity: const Value(250),
        price: const Value(4.0),
        amount: 1000,
        occurredAt: DateTime(2026, 12, 20),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          hideAmountsProvider.overrideWith((_) => false),
          cnyRatesProvider.overrideWith((_) async => const {'CNY': 1.0}),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showQuickRecordSheet(context, ref),
                child: const Text('打开记一笔'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('买入 / 卖出'));
    await tester.pumpAndSettle();

    expect(find.text('选择要记录买卖的标的'), findsOneWidget);
    expect(find.textContaining('复购'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '纳指');
    await tester.pumpAndSettle();
    expect(find.text('纳指ETF'), findsOneWidget);
    expect(find.text('沪深300ETF'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });

  testWidgets('RebalanceCalculatorSheet renders buy-only and full rebalance plans', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    final accId = await dao.createAccount(
      AccountsCompanion.insert(name: '主账户', type: 'general'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '股票A',
        assetType: 'stock',
        quantity: const Value(7000),
        costPrice: const Value(10),
        latestPrice: const Value(10),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accId,
        name: '债券B',
        assetType: 'bond',
        quantity: const Value(3000),
        costPrice: const Value(10),
        latestPrice: const Value(10),
      ),
    );
    await dao.setSetting(
      targetAllocationKey,
      encodeTargetAllocation(const {
        AssetCategory.equity: 50,
        AssetCategory.bond: 50,
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          hideAmountsProvider.overrideWith((_) => false),
          cnyRatesProvider.overrideWith((_) async => const {'CNY': 1.0}),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showRebalanceCalculatorSheet(context, ref),
                child: const Text('打开调仓试算'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开调仓试算'));
    await tester.pumpAndSettle();

    expect(find.text('品类调仓试算'), findsOneWidget);
    expect(find.text('维持不动'), findsWidgets);
    expect(find.textContaining('买入 ¥'), findsWidgets);

    await tester.tap(find.text('存量再平衡'));
    await tester.pumpAndSettle();
    expect(find.textContaining('卖出 ¥'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
    await db.close();
  });
}
