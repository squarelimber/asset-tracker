import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/daily_earnings.dart';
import 'package:asset_tracker/domain/earnings_breakdown.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/product_monthly_earnings.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/services/history_backfill_service.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/snapshot_service.dart';

class _FakeHistorySource extends HistoryDataSource {
  _FakeHistorySource() : super(MarketSource.eastmoney);

  final Map<String, DailyPriceHistory> data = {};

  /// Trading days only (Mon-Fri), like real market data.
  static String key(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Future<DailyPriceHistory> fetch(
    String symbol,
    DateTime from,
    DateTime to,
  ) async {
    return data[symbol] ?? {};
  }
}

/// A source whose fetch throws (simulates a network failure).
class _ThrowingHistorySource extends HistoryDataSource {
  _ThrowingHistorySource() : super(MarketSource.eastmoney);

  @override
  Future<DailyPriceHistory> fetch(
    String symbol,
    DateTime from,
    DateTime to,
  ) async {
    throw Exception('network error for $symbol');
  }
}

class _PausedHistorySource extends HistoryDataSource {
  _PausedHistorySource() : super(MarketSource.eastmoney);

  final requested = Completer<void>();
  final quotes = Completer<DailyPriceHistory>();

  @override
  Future<DailyPriceHistory> fetch(String symbol, DateTime from, DateTime to) {
    requested.complete();
    return quotes.future;
  }
}

void main() {
  late AppDatabase db;
  late AssetDao dao;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dao = AssetDao(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> seedFundHolding({
    DateTime? purchaseDate,
    double latest = 2.9,
  }) async {
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '测试账户', type: 'general'),
    );
    return dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '测试基金',
        assetType: AssetType.mutualFund.storageName,
        marketSource: Value(MarketSource.eastmoney.storageName),
        symbol: const Value('110022'),
        quantity: const Value(100),
        costPrice: const Value(2.5),
        latestPrice: Value(latest),
        purchaseDate: Value(purchaseDate ?? DateTime(2026, 6, 29)),
      ),
    );
  }

  test('backfill generates daily snapshots from purchase date', () async {
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1));
    final fake = _FakeHistorySource();
    // Trading days 2026-07-01(Wed)..07-03(Fri).
    fake.data['110022'] = {
      for (
        var d = DateTime(2026, 7, 1);
        !d.isAfter(DateTime(2026, 7, 3));
        d = d.add(const Duration(days: 1))
      )
        _FakeHistorySource.key(d): 2.6,
    };

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    final result = await service.backfill(now: DateTime(2026, 7, 8));

    expect(result.ok, isTrue);
    expect(result.holdings, 1);
    // Window 07-01..07-08 (today included) = 8 days, all filled.
    expect(result.days, 8);
    // The run owns today, so callers may skip the live-quote fallback writer.
    expect(result.wroteToday, isTrue);
    expect(result.historicalDays, 7);
    expect(result.message, '已回填 7 天历史净值');

    final snapshots = await dao.getSnapshots();
    expect(snapshots, hasLength(8));
    expect(snapshots.first.totalValue, closeTo(260, 1e-6));
  });

  test('a rescheduled sale cannot precede the shares that fund it', () async {
    final id = await seedFundHolding(purchaseDate: DateTime(2026, 1, 5));
    final account = (await dao.getHolding(id))!.accountId;
    final trades = TransactionService(dao);
    Future<TransactionResult> trade(TransactionType type, double shares, int day) =>
        trades.record(accountId: account, holdingId: id, type: type,
          quantity: shares, price: 2.5, amount: shares * 2.5,
          occurredAt: DateTime(2026, 1, day));
    expect((await trade(TransactionType.buy, 100, 20)).ok, isTrue);
    expect((await trade(TransactionType.sell, 150, 21)).ok, isTrue);
    final sale = (await dao.getTransactions()).firstWhere((row) => row.type == 'sell');

    final result = await trades.reschedule(sale.id, DateTime(2026, 1, 19));
    expect(result.ok, isFalse);
    expect(result.message, contains('份额不足'));
    expect((await dao.getTransaction(sale.id))!.occurredAt, sale.occurredAt);
    expect((await dao.getHolding(id))!.quantity, 50);
    expect((await trades.reschedule(sale.id, DateTime(2026, 1, 22))).ok, isTrue);
  });

  test('a rescheduled purchase cannot spend cash before its opening day', () async {
    final id = await seedFundHolding(purchaseDate: DateTime(2026, 1, 5));
    final account = (await dao.getHolding(id))!.accountId;
    final cash = await dao.createHolding(HoldingsCompanion.insert(
      accountId: account, name: '现金', assetType: 'cash',
      quantity: const Value(500), purchaseDate: Value(DateTime(2026, 1, 20)),
    ));
    final trades = TransactionService(dao);
    expect((await trades.record(
      accountId: account, holdingId: id, type: TransactionType.buy,
      amount: 100, quantity: 40, price: 2.5, cashSourceId: cash,
      occurredAt: DateTime(2026, 1, 21),
    )).ok, isTrue);
    final buy = (await dao.getTransactions()).single;
    final result = await trades.reschedule(buy.id, DateTime(2026, 1, 19));
    expect(result.ok, isFalse);
    expect(result.message, contains('建仓日期'));
    expect((await dao.getTransaction(buy.id))!.occurredAt, buy.occurredAt);
  });

  test('a rebuild cannot publish an older ledger after a flow is corrected', () async {
    final date = DateTime(2026, 7, 8, 15);
    final id = await seedFundHolding(purchaseDate: DateTime(2026, 7, 6), latest: 10);
    final account = (await dao.getHolding(id))!.accountId;
    final trades = TransactionService(dao);
    expect((await trades.record(
      accountId: account, holdingId: id, type: TransactionType.buy,
      amount: 100, quantity: 10, price: 10, occurredAt: DateTime(2026, 7, 7),
    )).ok, isTrue);
    await SnapshotService(dao, clock: () => date).ensureTodaySnapshot();
    final original = (await dao.getTransactions()).single;
    final source = _PausedHistorySource();
    final running = HistoryBackfillService(dao, sources: {MarketSource.eastmoney: source})
        .backfill(now: date, forceRebuild: true);
    await source.requested.future;
    final preview = await trades.previewCorrection(original, amount: 200, quantity: 20, price: 10);
    final correction = await trades.saveCorrection(preview);
    expect(correction.ok, isTrue, reason: correction.message);
    source.quotes.complete({'2026-07-06': 10, '2026-07-07': 10});

    final stale = await running;
    expect(stale.inputsChanged, isTrue);
    expect((await dao.getSnapshot('2026-07-08', 'CNY'))!.totalValue, 1100);
    expect(await dao.getSetting(historyFullRebuildKey), '1');
    final refreshed = _FakeHistorySource()..data['110022'] = {
      '2026-07-06': 10, '2026-07-07': 10,
    };
    final result = await HistoryBackfillService(dao,
      sources: {MarketSource.eastmoney: refreshed},
    ).backfill(now: date);
    expect(result.ok, isTrue, reason: result.message);
    expect((await dao.getSnapshot('2026-07-08', 'CNY'))!.totalValue, 1200);
    expect(await dao.getSetting(historyFullRebuildKey), '0');
  });

  test('historical manual NAVs are valuation anchors', () async {
    final account = await dao.createAccount(AccountsCompanion.insert(
      name: '银行', type: 'general',
    ));
    final id = await dao.createHolding(HoldingsCompanion.insert(
      accountId: account, name: '理财', assetType: 'bank_wealth',
      marketSource: const Value('manual'), quantity: const Value(100),
      costPrice: const Value(1), latestPrice: const Value(1.2),
      purchaseDate: Value(DateTime(2026, 1, 5)),
    ));
    final service = HistoryBackfillService(dao, sources: {});
    final now = DateTime(2026, 1, 8, 16);
    expect((await service.backfill(now: now)).ok, isTrue);
    await dao.recordManualNav(id, DateTime(2026, 1, 6), 1.5, now: now);
    expect(await dao.getSetting(historyFullRebuildKey), '1');
    expect((await service.backfill(now: now)).ok, isTrue);
    expect((await dao.getSnapshot('2026-01-06', 'CNY'))!.totalValue, 150);
    expect((await dao.getSnapshot('2026-01-08', 'CNY'))!.totalValue, 120);
  });

  test('a sale at the previous close keeps the realized gain and adds no daily loss', () async {
    final id = await seedFundHolding(purchaseDate: DateTime(2026, 7, 6), latest: 12);
    final account = (await dao.getHolding(id))!.accountId;
    final h = (await dao.getHolding(id))!;
    await dao.updateHolding(h.copyWith(costPrice: 10));
    final source = _FakeHistorySource()..data['110022'] = {
      '2026-07-06': 10, '2026-07-07': 12,
    };
    final sold = await TransactionService(dao).record(
      accountId: account, holdingId: id, type: TransactionType.sell,
      amount: 1200, quantity: 100, price: 12,
      occurredAt: DateTime(2026, 7, 8, 14),
    );
    expect(sold.ok, isTrue, reason: sold.message);
    final transactions = await dao.getTransactions();
    expect(transactions.single.externalSellPrincipal, 1000);
    final today = DateTime(2026, 7, 8, 16);
    await SnapshotService(dao, clock: () => today).ensureTodaySnapshot();
    expect((await dao.getSnapshot('2026-07-08', 'CNY'))!.realizedProfit, 200);
    final result = await HistoryBackfillService(
      dao, sources: {MarketSource.eastmoney: source},
    ).backfill(now: today);
    expect(result.ok, isTrue, reason: result.message);
    final snapshots = (await dao.getSnapshots())..sort((a, b) => a.date.compareTo(b.date));
    final end = snapshots.last;
    expect(end.totalValue, 0);
    expect(end.totalCost, 0);
    expect(end.realizedProfit, 200);
    final daily = const DailyEarningsCalculator().compute(snapshots);
    expect(daily.last.profit, 0);
    // Seed the transaction before the snapshot write, as on a live device.
    final ready = [for (final day in snapshots) day.copyWith(
      createdAt: transactions.single.updatedAt.add(const Duration(seconds: 1)),
    )];
    final products = productsFromSnapshots(ready, transactions: transactions);
    final monthly = const ProductEarningsCalculator().monthOf(products.single, 2026, 7);
    expect(monthly.profit, 200);
  });

  test('backfill retains dated zero snapshots after the last balance is withdrawn', () async {
    final purchase = DateTime(2026, 7, 1);
    final withdrawal = DateTime(2026, 7, 3);
    final today = DateTime(2026, 7, 5);
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '测试账户', type: 'general'),
    );
    final holdingId = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '现金',
        assetType: AssetType.cash.storageName,
        purchaseDate: Value(purchase),
      ),
    );
    await dao.createTransaction(
      TransactionsCompanion.insert(
        accountId: accountId,
        cashTargetId: Value(holdingId),
        type: TransactionType.expense.storageName,
        amount: 100,
        costMovedAmount: const Value(100),
        occurredAt: withdrawal,
      ),
    );

    final result = await HistoryBackfillService(dao, sources: {}).backfill(now: today);

    expect(result.wroteToday, isTrue);
    expect(result.days, 5);
    final snapshots = {for (final row in await dao.getSnapshots()) row.date: row};
    expect(snapshots['2026-07-02']!.totalValue, 100);
    for (final day in ['2026-07-03', '2026-07-04', '2026-07-05']) {
      expect(snapshots[day]!.totalValue, 0);
      expect(snapshots[day]!.totalCost, 0);
    }
    expect(await dao.getSetting('backfill_v13_transaction_replay'), isNotNull);
  });

  test(
    'the window includes today so the live and history paths agree',
    () async {
      await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
      final fake = _FakeHistorySource();
      // History only covers 07-01..07-03; the fake's series therefore also
      // stands in for the value of today (07-08, a Wednesday).
      fake.data['110022'] = {
        for (
          var d = DateTime(2026, 7, 1);
          !d.isAfter(DateTime(2026, 7, 3));
          d = d.add(const Duration(days: 1))
        )
          _FakeHistorySource.key(d): 2.6,
      };

      final service = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: fake},
      );
      final now = DateTime(2026, 7, 8);
      await service.backfill(now: now);

      final snapshots = await dao.getSnapshots();
      final today = snapshots.where((s) => s.date == '2026-07-08');
      // Today used to be written by the live-quote path only and was excluded
      // from the rebuild, which is how a disagreement between the two paths
      // became a single-day spike. The rebuild now owns today as well; like
      // the live path (and the day-detail panel) it prices TODAY from the
      // refreshed latest price, and every earlier day from the history series.
      expect(today, hasLength(1));
      expect(today.single.totalValue, closeTo(290, 1e-6));
      expect((await dao.getSnapshot('2026-07-08', 'CNY'))?.date, '2026-07-08');
      // History days still use the series price.
      expect(
        snapshots.firstWhere((s) => s.date == '2026-07-03').totalValue,
        closeTo(260, 1e-6),
      );
    },
  );

  test(
    'weekend snapshots forward-fill to the last trading day price',
    () async {
      await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
      final fake = _FakeHistorySource();
      // Only trading days 07-01..07-03 have history; the latest price is 2.9.
      fake.data['110022'] = {
        for (
          var d = DateTime(2026, 7, 1);
          !d.isAfter(DateTime(2026, 7, 3));
          d = d.add(const Duration(days: 1))
        )
          _FakeHistorySource.key(d): 2.6,
      };

      final service = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: fake},
      );
      await service.backfill(now: DateTime(2026, 7, 8));

      final snapshots = await dao.getSnapshots();
      // Weekend (07-04, 07-05) and beyond must use 2.6 (last trading day),
      // NOT the current latest price 2.9 -> no weekly jumps. Only TODAY
      // (07-08) prices from the refreshed latest price.
      for (final s in snapshots) {
        if (s.date == '2026-07-08') {
          expect(
            s.totalValue,
            closeTo(290, 1e-6),
            reason: 'today prices from the live latest price',
          );
        } else {
          expect(
            s.totalValue,
            closeTo(260, 1e-6),
            reason:
                'snapshot ${s.date} should carry the last trading-day price',
          );
        }
      }
    },
  );

  test('one-time recompute deletes stale historical snapshots', () async {
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1));
    final fake = _FakeHistorySource();
    fake.data['110022'] = {
      _FakeHistorySource.key(DateTime(2026, 7, 1)): 2.6,
      _FakeHistorySource.key(DateTime(2026, 7, 2)): 2.6,
    };

    // Simulate a stale snapshot written by the old (buggy) version.
    await dao.upsertSnapshot(
      SnapshotsCompanion.insert(
        date: '2026-07-02',
        currency: const Value('CNY'),
        totalValue: 999,
        totalCost: 250,
      ),
    );

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    await service.backfill(now: DateTime(2026, 7, 4));

    // The stale 999 snapshot must have been deleted and recomputed as 260.
    final snapshots = await dao.getSnapshots();
    expect(snapshots.any((s) => s.totalValue == 999), isFalse);
    expect(
      snapshots.firstWhere((s) => s.date == '2026-07-02').totalValue,
      closeTo(260, 1e-6),
    );
  });

  test('recompute marker prevents deleting snapshots twice', () async {
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1));
    final fake = _FakeHistorySource();
    fake.data['110022'] = {_FakeHistorySource.key(DateTime(2026, 7, 1)): 2.6};

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    await service.backfill(now: DateTime(2026, 7, 2));

    // User manually fixes a snapshot after the first backfill.
    final stmt = db.update(db.snapshots)
      ..where((t) => t.date.equals('2026-07-01'));
    await stmt.write(const SnapshotsCompanion(totalValue: Value(888)));

    // Second run must NOT delete/recompute the historical day (today is
    // always re-derived, so only the non-today row is asserted here).
    await service.backfill(now: DateTime(2026, 7, 2));
    final snapshots = await dao.getSnapshots();
    expect(snapshots.firstWhere((s) => s.date == '2026-07-01').totalValue, 888);
  });

  test('holdings are excluded before their purchase date', () async {
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '测试账户', type: 'general'),
    );
    // Bought 2026-07-03 with history covering the whole window.
    final holdingId = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '测试基金',
        assetType: AssetType.mutualFund.storageName,
        marketSource: Value(MarketSource.eastmoney.storageName),
        symbol: const Value('110022'),
        quantity: const Value(100),
        costPrice: const Value(2.5),
        latestPrice: const Value(2.6),
        purchaseDate: Value(DateTime(2026, 7, 3)),
      ),
    );
    final fake = _FakeHistorySource();
    fake.data['110022'] = {
      for (
        var d = DateTime(2026, 6, 29);
        !d.isAfter(DateTime(2026, 7, 7));
        d = d.add(const Duration(days: 1))
      )
        _FakeHistorySource.key(d): 2.6,
    };

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    await service.backfill(now: DateTime(2026, 7, 8));

    final snapshots = await dao.getSnapshots();
    // Window 06-29..07-08 = 10 days; holding exists from 07-03 -> 6 days.
    expect(snapshots, hasLength(6));
    expect(snapshots.first.date, '2026-07-03');
    for (final s in snapshots) {
      expect(s.totalValue, closeTo(260, 1e-6));
    }
    expect(holdingId, isPositive);
  });

  test(
    'forceRebuild merges a newly added holding into existing snapshots',
    () async {
      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '测试账户', type: 'general'),
      );
      // Existing holding, snapshots already generated for 07-01..07-03.
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '旧基金',
          assetType: AssetType.mutualFund.storageName,
          marketSource: Value(MarketSource.eastmoney.storageName),
          symbol: const Value('110022'),
          quantity: const Value(100),
          costPrice: const Value(2.5),
          latestPrice: const Value(2.6),
          purchaseDate: Value(DateTime(2026, 7, 1)),
        ),
      );
      final fake = _FakeHistorySource();
      fake.data['110022'] = {
        for (
          var d = DateTime(2026, 7, 1);
          !d.isAfter(DateTime(2026, 7, 3));
          d = d.add(const Duration(days: 1))
        )
          _FakeHistorySource.key(d): 2.6,
      };
      final service = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: fake},
      );
      await service.backfill(now: DateTime(2026, 7, 4));
      expect(await dao.getSnapshots(), hasLength(4));

      // User adds a second holding bought on 07-01 (backdated).
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '新基金',
          assetType: AssetType.mutualFund.storageName,
          marketSource: Value(MarketSource.eastmoney.storageName),
          symbol: const Value('005827'),
          quantity: const Value(100),
          costPrice: const Value(3.0),
          latestPrice: const Value(3.0),
          purchaseDate: Value(DateTime(2026, 7, 1)),
        ),
      );
      fake.data['005827'] = {
        for (
          var d = DateTime(2026, 7, 1);
          !d.isAfter(DateTime(2026, 7, 3));
          d = d.add(const Duration(days: 1))
        )
          _FakeHistorySource.key(d): 3.0,
      };

      // Plain backfill does NOT touch existing days...
      await service.backfill(now: DateTime(2026, 7, 4));
      var snap = await dao.getSnapshots();
      expect(snap.first.totalValue, closeTo(260, 1e-6)); // old value only

      // ...but forceRebuild rewrites them including the new holding.
      await service.backfill(now: DateTime(2026, 7, 4), forceRebuild: true);
      snap = await dao.getSnapshots();
      expect(snap, hasLength(4));
      for (final s in snap) {
        expect(s.totalValue, closeTo(560, 1e-6)); // 260 + 300
      }
    },
  );

  test('amount-based assets smooth from invested to current balance', () async {
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '测试账户', type: 'general'),
    );
    // Amount-based: quantity = 5000 balance, costPrice = 4000 invested.
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '现金',
        assetType: AssetType.bankDeposit.storageName,
        marketSource: const Value('manual'),
        quantity: const Value(5000),
        costPrice: const Value(4000),
        latestPrice: const Value(1),
        purchaseDate: Value(DateTime(2026, 7, 1)),
      ),
    );

    final service = HistoryBackfillService(dao, sources: {});
    await service.backfill(now: DateTime(2026, 7, 3));

    final snapshots = await dao.getSnapshots();
    expect(snapshots, isNotEmpty);
    final byDate = {for (final s in snapshots) s.date: s};
    // Smooth accrual: starts at the invested amount and grows geometrically
    // toward the current balance (4000 -> 5000 over 2 days).
    expect(byDate['2026-07-01']!.totalValue, closeTo(4000, 1e-6));
    expect(
      byDate['2026-07-02']!.totalValue,
      closeTo(4000 * pow(5000 / 4000, 0.5), 1e-6),
    );
    for (final s in snapshots) {
      // Cost must be 4000 (invested), NOT 5000 * 4000.
      expect(s.totalCost, closeTo(4000, 1e-6));
    }
  });

  test(
    'repayment backfills the replayed cost so the transfer day earns zero',
    () async {
      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '测试账户', type: 'general'),
      );
      // Repayment on 7/2: cash balance AND cost fell by 5514 together.
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '现金',
          assetType: AssetType.bankDeposit.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(44486),
          costPrice: const Value(44486),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 7, 1)),
        ),
      );
      final debtId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '信用卡',
          assetType: AssetType.liability.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(0),
          costPrice: const Value(1),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 7, 1)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accountId,
          holdingId: const Value.absent(),
          cashSourceId: Value(cashId),
          cashTargetId: Value(debtId),
          type: 'transfer_out',
          amount: 5514,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 7, 2, 12),
          costMoved: const Value(true),
          costMovedAmount: const Value(5514),
          updatedAt: Value(DateTime(2026, 7, 2, 12)),
        ),
      );

      final service = HistoryBackfillService(dao, sources: {});
      await service.backfill(now: DateTime(2026, 7, 3));

      final snapshots = await dao.getSnapshots();
      final byDate = {for (final s in snapshots) s.date: s};
      // 7/1 (before the repayment): gross assets = 50000, liabilities = 5514,
      // net worth (totalValue) = 44486, and cost = 50000. On 7/2 both cash
      // and debt drop by 5514 so net worth stays 44486 and the repayment
      // earns zero.
      expect(snapshots, hasLength(3));
      expect(byDate['2026-07-01']!.liabilities, closeTo(5514, 1e-6));
      expect(byDate['2026-07-01']!.totalValue, closeTo(44486, 1e-6));
      expect(
        byDate['2026-07-01']!.totalValue + byDate['2026-07-01']!.liabilities,
        closeTo(50000, 1e-6),
      );
      expect(byDate['2026-07-01']!.totalCost, closeTo(50000, 1e-6));
      expect(byDate['2026-07-02']!.liabilities, closeTo(0, 1e-6));
      expect(byDate['2026-07-02']!.totalValue, closeTo(44486, 1e-6));
      expect(byDate['2026-07-02']!.totalCost, closeTo(44486, 1e-6));
      expect(byDate['2026-07-03']!.totalValue, closeTo(44486, 1e-6));
      expect(byDate['2026-07-03']!.totalCost, closeTo(44486, 1e-6));

      // The repayment day reports zero profit.
      final earning = const DailyEarningsCalculator()
          .compute(snapshots)
          .firstWhere((e) => e.date == '2026-07-02');
      expect(earning.profit, closeTo(0, 1e-9));
    },
  );

  test(
    'a failed history fetch aborts the rebuild and writes no snapshots',
    () async {
      await seedFundHolding(purchaseDate: DateTime(2026, 7, 1));
      final service = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: _ThrowingHistorySource()},
      );

      final result = await service.backfill(now: DateTime(2026, 7, 8));

      // The fetch threw -> the rebuild must abort and write nothing, rather
      // than substituting the current price for every historical date.
      expect(result.ok, isFalse);
      expect(result.days, 0);
      // The abort reason must be visible to callers: they may not rewrite
      // today's snapshot in this state either (the quotes are equally
      // unreliable), see HistorySyncProvider.
      expect(result.historyUnavailable, isTrue);
      expect(result.wroteToday, isFalse);
      expect(result.message, contains('110022'));
      expect(result.message, contains('未写入'));
      expect(await dao.getSnapshots(), isEmpty);
    },
  );

  test(
    'an empty history (newly added holding) does not abort the rebuild',
    () async {
      // A holding bought today with no fetched history yet: the source returns
      // an empty series (not an error). The backfill must still succeed and
      // carry the holding at its latest price for the (single) day.
      await seedFundHolding(purchaseDate: DateTime(2026, 7, 7), latest: 2.9);
      final fake = _FakeHistorySource(); // returns {} for 110022
      final service = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: fake},
      );

      final result = await service.backfill(now: DateTime(2026, 7, 8));

      expect(result.ok, isTrue);
      final snapshots = await dao.getSnapshots();
      // Window is 07-07 (purchase date) .. 07-08 (today); both are carried at
      // the latest price 2.9*100.
      expect(snapshots, hasLength(2));
      for (final s in snapshots) {
        expect(s.totalValue, closeTo(290, 1e-6));
      }
    },
  );

  test('an empty history for an older holding aborts the rebuild', () async {
    // The 2026-10-08 bug: the Sina/ETF qfq endpoint answered a WAF 501, which
    // the source folded into an *empty* series. The backfill accepted that as
    // "no data" and then priced every re-derived day with the CURRENT quote,
    // so a window spanning the 国庆 holiday came out flat at today's prices
    // and the period's real move landed on its first day — reported as
    // 「今天的收益被算到 10-05」. Only a holding that has barely existed may
    // be carried that way; anything older must abort.
    await seedFundHolding(purchaseDate: DateTime(2026, 6, 29), latest: 2.9);
    final fake = _FakeHistorySource(); // returns {} for 110022
    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );

    final result = await service.backfill(now: DateTime(2026, 7, 8));

    expect(result.ok, isFalse);
    expect(result.days, 0);
    expect(result.historyUnavailable, isTrue);
    expect(result.message, contains('110022'));
    expect(await dao.getSnapshots(), isEmpty);
  });

  test('days before the series starts take its earliest price, not the '
      'current quote', () async {
    // The series begins after the purchase date (a fund whose NAV only starts
    // at launch, or a truncated payload). Those leading days must not be
    // valued at TODAY's price — substituting the current quote for an
    // unknown historical day is exactly what flattened a whole window.
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
    final fake = _FakeHistorySource();
    fake.data['110022'] = {
      for (
        var d = DateTime(2026, 7, 3);
        !d.isAfter(DateTime(2026, 7, 8));
        d = d.add(const Duration(days: 1))
      )
        _FakeHistorySource.key(d): 2.6,
    };
    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );

    await service.backfill(now: DateTime(2026, 7, 8));

    final snapshots = await dao.getSnapshots();
    double valueOn(String date) =>
        snapshots.firstWhere((s) => s.date == date).totalValue;
    // 07-01 / 07-02 predate the series: its earliest close (2.6) stands in.
    expect(valueOn('2026-07-01'), closeTo(260, 1e-6));
    expect(valueOn('2026-07-02'), closeTo(260, 1e-6));
    // Today still prices from the live quote, as before.
    expect(valueOn('2026-07-08'), closeTo(290, 1e-6));
  });

  group('a day frozen by the live path is re-derived', () {
    /// A day is written twice: the backfill prices it from the closing
    /// series, then the live path overwrites it from intraday quotes when the
    /// user refreshes. A day whose last write happened mid-session stays
    /// frozen at that value, and because the daily return is the difference
    /// of two snapshots, it understates the *next* day as well.
    /// Re-deriving today alone (the pre-fix behaviour) never repaired it.

    Future<Map<String, double>> series(DateTime from, DateTime to) async => {
      for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1)))
        _FakeHistorySource.key(d): 2.6,
    };

    test(
      'on the next launch, so the following day returns to normal',
      () async {
        await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
        final fake = _FakeHistorySource();
        fake.data['110022'] = await series(
          DateTime(2026, 7, 1),
          DateTime(2026, 7, 8),
        );
        final service = HistoryBackfillService(
          dao,
          sources: {MarketSource.eastmoney: fake},
        );

        // First launch on 07-07 (a Tuesday). The backfill derives the day at
        // the closing 2.6, then a mid-session refresh freezes it at 2.9.
        await service.backfill(now: DateTime(2026, 7, 7));
        await dao.upsertSnapshot(
          SnapshotsCompanion.insert(
            date: '2026-07-07',
            currency: const Value('CNY'),
            totalValue: 290,
            totalCost: 250,
            createdAt: Value(DateTime(2026, 7, 7, 13, 45)),
          ),
        );

        // Next launch on 07-08. The frozen 07-07 goes back to the closing
        // series; TODAY (07-08) prices from the live latest price 2.9, so
        // the day reports the real move from the 07-07 close (260 → 290 = 30)
        // instead of the frozen day staying put (260 − 290 = −30 phantom).
        await service.backfill(now: DateTime(2026, 7, 8));

        final snapshots = await dao.getSnapshots();
        expect(
          snapshots.firstWhere((s) => s.date == '2026-07-07').totalValue,
          closeTo(260, 1e-6),
          reason: 'the intraday-frozen day must go back on the closing series',
        );
        final earning = const DailyEarningsCalculator()
            .compute(snapshots)
            .firstWhere((e) => e.date == '2026-07-08');
        expect(
          earning.profit,
          closeTo(30, 1e-6),
          reason:
              'today (live latest 2.9 × 100) vs yesterday close (2.6 × 100)',
        );
      },
    );

    test('even after a long gap between launches', () async {
      await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
      final fake = _FakeHistorySource();
      fake.data['110022'] = await series(
        DateTime(2026, 7, 1),
        DateTime(2026, 7, 11),
      );
      final service = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: fake},
      );

      // Launch on 07-03, then the live path freezes the day mid-session.
      await service.backfill(now: DateTime(2026, 7, 3));
      await dao.upsertSnapshot(
        SnapshotsCompanion.insert(
          date: '2026-07-03',
          currency: const Value('CNY'),
          totalValue: 290,
          totalCost: 250,
          createdAt: Value(DateTime(2026, 7, 3, 13, 45)),
        ),
      );

      // The app is not opened again until 07-11. A fixed "today + yesterday"
      // window would skip 07-03 entirely; anchoring the window on the
      // previous run's date re-derives the whole span instead.
      await service.backfill(now: DateTime(2026, 7, 11));

      final snapshots = await dao.getSnapshots();
      expect(snapshots, hasLength(11)); // 07-01 .. 07-11
      expect(
        snapshots.firstWhere((s) => s.date == '2026-07-03').totalValue,
        closeTo(260, 1e-6),
      );
    });

    test('but a day before the previous run is still left alone', () async {
      await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
      final fake = _FakeHistorySource();
      fake.data['110022'] = await series(
        DateTime(2026, 7, 1),
        DateTime(2026, 7, 4),
      );
      final service = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: fake},
      );

      await service.backfill(now: DateTime(2026, 7, 4));
      // A user edit that must survive the next light run: 07-02 predates the
      // anchor (07-04), so it is not part of the repaired span.
      final stmt = db.update(db.snapshots)
        ..where((t) => t.date.equals('2026-07-02'));
      await stmt.write(const SnapshotsCompanion(totalValue: Value(777)));

      await service.backfill(now: DateTime(2026, 7, 4));

      final snapshots = await dao.getSnapshots();
      expect(
        snapshots.firstWhere((s) => s.date == '2026-07-02').totalValue,
        777,
      );
    });
  });

  group('a light run with no previous-run anchor', () {
    /// The first launch after the anchored window shipped: the one-off
    /// rebuild marker is already set and `backfill_last_run` was never
    /// written, so there is nothing to anchor to. Collapsing to "today only"
    /// here would leave a frozen day in place on exactly the devices that are
    /// most likely to be carrying one.

    test(
      'falls back to a fixed week, repairing inside and sparing outside',
      () async {
        await dao.setSetting('backfill_v7_gold_spot_and_today', '1');
        await dao.setSetting('backfill_v8_share_replay', '1');
        // v9 (smooth share replay), v10 (Sina history endpoint) and v11 (Tencent
        // history gateway) migrated too: this is a fully current database, so
        // the run below is a plain light run. The one-time full rebuild for
        // databases missing the v9 marker is covered by
        // smooth_share_replay_test.dart; v10 and v11 have their own cases
        // further down in this file.
        await dao.setSetting('backfill_v9_smooth_share_replay', '1');
        await dao.setSetting('backfill_v10_sina_history_endpoint', '1');
        await dao.setSetting('backfill_v11_tencent_history_gateway', '1');
        await dao.setSetting('backfill_v12_recorded_holding_values', '1');
        await dao.setSetting('backfill_v13_transaction_replay', '1');
        await dao.setSetting('backfill_v14_manual_nav_and_realized', '1');
        await dao.setSetting('backfill_v15_cash_flow_profit_adjustments', '1');
        await dao.setSetting('backfill_v16_legacy_principal_and_cost_basis', '1');
        await dao.setSetting('backfill_v17_amount_holding_start', '1');
        await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
        final fake = _FakeHistorySource();
        fake.data['110022'] = {
          for (
            var d = DateTime(2026, 7, 1);
            !d.isAfter(DateTime(2026, 7, 16));
            d = d.add(const Duration(days: 1))
          )
            _FakeHistorySource.key(d): 2.6,
        };

        Future<void> seedDay(String date, double value) => dao.upsertSnapshot(
          SnapshotsCompanion.insert(
            date: date,
            currency: const Value('CNY'),
            totalValue: value,
            totalCost: 250,
          ),
        );
        // 07-13 was frozen mid-session by the live path and sits inside the
        // fallback week; 07-09 is exactly on the boundary (today - 7) and is
        // also inside; 07-08 is one day past it and must survive untouched.
        await seedDay('2026-07-08', 999);
        await seedDay('2026-07-09', 888);
        await seedDay('2026-07-13', 290);

        final service = HistoryBackfillService(
          dao,
          sources: {MarketSource.eastmoney: fake},
        );
        await service.backfill(now: DateTime(2026, 7, 16));

        final byDate = {for (final s in await dao.getSnapshots()) s.date: s};
        expect(byDate, hasLength(16)); // 07-01 .. 07-16
        expect(
          byDate['2026-07-13']!.totalValue,
          closeTo(260, 1e-6),
          reason: 'a frozen day inside the fallback week must be re-derived',
        );
        expect(
          byDate['2026-07-09']!.totalValue,
          closeTo(260, 1e-6),
          reason: 'the boundary day (today - 7) is inside the window',
        );
        expect(
          byDate['2026-07-08']!.totalValue,
          999,
          reason: 'a day past the fallback week is left alone',
        );
      },
    );
  });

  test('v10 标记：老库缺 v10 时首次打开全量重建，覆盖锚点前的旧口径快照', () async {
    // 腾讯端点坏掉的那段时间，回填把每个历史日都写成了当天的报价（整条曲线被
    // 拉平）。修好端点后只有「缺 v10 标记 → 全量重建」能覆盖这些快照：轻量
    // 回填的窗口从 backfill_last_run 开始，够不到锚点之前的日期。
    await dao.setSetting('backfill_v7_gold_spot_and_today', '1');
    await dao.setSetting('backfill_v8_share_replay', '1');
    await dao.setSetting('backfill_v9_smooth_share_replay', '1');
    // v11 已跑，所以下面这次全量重建是由「缺 v10」单独触发的。
    await dao.setSetting('backfill_v11_tencent_history_gateway', '1');
    await dao.setSetting('backfill_v12_recorded_holding_values', '1');
    await dao.setSetting('backfill_v13_transaction_replay', '1');
    await dao.setSetting('backfill_v14_manual_nav_and_realized', '1');
    await dao.setSetting('backfill_v15_cash_flow_profit_adjustments', '1');
    await dao.setSetting('backfill_v16_legacy_principal_and_cost_basis', '1');
    await dao.setSetting('backfill_v17_amount_holding_start', '1');
    await dao.setSetting('backfill_last_run', '2026-07-16');
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
    final fake = _FakeHistorySource();
    fake.data['110022'] = {
      for (
        var d = DateTime(2026, 7, 1);
        !d.isAfter(DateTime(2026, 7, 16));
        d = d.add(const Duration(days: 1))
      )
        _FakeHistorySource.key(d): 2.6,
    };
    // 锚点（07-16）之前的旧口径快照：轻量回填本来不会碰它。
    await dao.upsertSnapshot(
      SnapshotsCompanion.insert(
        date: '2026-07-02',
        currency: const Value('CNY'),
        totalValue: 999,
        totalCost: 250,
      ),
    );

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    await service.backfill(now: DateTime(2026, 7, 16));

    final byDate = {for (final s in await dao.getSnapshots()) s.date: s};
    expect(
      byDate['2026-07-02']!.totalValue,
      closeTo(260, 1e-6),
      reason: '缺 v10 标记必须全量重建，覆盖锚点之前的旧口径快照',
    );
    // drift 也导出 isNotNull（列表达式），这里用布尔断言避免命名冲突。
    expect(
      (await dao.getSetting('backfill_v10_sina_history_endpoint')) != null,
      isTrue,
      reason: '重建成功后写回标记，之后恢复轻量回填',
    );
  });

  test('v11 标记：老库（v7~v10 已跑）缺 v11 → 首次打开全量重建', () async {
    // 2026-10-09：腾讯 WAF 把 ifzq.gtimg.cn 也封了，ETF/股票/黄金历史全部抓空，
    // 回填直接中止、净值曲线整段消失。改用 proxy.finance.qq.com 网关后，老库里
    // 那片缺失/被拉平的历史只能靠「缺 v11 标记 → 全量重建」修复。
    await dao.setSetting('backfill_v7_gold_spot_and_today', '1');
    await dao.setSetting('backfill_v8_share_replay', '1');
    await dao.setSetting('backfill_v9_smooth_share_replay', '1');
    await dao.setSetting('backfill_v10_sina_history_endpoint', '1');
    await dao.setSetting('backfill_last_run', '2026-07-16');
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
    final fake = _FakeHistorySource();
    fake.data['110022'] = {
      for (
        var d = DateTime(2026, 7, 1);
        !d.isAfter(DateTime(2026, 7, 16));
        d = d.add(const Duration(days: 1))
      )
        _FakeHistorySource.key(d): 2.6,
    };
    // 锚点（07-16）之前的旧口径快照：轻量回填本来不会碰它。
    await dao.upsertSnapshot(
      SnapshotsCompanion.insert(
        date: '2026-07-02',
        currency: const Value('CNY'),
        totalValue: 999,
        totalCost: 250,
      ),
    );

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    await service.backfill(now: DateTime(2026, 7, 16));

    final byDate = {for (final s in await dao.getSnapshots()) s.date: s};
    expect(
      byDate['2026-07-02']!.totalValue,
      closeTo(260, 1e-6),
      reason: '缺 v11 标记必须全量重建，覆盖锚点之前的旧口径快照',
    );
    expect(
      (await dao.getSetting('backfill_v11_tencent_history_gateway')) != null,
      isTrue,
      reason: '重建成功后写回标记，之后恢复轻量回填',
    );
  });

  test('全量重建不给它重写的日期留墓碑（否则下一次同步会把刚重建的历史删掉）', () async {
    // 2026-10-09 实况：15:23 的全量重建删掉历史并逐行写墓碑（deletedAt 取当时
    // 的墙钟，晚于重建起点），而重建出来的行带的是重建起点时刻 ⇒ 15:40 的自动
    // 同步判定「墓碑更新」，把刚重建出来的整段历史又删了一遍，只剩当天。
    await dao.setSetting('backfill_v7_gold_spot_and_today', '1');
    await dao.setSetting('backfill_v8_share_replay', '1');
    await dao.setSetting('backfill_v9_smooth_share_replay', '1');
    await dao.setSetting('backfill_v10_sina_history_endpoint', '1');
    await dao.setSetting('backfill_last_run', '2026-07-16');
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.9);
    final fake = _FakeHistorySource();
    fake.data['110022'] = {
      for (
        var d = DateTime(2026, 7, 1);
        !d.isAfter(DateTime(2026, 7, 16));
        d = d.add(const Duration(days: 1))
      )
        _FakeHistorySource.key(d): 2.6,
    };
    // 重建窗口（07-01 起）之前的快照：没有重建行顶替，仍必须被删并留墓碑。
    await dao.upsertSnapshot(
      SnapshotsCompanion.insert(
        date: '2026-06-30',
        currency: const Value('CNY'),
        totalValue: 9999,
        totalCost: 250,
      ),
    );

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    await service.backfill(now: DateTime(2026, 7, 16));

    final snapshots = await dao.getSnapshots();
    expect(snapshots, hasLength(16), reason: '07-01..07-16 应被完整重建');
    final tombstoned = {
      for (final t in await dao.getTombstones())
        if (t.table == 'snapshots') t.rowKey,
    };
    for (final s in snapshots) {
      expect(
        tombstoned.contains('${s.date}|${s.currency}'),
        isFalse,
        reason: '重建出来的日期不能同时带墓碑，否则下次同步会把它删掉',
      );
    }
    expect(
      tombstoned.contains('2026-06-30|CNY'),
      isTrue,
      reason: '窗口外被删掉、又没有重建行顶替的日期仍要留墓碑',
    );
  });

  test(
    'a transfer that empties an account leaves no phantom cost behind',
    () async {
      // The real 2026-09-18 sequence: 余额宝 (balance 117,303.20, invested
      // 115,364.71) was emptied into 现金账户 by a 117,327.38 transfer, and the
      // cash account then paid 13,642.20 for an ETF. The replay used to report
      // 余额宝's *pre*-transfer principal as the transfer day's invested amount
      // while its value was already 0, so that day's cost came out 117,327.38
      // too high — the overview showed a fake "-114,713.84 today earning" on
      // every cold start until a price refresh overwrote the day from the
      // holdings table.
      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '测试账户', type: 'general'),
      );
      final yuebaoId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '余额宝',
          assetType: 'bank_deposit',
          marketSource: const Value('manual'),
          quantity: const Value(0),
          costPrice: const Value(0),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 9, 1)),
        ),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '现金账户',
          assetType: 'savings',
          marketSource: const Value('manual'),
          quantity: const Value(122182.66),
          costPrice: const Value(122216.00),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 9, 1)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accountId,
          holdingId: const Value.absent(),
          cashSourceId: Value(yuebaoId),
          cashTargetId: Value(cashId),
          type: 'transfer_out',
          amount: 117327.38,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 9, 18, 10, 16, 8),
          costMoved: const Value(true),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accountId,
          holdingId: const Value.absent(),
          cashSourceId: Value(cashId),
          type: 'buy',
          amount: 13642.20,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 9, 18, 10, 45, 48),
          costMoved: const Value(true),
        ),
      );

      final service = HistoryBackfillService(dao, sources: {});
      await service.backfill(now: DateTime(2026, 9, 18));

      final snapshots = await dao.getSnapshots();
      final byDate = {for (final s in snapshots) s.date: s};
      // The rebuilt day must carry the holdings' own invested amounts
      // (0 + 122,216.00) — the same figure the live refresh path writes, so the
      // two writers for today's row agree instead of one of them adding the
      // whole transfer on top.
      expect(byDate['2026-09-18']!.totalCost, closeTo(122216.00, 1e-6));
      expect(byDate['2026-09-18']!.totalValue, closeTo(122182.66, 1e-6));
      final earning = const DailyEarningsCalculator()
          .compute(snapshots)
          .firstWhere((e) => e.date == '2026-09-18');
      // Only the cash account's own 33.34 of accrued loss, not -117,327.38.
      expect(
        earning.profit,
        closeTo(0, 100),
        reason: 'a full transfer-out must not be booked as a one-day loss',
      );
    },
  );

  test('dayHoldingsBreakdown 求和 == 快照差（收益日历口径一致）', () async {
    // latest == 历史收盘（2.8），未引入「今天=最新价」分歧——该分歧由
    // 注入 now 与 DateTime.now() 的时差造成，不属于本测试主题。
    await seedFundHolding(purchaseDate: DateTime(2026, 7, 1), latest: 2.8);
    final fake = _FakeHistorySource();
    // 价格 7/1=2.6, 7/2=2.7, 7/3=2.8（每天 +0.1 → 当日收益 +10）。
    fake.data['110022'] = {
      '2026-07-01': 2.6,
      '2026-07-02': 2.7,
      '2026-07-03': 2.8,
    };

    final service = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: fake},
    );
    final result = await service.backfill(now: DateTime(2026, 7, 3));
    expect(result.ok, isTrue);

    final snapshots = await dao.getSnapshots();
    // 日历数字（快照差）:
    for (final snapshot in snapshots) {
      expect(
        snapshotHoldingValues(snapshot),
        isNotNull,
        reason: '同批持仓估值必须能核对快照的资产、成本与负债',
      );
    }
    double assetProfit(SnapshotRow s) =>
        (s.totalValue + s.liabilities) - s.totalCost;
    final byDate = {for (final s in snapshots) s.date: s};
    final p1 = assetProfit(byDate['2026-07-02']!);
    final p2 = assetProfit(byDate['2026-07-03']!);
    final calendarProfit = p2 - p1;

    // 明细面板: dayHoldingsBreakdown 两天合计差。
    Future<double> sumOf(DateTime day) async {
      final list = await service.dayHoldingsBreakdown(day);
      var s = 0.0;
      for (final h in list) {
        if (h.liability) continue;
        s += h.value - h.cost;
      }
      return s;
    }

    final sumD1 = await sumOf(DateTime(2026, 7, 2));
    final sumD2 = await sumOf(DateTime(2026, 7, 3));
    final detailProfit = sumD2 - sumD1;

    expect(
      detailProfit,
      closeTo(calendarProfit, 1e-6),
      reason: '收益日历明细合计必须严格等于日历格子数字（同一口径）',
    );
  });

  test('平滑份额持仓的当日变动是当日差，而非全程累计', () async {
    // 银行理财份额型：manual 源 → 平滑插值（costPrice → latestPrice 跨
    // 固定窗口）。两天查询必须用同一窗口，差值才是当日变动（曾因窗口
    // 起点用了查询日，历史日被顶在成本价 ⇒ 显示全程累计收益）。
    final accountId = await dao.createAccount(
      AccountsCompanion.insert(name: '测试账户', type: 'general'),
    );
    final holdingId = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: accountId,
        name: '银行理财',
        assetType: AssetType.bankWealth.storageName,
        marketSource: Value(MarketSource.manual.storageName),
        quantity: const Value(1000),
        costPrice: const Value(1.0),
        latestPrice: const Value(1.5),
        purchaseDate: Value(DateTime(2026, 6, 1)),
      ),
    );
    expect(holdingId, greaterThan(0));

    final service = HistoryBackfillService(dao, sources: const {});
    // 两天同在窗口内（6/1 起），同为插值（cost 1.0 → latest 1.5）。
    final d1 = await service.dayHoldingsBreakdown(DateTime(2026, 7, 1));
    final d2 = await service.dayHoldingsBreakdown(DateTime(2026, 7, 2));
    final v1 = d1.single.value;
    final v2 = d2.single.value;
    // 全程累计 = (1.5 - 1.0) * 1000 = 500；单日变动应远小于 500。
    final allTime = (1000 * 1.5) - (1000 * 1.0);
    final dayChange = v2 - v1;
    expect(
      dayChange.abs(),
      lessThan(allTime.abs() / 4),
      reason: '单日平滑份额变动不能等于全程累计收益',
    );
    expect(v1, closeTo(1000 * 1.0, allTime), reason: '首日估值从成本价起插值');
    // 两日估值递增（价格上行）。
    expect(v2, greaterThan(v1));
  });
}
