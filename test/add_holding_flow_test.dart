import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/ui/pages/holdings/holding_dialogs.dart';
import 'package:asset_tracker/ui/pages/assets/assets_page.dart';

class _PendingCreation implements TransactionService {
  final result = Completer<int>();

  @override
  Future<int> createHolding(HoldingsCompanion draft, {
    int? redemptionSourceId,
    double redemptionAmount = 0,
    double? price,
  }) => result.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('add holding cannot be dismissed while saving', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    await dao.createAccount(AccountsCompanion.insert(name: '测试账户', type: 'general'));
    final service = _PendingCreation();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        transactionServiceProvider.overrideWithValue(service),
        cnyRatesProvider.overrideWith((ref) async => {'CNY': 1.0}),
        holdingsProvider.overrideWith((ref) => Stream.value([])),
      ],
      child: MaterialApp(home: Scaffold(body: Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () => showAddHoldingDialog(context, ref),
          child: const Text('添加持仓'),
        ),
      ))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加持仓'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '测试基金');
    await tester.enterText(find.byType(TextField).at(2), '100');
    await tester.enterText(find.byType(TextField).at(3), '10');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.text('保存中…'), findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, '取消')).onPressed, isNull);
    expect(tester.widget<PopScope>(find.byType(PopScope).last).canPop, isFalse);
    service.result.completeError(ArgumentError('测试失败'));
    await tester.pumpAndSettle();
    expect(find.text('保存'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('add holding dialog saves a share-based holding', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    await dao.createAccount(AccountsCompanion.insert(name: '测试账户', type: 'general'));

    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(
        home: AssetsPage(initialTab: AssetsPage.instrumentsTab),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byTooltip('新增持仓'), findsNothing);
    await tester.tap(find.text('新增第一笔持仓'));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNWidgets(4));
    expect(find.text('持有股数'), findsOneWidget);
    expect(find.text('风险等级'), findsNothing);
    await tester.enterText(find.byType(TextField).at(1), '测试基金');
    await tester.enterText(find.byType(TextField).at(0), '600519'); // symbol
    await tester.enterText(find.byType(TextField).at(2), '100'); // qty
    await tester.enterText(find.byType(TextField).at(3), '1500'); // cost
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final holdings = await dao.getHoldings();
    expect(holdings, hasLength(1));
    final h = holdings.single;
    expect(h.name, '测试基金');
    expect(h.symbol, 'sh600519'); // auto-prefixed
    expect(h.quantity, 100);
    expect(h.costPrice, closeTo(1500, 1e-9));
    final opening = (await dao.getTransactions()).single;
    expect(opening.holdingId, h.id);
    expect(opening.amount, 150000);

    // Drain the delayed controller dispose + drift stream timers.
    await tester.pump(const Duration(milliseconds: 500));
    await db.close();
    await tester.pump();
  });

  testWidgets('cash saves optional values after collapsing the phone form', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    await dao.createAccount(AccountsCompanion.insert(name: '测试账户', type: 'general'));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        cnyRatesProvider.overrideWith((ref) async => {'USD': 7.0}),
      ],
      child: const MaterialApp(
        home: AssetsPage(initialTab: AssetsPage.instrumentsTab),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新增第一笔持仓'));
    await tester.pumpAndSettle();

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    Future<void> enter(String label, String value) async {
      final target = field(label);
      await tester.ensureVisible(target);
      await tester.enterText(target, value);
      await tester.pumpAndSettle();
    }
    Future<void> toggleOptions() async {
      final toggle = find.text('更多选项');
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
    }

    await enter('持有股数', '123');
    await enter('行情代码（选填）', '600519');
    final cash = find.widgetWithText(ChoiceChip, '现金');
    await tester.ensureVisible(cash);
    await tester.tap(cash);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));
    expect(tester.widget<TextField>(field('当前金额')).controller!.text, isEmpty);
    await enter('名称', '钱包');
    await enter('当前金额', '110');
    await toggleOptions();
    await enter('累计投入', '100');
    await enter('币种 (ISO 代码)', 'USD');
    await toggleOptions();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final holding = (await dao.getHoldings()).single;
    expect(holding.symbol, isNull);
    expect(holding.quantity, 110);
    expect(holding.costPrice, 100);
    expect(holding.costRecorded, isTrue);
    expect(holding.currency, 'USD');
    expect(holding.costFxRate, 7);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('add liability holding uses the balance form', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    await dao.createAccount(AccountsCompanion.insert(name: '测试账户', type: 'general'));

    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const MaterialApp(
        home: AssetsPage(initialTab: AssetsPage.instrumentsTab),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byTooltip('新增持仓'), findsNothing);
    await tester.tap(find.text('新增第一笔持仓'));
    await tester.pumpAndSettle();

    // Switch the asset type to 负债 (special picker chip next to the
    // category chips).
    await tester.tap(find.widgetWithText(ChoiceChip, '负债'));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNWidgets(4));
    expect(find.text('当前欠款金额'), findsOneWidget);
    expect(find.text('账单日 (1-31) *'), findsOneWidget);
    expect(find.text('还款日 (1-31) *'), findsOneWidget);
    expect(find.text('行情代码（选填）'), findsNothing);
    expect(find.text('成本单价'), findsNothing);

    await tester.enterText(find.byType(TextField).at(0), '招行信用卡');
    await tester.enterText(find.byType(TextField).at(1), '3200');
    await tester.pumpAndSettle();

    // Missing statement/repayment day must block saving.
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(await dao.getHoldings(), isEmpty);

    await tester.enterText(find.byType(TextField).at(2), '5');
    await tester.enterText(find.byType(TextField).at(3), '25');
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final holdings = await dao.getHoldings();
    expect(holdings, hasLength(1));
    final h = holdings.single;
    expect(h.assetType, 'liability');
    expect(h.quantity, 3200);
    expect(h.latestPrice, 1); // balance-style: amount tracked in quantity
    expect(h.costPrice, 1); // unit price 1 -> cost = balance, no P/L
    expect(h.note, '账单日5号 · 还款日25号');

    await tester.pump(const Duration(milliseconds: 500));
    await db.close();
    await tester.pump();
  });
}
