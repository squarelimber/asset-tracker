import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_trade_cost.dart';
import 'package:asset_tracker/domain/portfolio_calculator.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/ui/pages/accounts/account_detail_page.dart';
import 'package:asset_tracker/ui/pages/holdings/holding_detail_sheet.dart';
import 'package:asset_tracker/ui/pages/holdings/holdings_table.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('holdingTradeCostPrice', () {
    late AppDatabase db;
    late AssetDao dao;
    late TransactionService txService;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      dao = AssetDao(db);
      txService = TransactionService(dao);
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'recovers true trade cost when buys are funded from a profitable cash account while keeping portfolio cost conserved',
      () async {
        final accountId = await dao.createAccount(
          AccountsCompanion.insert(name: '证券账户', type: 'broker'),
        );
        // Cash account with 8% embedded unrealized gain (balance 50000, principal 46000).
        final cashId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accountId,
            name: '现金账户',
            assetType: AssetType.cash.storageName,
            quantity: const Value(50000),
            costPrice: const Value(46000),
            costRecorded: const Value(true),
            latestPrice: const Value(1),
          ),
        );
        final etfId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accountId,
            name: '黄金ETF',
            assetType: AssetType.etf.storageName,
            marketSource: Value(MarketSource.sina.storageName),
            symbol: const Value('sh518880'),
            quantity: const Value(0),
            costPrice: const Value(0),
            latestPrice: const Value(7.717),
          ),
        );

        // External buy at 8.986 x 4900 = 44031.40
        expect(
          (await txService.record(
            accountId: accountId,
            holdingId: etfId,
            type: TransactionType.buy,
            quantity: 4900,
            price: 8.986,
            amount: 44031.40,
            occurredAt: DateTime(2026, 9, 21),
          )).ok,
          isTrue,
        );
        // External buy at 8.528 x 1800 = 15350.40
        expect(
          (await txService.record(
            accountId: accountId,
            holdingId: etfId,
            type: TransactionType.buy,
            quantity: 1800,
            price: 8.528,
            amount: 15350.40,
            occurredAt: DateTime(2026, 10, 14),
          )).ok,
          isTrue,
        );
        // Buy from profitable cash account at 7.737 x 2600 = 20116.20
        expect(
          (await txService.record(
            accountId: accountId,
            holdingId: etfId,
            type: TransactionType.buy,
            quantity: 2600,
            price: 7.737,
            amount: 20116.20,
            cashSourceId: cashId,
            occurredAt: DateTime(2026, 11, 18),
          )).ok,
          isTrue,
        );

        final holdings = await dao.getHoldings();
        final txns = await dao.getTransactions();
        final etf = holdings.singleWhere((h) => h.id == etfId);

        // Portfolio total cost remains conserved: 46000 + 44031.40 + 15350.40.
        final summary = const PortfolioCalculator().compute(holdings);
        expect(summary.totalCost, closeTo(46000 + 44031.40 + 15350.40, 1e-6));

        // Ledger costPrice on ETF is depressed by transferred cash profit.
        expect(etf.costPrice, lessThan(8.40));

        // Single-product trade cost price matches true weighted trade cost (~8.5482).
        final tradeCost = holdingTradeCostPrice(etf, txns);
        expect(tradeCost, closeTo(79498.0 / 9300.0, 1e-6));
        expect(hasTransferredCostGap(etf, tradeCost), isTrue);
      },
    );

    test(
      'handles holdings with an unrecorded opening balance before a transferred-cost buy',
      () async {
        final accountId = await dao.createAccount(
          AccountsCompanion.insert(name: '证券账户', type: 'broker'),
        );
        final cashId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accountId,
            name: '现金账户',
            assetType: AssetType.cash.storageName,
            quantity: const Value(10000),
            costPrice: const Value(9000),
            costRecorded: const Value(true),
            latestPrice: const Value(1),
          ),
        );
        // Opening position: 1000 shares at 10.00 (no opening buy transaction).
        final etfId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accountId,
            name: '纳指ETF',
            assetType: AssetType.etf.storageName,
            quantity: const Value(1000),
            costPrice: const Value(10.0),
            costRecorded: const Value(true),
            latestPrice: const Value(11.0),
          ),
        );

        // Buy 500 more shares at 12.00 (amount 6000, moved principal 5400).
        expect(
          (await txService.record(
            accountId: accountId,
            holdingId: etfId,
            type: TransactionType.buy,
            quantity: 500,
            price: 12.0,
            amount: 6000.0,
            cashSourceId: cashId,
            occurredAt: DateTime(2026, 11, 3),
          )).ok,
          isTrue,
        );

        final etf = (await dao.getHolding(etfId))!;
        final txns = await dao.getTransactions();

        // Ledger cost: (10000 + 5400) / 1500 = 10.266667
        expect(etf.costPrice, closeTo(15400 / 1500, 1e-6));
        // True trade cost: (10000 + 6000) / 1500 = 10.666667
        expect(holdingTradeCostPrice(etf, txns), closeTo(16000 / 1500, 1e-6));
      },
    );

    test(
      'isolates the current cycle after full sell-out and handles splits/dividends',
      () async {
        final accountId = await dao.createAccount(
          AccountsCompanion.insert(name: '证券账户', type: 'broker'),
        );
        final cashId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accountId,
            name: '现金账户',
            assetType: AssetType.cash.storageName,
            quantity: const Value(20000),
            costPrice: const Value(18000),
            costRecorded: const Value(true),
            latestPrice: const Value(1),
          ),
        );
        final stockId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accountId,
            name: '测试股票',
            assetType: AssetType.stock.storageName,
            quantity: const Value(0),
            costPrice: const Value(0),
            latestPrice: const Value(12),
          ),
        );

        // Cycle 1: buy 100 @ 10 from cash, then sell all 100 @ 12.
        await txService.record(
          accountId: accountId,
          holdingId: stockId,
          type: TransactionType.buy,
          quantity: 100,
          price: 10,
          amount: 1000,
          cashSourceId: cashId,
          occurredAt: DateTime(2026, 1, 2),
        );
        await txService.record(
          accountId: accountId,
          holdingId: stockId,
          type: TransactionType.sell,
          quantity: 100,
          price: 12,
          amount: 1200,
          cashTargetId: cashId,
          occurredAt: DateTime(2026, 2, 2),
        );
        // Cycle 2: buy 200 @ 15 = 3000 from cash (which now has profit),
        // receive 100 dividend (reduces unit cost by 0.5 -> 14.5),
        // then 2:1 split (unit cost -> 7.25).
        await txService.record(
          accountId: accountId,
          holdingId: stockId,
          type: TransactionType.buy,
          quantity: 200,
          price: 15,
          amount: 3000,
          cashSourceId: cashId,
          occurredAt: DateTime(2026, 3, 2),
        );
        await txService.record(
          accountId: accountId,
          holdingId: stockId,
          type: TransactionType.dividend,
          amount: 100,
          cashTargetId: cashId,
          occurredAt: DateTime(2026, 4, 2),
        );
        await txService.record(
          accountId: accountId,
          holdingId: stockId,
          type: TransactionType.split,
          amount: 2,
          occurredAt: DateTime(2026, 5, 2),
        );

        final stock = (await dao.getHolding(stockId))!;
        final txns = await dao.getTransactions();

        expect(stock.quantity, closeTo(400, 1e-6));
        expect(stock.costPrice, lessThan(7.0));
        expect(holdingTradeCostPrice(stock, txns), closeTo(7.25, 1e-6));
      },
    );

    test(
      'preserves stored costPrice when no buy had transferred-cost gap',
      () async {
        final accountId = await dao.createAccount(
          AccountsCompanion.insert(name: '账户', type: 'broker'),
        );
        final stockId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accountId,
            name: '手动成本股票',
            assetType: AssetType.stock.storageName,
            quantity: const Value(100),
            costPrice: const Value(9.5),
            costRecorded: const Value(true),
            latestPrice: const Value(10),
          ),
        );
        final stock = (await dao.getHolding(stockId))!;
        expect(holdingTradeCostPrice(stock, const []), 9.5);
      },
    );
  });

  testWidgets(
    'HoldingsTable, HoldingDetailSheet, and AccountDetailPage display single-product trade cost and profit',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final dao = AssetDao(db);
      final txService = TransactionService(dao);
      addTearDown(db.close);

      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '证券账户', type: 'broker'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '现金账户',
          assetType: AssetType.cash.storageName,
          quantity: const Value(20000),
          costPrice: const Value(18000),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
        ),
      );
      final etfId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '黄金ETF',
          assetType: AssetType.etf.storageName,
          marketSource: Value(MarketSource.sina.storageName),
          symbol: const Value('sh518880'),
          quantity: const Value(0),
          costPrice: const Value(0),
          latestPrice: const Value(8.0),
        ),
      );
      await txService.record(
        accountId: accountId,
        holdingId: etfId,
        type: TransactionType.buy,
        quantity: 1000,
        price: 8.55,
        amount: 8550,
        cashSourceId: cashId,
        occurredAt: DateTime(2026, 11, 18),
      );
      final etf = (await dao.getHolding(etfId))!;
      // Ledger transferred cost is 8.55 * 0.9 = 7.695 (profit would look +305);
      // true trade cost is 8.55 (real holding profit is -550).
      expect(etf.costPrice, closeTo(7.695, 1e-6));

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            hideAmountsProvider.overrideWith((ref) => false),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    height: 120,
                    child: HoldingsTable(
                      section: HoldingSection.assets,
                      rows: [etf],
                      onHoldingTap: (_) {},
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: HoldingDetailSheet(holding: etf),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trade cost price (8.55) and true profit (¥-550.00) shown, not 7.695 / +¥305.00.
      expect(find.text('8.55'), findsAtLeastNWidgets(2));
      expect(find.textContaining('¥-550.00'), findsOneWidget);
      // Detail sheet also discloses the portfolio-conserved transferred cost.
      expect(find.text('组合结转成本'), findsOneWidget);
      expect(find.text('7.695'), findsOneWidget);

      // AccountDetailPage uses the same single-product trade profit (¥-550.00).
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            hideAmountsProvider.overrideWith((ref) => false),
          ],
          child: MaterialApp(home: AccountDetailPage(accountId: accountId)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('¥-550.00'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
