import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/ui/components/transaction_presentation.dart';
import 'package:asset_tracker/ui/pages/transaction_dialogs.dart';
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

  testWidgets('信用卡去还款自动预填目标负债、开放全部现金来源，并提供全额还清与方向预览', (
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
    expect(find.text('全额还清'), findsOneWidget);

    await tester.tap(find.text('全额还清'));
    await tester.pump();
    expect(find.text('2350'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('负债持仓记一笔显示消费/还款/借款与待还余额', (tester) async {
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
    expect(find.text('全额还清'), findsOneWidget);

    await tester.tap(find.text('借款'));
    await tester.pumpAndSettle();
    expect(find.text('借款入账去向'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
