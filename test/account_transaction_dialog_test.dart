import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/credit_card_cycle.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/ui/components/transaction_presentation.dart';
import 'package:asset_tracker/ui/pages/transaction_dialogs.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('账户流水仅从当前账户选择来源，转账目标需要明确选择', (tester) async {
    final now = DateTime(2026, 1, 1);
    AccountRow account(int id, String name) => AccountRow(
      id: id,
      name: name,
      type: 'general',
      currency: 'CNY',
      createdAt: now,
      updatedAt: now,
    );
    HoldingRow cash(int id, int accountId) => HoldingRow(
      id: id,
      accountId: accountId,
      name: '现金',
      assetType: 'savings',
      marketSource: 'manual',
      quantity: 100,
      costPrice: 100,
      latestPrice: 1,
      currency: 'CNY',
      archived: false,
      costRecorded: true,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accountsProvider.overrideWith(
            (ref) => Stream.value([account(1, '甲账户'), account(2, '乙账户')]),
          ),
          holdingsProvider.overrideWith(
            (ref) => Stream.value([cash(1, 1), cash(2, 2)]),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showAccountTransactionDialog(context, ref, 2),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('发生日期'), findsOneWidget);
    final source = tester.widget<MoneyDropdown>(
      find.byType(MoneyDropdown).first,
    );
    final target = tester.widget<MoneyDropdown>(
      find.byType(MoneyDropdown).last,
    );
    expect(source.value.value, 2);
    expect(source.holdings.map((h) => h.id), [2]);
    expect(target.value.value, isNull);
    expect(target.holdings.map((h) => h.id), [1, 2]);
    expect(target.accountNames, {1: '甲账户', 2: '乙账户'});

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    final income = tester.widget<MoneyDropdown>(find.byType(MoneyDropdown));
    expect(income.value.value, 2);
    expect(income.holdings.map((h) => h.id), [2]);
  });

  testWidgets('信用卡去还款隐藏待还金额与全额还清，提供账单金额与可选未出账单预览', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final now = DateTime(2026, 12, 14);
    AccountRow account(int id, String name) => AccountRow(
      id: id,
      name: name,
      type: 'bank',
      currency: 'CNY',
      createdAt: now,
      updatedAt: now,
    );
    HoldingRow cash = HoldingRow(
      id: 1,
      accountId: 1,
      name: '招行活期',
      assetType: 'savings',
      marketSource: 'manual',
      quantity: 8000,
      costPrice: 8000,
      latestPrice: 1,
      currency: 'CNY',
      archived: false,
      costRecorded: true,
      createdAt: now,
      updatedAt: now,
    );
    HoldingRow card = HoldingRow(
      id: 2,
      accountId: 2,
      name: '招行信用卡',
      assetType: 'liability',
      marketSource: 'manual',
      quantity: 2350,
      costPrice: 1,
      latestPrice: 1,
      currency: 'CNY',
      archived: false,
      costRecorded: false,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hideAmountsProvider.overrideWith((ref) => false),
          accountsProvider.overrideWith(
            (ref) => Stream.value([account(1, '招商银行'), account(2, '信用卡账户')]),
          ),
          holdingsProvider.overrideWith(
            (ref) => Stream.value([cash, card]),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showAccountTransactionDialog(
                  context,
                  ref,
                  2,
                  initialTargetId: 2,
                ),
                child: const Text('去还款'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('去还款'));
    await tester.pumpAndSettle();

    // Target is pre-filled with the credit card, source defaults to cash account!
    final source = tester.widget<MoneyDropdown>(
      find.byType(MoneyDropdown).first,
    );
    final target = tester.widget<MoneyDropdown>(
      find.byType(MoneyDropdown).last,
    );
    expect(source.value.value, 1);
    expect(target.value.value, 2);
    expect(find.textContaining('还款：从「招行活期」扣款'), findsOneWidget);
    expect(find.text('全额还清'), findsNothing);
    expect(find.textContaining('待还'), findsNothing);
    expect(find.text('本次还款金额（账单金额）'), findsOneWidget);
    expect(find.text('还后剩余未出账单（选填）'), findsOneWidget);

    // Entering bill > recorded stale debt previews auto-zeroing (no negative warning).
    await tester.enterText(
      find.widgetWithText(TextField, '本次还款金额（账单金额）'),
      '3200',
    );
    await tester.pump();
    expect(find.textContaining('欠款归零（自动补齐未记消费）'), findsOneWidget);
    expect(find.textContaining('溢缴款'), findsNothing);

    // Entering optional remaining unbilled previews exact unbilled alignment.
    await tester.enterText(
      find.widgetWithText(TextField, '还后剩余未出账单（选填）'),
      '1800',
    );
    await tester.pump();
    expect(find.textContaining('同步为未出账单 ¥1,800.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('负债持仓记一笔显示消费/还款/借款，还款支持账单金额与可选未出账单', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final now = DateTime(2026, 12, 14);
    final cash = HoldingRow(
      id: 1,
      accountId: 1,
      name: '招行活期',
      assetType: 'savings',
      marketSource: 'manual',
      quantity: 5000,
      costPrice: 5000,
      latestPrice: 1,
      currency: 'CNY',
      archived: false,
      costRecorded: true,
      createdAt: now,
      updatedAt: now,
    );
    final card = HoldingRow(
      id: 2,
      accountId: 2,
      name: '招行信用卡',
      assetType: 'liability',
      marketSource: 'manual',
      quantity: 1200,
      costPrice: 1,
      latestPrice: 1,
      currency: 'CNY',
      archived: false,
      costRecorded: false,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          holdingsProvider.overrideWith((ref) => Stream.value([cash, card])),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(holdingsProvider);
                return TextButton(
                  onPressed: () =>
                      showHoldingTransactionDialog(context, ref, card),
                  child: const Text('记交易'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('记交易'));
    await tester.pumpAndSettle();

    expect(find.text('消费'), findsOneWidget);
    expect(find.text('还款'), findsOneWidget);
    expect(find.text('借款'), findsOneWidget);
    expect(find.text('转入'), findsNothing);
    expect(find.text('转出'), findsNothing);

    await tester.tap(find.text('还款'));
    await tester.pumpAndSettle();
    expect(find.text('还款资金来源'), findsOneWidget);
    expect(find.text('全额还清'), findsNothing);
    expect(find.text('本次还款金额（账单金额）'), findsOneWidget);
    expect(find.text('还后剩余未出账单（选填）'), findsOneWidget);

    await tester.tap(find.text('借款'));
    await tester.pumpAndSettle();
    expect(find.text('借款入账去向'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'TransactionService.recordRepayment aligns optional unbilled debt, avoids negative overpayment, and rolls back atomically on insufficient cash',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final service = TransactionService(dao);

      final bankAcc = await dao.createAccount(
        AccountsCompanion.insert(name: '招行', type: 'bank'),
      );
      final cardAcc = await dao.createAccount(
        AccountsCompanion.insert(name: '信用卡', type: 'credit_card'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: bankAcc,
          name: '招行储蓄卡',
          assetType: 'savings',
          quantity: const Value(10000),
          costPrice: const Value(10000),
          latestPrice: const Value(1),
        ),
      );
      final cardId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: cardAcc,
          name: '招行信用卡',
          assetType: 'liability',
          quantity: const Value(1000),
          costPrice: const Value(1),
          latestPrice: const Value(1),
          note: const Value('账单日5号 · 还款日25号'),
        ),
      );

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 10);
      final dueDate = DateTime(today.year, today.month, today.day + 3);
      final nextDueDate = DateTime(today.year, today.month + 1, today.day + 3);

      // 1. Repay bill 3200 with optional unbilled 1800 -> cash 6800, card 1800.
      final res1 = await service.recordRepayment(
        accountId: bankAcc,
        sourceHoldingId: cashId,
        liabilityHoldingId: cardId,
        amount: 3200,
        remainingUnbilled: 1800,
        occurredAt: today,
      );
      expect(res1.ok, isTrue, reason: res1.message);
      expect((await dao.getHolding(cashId))!.quantity, 6800);
      expect((await dao.getHolding(cardId))!.quantity, 1800);

      // Billing cycle reminder should now treat the current cycle as repaid.
      final txnsAfter1 = await dao.getTransactions();
      expect(
        hasRepaymentForDueCycle(
          txnsAfter1,
          liabilityId: cardId,
          dueDate: dueDate,
        ),
        isTrue,
      );
      expect(
        hasRepaymentForDueCycle(
          txnsAfter1,
          liabilityId: cardId,
          dueDate: nextDueDate,
        ),
        isFalse,
      );

      // 2. Repay bill 2500 without unbilled while recorded debt is only 1800 ->
      //    cash 4300, card cleanly settles to 0 (never -700).
      final res2 = await service.recordRepayment(
        accountId: bankAcc,
        sourceHoldingId: cashId,
        liabilityHoldingId: cardId,
        amount: 2500,
        occurredAt: today,
      );
      expect(res2.ok, isTrue, reason: res2.message);
      expect((await dao.getHolding(cashId))!.quantity, 4300);
      expect((await dao.getHolding(cardId))!.quantity, 0);

      // 3. Insufficient cash (5000 > 4300) rolls back completely (no calibration written).
      final countBeforeFail = (await dao.getTransactions()).length;
      final res3 = await service.recordRepayment(
        accountId: bankAcc,
        sourceHoldingId: cashId,
        liabilityHoldingId: cardId,
        amount: 5000,
        remainingUnbilled: 500,
        occurredAt: today,
      );
      expect(res3.ok, isFalse);
      expect((await dao.getHolding(cashId))!.quantity, 4300);
      expect((await dao.getHolding(cardId))!.quantity, 0);
      expect((await dao.getTransactions()).length, countBeforeFail);
    },
  );

  test('describeTransfer 准确区分还款、借款、单标的转入转出与全局转账', () {
    final now = DateTime(2026, 12, 14);
    HoldingRow make(int id, int accId, String name, String assetType) =>
        HoldingRow(
          id: id,
          accountId: accId,
          name: name,
          assetType: assetType,
          marketSource: 'manual',
          quantity: 1000,
          costPrice: 1000,
          latestPrice: 1,
          currency: 'CNY',
          archived: false,
          costRecorded: true,
          createdAt: now,
          updatedAt: now,
        );
    final cashA = make(1, 1, '招行活期', 'savings');
    final cashB = make(2, 2, '支付宝余额', 'savings');
    final card = make(3, 3, '招行信用卡', 'liability');

    TransactionRow tx(int src, int tgt) => TransactionRow(
      id: 1,
      accountId: 1,
      type: 'transfer_out',
      amount: 500,
      currency: 'CNY',
      cashSourceId: src,
      cashTargetId: tgt,
      occurredAt: now,
      costMoved: true,
      internalMove: false,
      updatedAt: now,
    );

    // 1. Cash -> Liability = 信用卡还款
    final repay = describeTransfer(
      tx(1, 3),
      source: cashA,
      target: card,
      viewerHoldingIds: {3},
    )!;
    expect(repay.label, '信用卡还款');
    expect(repay.isRepayment, isTrue);

    // 2. Liability -> Cash = 借款 (both sides show 借款, never misleading 转出)
    final borrowOnCard = describeTransfer(
      tx(3, 1),
      source: card,
      target: cashA,
      viewerHoldingIds: {3},
    )!;
    final borrowOnCash = describeTransfer(
      tx(3, 1),
      source: card,
      target: cashA,
      viewerHoldingIds: {1},
    )!;
    expect(borrowOnCard.label, '借款');
    expect(borrowOnCash.label, '借款');
    expect(borrowOnCard.isBorrowing, isTrue);

    // 3. Cash -> Cash: source sees 转出 (-1), target sees 转入 (+1), global sees 转账 (0)
    final outView = describeTransfer(
      tx(1, 2),
      source: cashA,
      target: cashB,
      viewerHoldingIds: {1},
    )!;
    final inView = describeTransfer(
      tx(1, 2),
      source: cashA,
      target: cashB,
      viewerHoldingIds: {2},
    )!;
    final globalView = describeTransfer(
      tx(1, 2),
      source: cashA,
      target: cashB,
    )!;
    expect(outView.label, '转出');
    expect(outView.direction, -1);
    expect(inView.label, '转入');
    expect(inView.direction, 1);
    expect(globalView.label, '转账');
    expect(globalView.direction, 0);
  });
}
