import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_trade_cost.dart';
import 'package:asset_tracker/domain/portfolio_calculator.dart';
import 'package:asset_tracker/services/csv_export.dart';
import 'package:asset_tracker/services/snapshot_service.dart';
import 'package:asset_tracker/ui/pages/assets/assets_page.dart';
import 'package:asset_tracker/ui/pages/holdings/holding_dialogs.dart';

void main() {
  late AppDatabase db;
  late AssetDao dao;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = AssetDao(db);
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('edit holding clears nullable riskLevel, category, symbol, fxRate and note',
      (tester) async {
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '默认账户', type: 'general'),
    );
    final holdingId = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '美股ETF',
        assetType: 'etf',
        marketSource: const Value('sina'),
        symbol: const Value('sh513100'),
        quantity: const Value(100),
        costPrice: const Value(10),
        latestPrice: const Value(12),
        currency: const Value('USD'),
        costFxRate: const Value(7.1),
        riskLevel: Value(RiskLevel.high.storageName),
        categoryOverride: const Value('gold'),
        note: const Value('旧备注'),
      ),
    );
    final initial = (await dao.getHolding(holdingId))!;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          cnyRatesProvider.overrideWith((ref) async => {'CNY': 1.0, 'USD': 7.2}),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showEditHoldingDialog(context, ref, initial),
                child: const Text('打开编辑'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开编辑'));
    await tester.pumpAndSettle();

    // Reset risk level to 自动（按资产类型）.
    await tester.ensureVisible(find.text(RiskLevel.high.label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(RiskLevel.high.label));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动（按资产类型）').last);
    await tester.pumpAndSettle();

    // Reset category override from 黄金 to 自动（按资产类型）.
    await tester.ensureVisible(find.text(AssetCategory.gold.label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(AssetCategory.gold.label));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动（按资产类型）').last);
    await tester.pumpAndSettle();

    // Clear symbol, currency -> CNY (clears costFxRate), and note.
    await tester.enterText(find.widgetWithText(TextField, '行情代码'), '');
    await tester.enterText(find.widgetWithText(TextField, '币种 (ISO 代码)'), 'CNY');
    await tester.enterText(find.widgetWithText(TextField, '备注'), '');
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));

    final updated = (await dao.getHolding(holdingId))!;
    expect(updated.symbol, isNull);
    expect(updated.currency, 'CNY');
    expect(updated.costFxRate, isNull);
    expect(updated.riskLevel, isNull);
    expect(updated.categoryOverride, isNull);
    expect(updated.note, isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  test('closed foreign holding does not block today CNY snapshot', () async {
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '综合账户', type: 'general'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '人民币现金',
        assetType: 'savings',
        quantity: const Value(10000),
        costPrice: const Value(10000),
        latestPrice: const Value(1),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '已清仓美元理财',
        assetType: 'bank_wealth',
        currency: const Value('USD'),
        quantity: const Value(0),
        costPrice: const Value(1),
        latestPrice: const Value(1.1),
        archived: const Value(true),
      ),
    );

    final service = SnapshotService(
      dao,
      clock: () => DateTime(2026, 12, 8, 12, 0),
    );
    await service.ensureTodaySnapshot();

    final snap = await dao.getSnapshot('2026-12-08', 'CNY');
    expect(snap, isNotNull);
    expect(snap!.totalValue, closeTo(10000, 1e-6));
  });

  testWidgets('accounts page ignores closed foreign holdings for FX warning and validates >64 char names',
      (tester) async {
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '外币账户', type: 'general'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '现金',
        assetType: 'savings',
        quantity: const Value(5000),
        costPrice: const Value(5000),
        latestPrice: const Value(1),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '已清仓美股',
        assetType: 'stock',
        currency: const Value('USD'),
        quantity: const Value(0),
        costPrice: const Value(10),
        latestPrice: const Value(12),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          cnyRatesProvider.overrideWith((ref) async => const {'CNY': 1.0}),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const AssetsPage(initialTab: AssetsPage.accountsTab),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('待折算'), findsNothing);

    // Open add-account dialog and enter a 65-character name.
    await tester.tap(find.text('新建账户'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, '账户名称'),
      List.filled(65, 'A').join(),
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('账户名称不能超过 64 个字符'), findsOneWidget);
    expect((await dao.getAccounts()).length, 1);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  test('liability valuation ignores zero latestPrice across calculator, snapshot, and CSV',
      () async {
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '默认', type: 'general'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '现金',
        assetType: 'savings',
        quantity: const Value(10000),
        costPrice: const Value(10000),
        latestPrice: const Value(1),
      ),
    );
    final debtId = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '房贷',
        assetType: 'liability',
        quantity: const Value(3000),
        costPrice: const Value(1),
        latestPrice: const Value(0), // legacy/default 0
      ),
    );

    final holdings = await dao.getHoldings();
    final summary = const PortfolioCalculator().compute(holdings);
    expect(summary.totalLiabilities, closeTo(3000, 1e-6));
    expect(summary.netWorth, closeTo(7000, 1e-6));

    final snapService = SnapshotService(
      dao,
      clock: () => DateTime(2026, 12, 8, 12, 0),
    );
    await snapService.ensureTodaySnapshot();
    final snap = (await dao.getSnapshot('2026-12-08', 'CNY'))!;
    expect(snap.liabilities, closeTo(3000, 1e-6));
    expect(snap.totalValue, closeTo(7000, 1e-6));

    final debt = holdings.firstWhere((h) => h.id == debtId);
    final csv = const CsvExport().holdings(
      [debt],
      {accountId: ' \t=SUM(A1:A2)'},
    );
    final lines = csv.trim().split('\n');
    expect(lines.length, 2);
    // Formula injection with leading whitespace/tab must be guarded.
    expect(lines[1], startsWith('"\' \t=SUM(A1:A2)"'));
    // Liability marketValue=3000, cost=0, profit=0.
    expect(lines[1], endsWith(',3000,0,0'));
  });

  test('holdingTradeCostPrice falls back safely when opening balance had clamped dividend',
      () {
    final now = DateTime(2026, 12, 8);
    final holding = HoldingRow(
      id: 1,
      accountId: 1,
      name: '测试ETF',
      assetType: 'etf',
      marketSource: 'sina',
      symbol: 'sh510300',
      quantity: 200,
      costPrice: 0.0, // clamped to 0 by huge dividend
      latestPrice: 5.0,
      manualNavHistory: null,
      currency: 'CNY',
      costFxRate: null,
      purchaseDate: now,
      riskLevel: null,
      categoryOverride: null,
      note: null,
      archived: false,
      costRecorded: true,
      createdAt: now,
      updatedAt: now,
    );
    final txns = [
      // Only 100 bought out of 200 held -> 100 unrecorded opening balance.
      TransactionRow(
        id: 1,
        accountId: 1,
        holdingId: 1,
        cashSourceId: 2,
        cashTargetId: null,
        type: 'buy',
        quantity: 100,
        price: 5.0,
        amount: 500,
        currency: 'CNY',
        occurredAt: DateTime(2026, 10, 1),
        note: null,
        costMoved: true,
        costMovedAmount: 400,
        externalSellPrincipal: null,
        internalMove: false,
        redemptionGroup: null,
        opensHolding: null,
        recordedAtMicros: 1,
        legacySyncKey: null,
        ledgerUpdatedAt: null,
        updatedAt: now,
      ),
      TransactionRow(
        id: 2,
        accountId: 1,
        holdingId: 1,
        cashSourceId: null,
        cashTargetId: null,
        type: 'dividend',
        quantity: null,
        price: null,
        amount: 10000, // huge dividend clamped unitCost to 0
        currency: 'CNY',
        occurredAt: DateTime(2026, 11, 1),
        note: null,
        costMoved: true,
        costMovedAmount: null,
        externalSellPrincipal: null,
        internalMove: false,
        redemptionGroup: null,
        opensHolding: null,
        recordedAtMicros: 2,
        legacySyncKey: null,
        ledgerUpdatedAt: null,
        updatedAt: now,
      ),
    ];

    expect(holdingTradeCostPrice(holding, txns), 0.0);
  });
}
