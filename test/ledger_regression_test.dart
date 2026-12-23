import 'dart:async';
import 'dart:convert';

import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/services/backup_service.dart';
import 'package:asset_tracker/services/market/market_data_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_intraday.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _PausedQuotes extends MarketDataSource {
  _PausedQuotes() : super(MarketSource.eastmoney);

  final requested = Completer<List<String>>();
  final response = Completer<List<MarketQuote>>();

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) {
    requested.complete(symbols);
    return response.future;
  }
}

class _PausedRates extends MarketService {
  _PausedRates(super.dao);

  final requested = Completer<void>();
  final response = Completer<Map<String, double>>();

  @override
  Future<Map<String, double>> loadCnyRates(
    List<String> currencies, {
    bool force = false,
  }) {
    requested.complete();
    return response.future;
  }
}

void main() {
  late AppDatabase db;
  late AssetDao dao;
  late int account;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    dao = AssetDao(db);
    account = await dao.createAccount(
      AccountsCompanion.insert(name: 'Account', type: 'general'),
    );
  });

  Future<int> fund() => dao.createHolding(
    HoldingsCompanion.insert(
      accountId: account,
      name: 'Fund',
      assetType: 'mutual_fund',
      marketSource: const Value('eastmoney'),
      symbol: const Value('110022'),
      quantity: const Value(100),
      costPrice: const Value(1),
      latestPrice: const Value(1),
      purchaseDate: Value(DateTime(2026, 7, 10)),
    ),
  );

  test(
    'backdated entries cannot precede subject or funding opening dates',
    () async {
      final holding = await fund();
      final cash = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: account,
          name: 'Cash',
          assetType: 'cash',
          quantity: const Value(100),
          purchaseDate: Value(DateTime(2026, 7, 12)),
        ),
      );
      final ledger = TransactionService(dao);
      final sale = await ledger.recordHistorical(
        accountId: account,
        holdingId: holding,
        type: TransactionType.sell,
        quantity: 5,
        price: 1,
        amount: 5,
        occurredAt: DateTime(2026, 7, 9),
      );
      expect(sale.ok, isFalse);
      expect(sale.message, contains('建仓日期'));
      final purchase = await ledger.recordHistorical(
        accountId: account,
        holdingId: holding,
        cashSourceId: cash,
        type: TransactionType.buy,
        quantity: 5,
        price: 1,
        amount: 5,
        occurredAt: DateTime(2026, 7, 11),
      );
      expect(purchase.ok, isFalse);
      expect(purchase.message, contains('Cash'));
      expect(await dao.getTransactions(), isEmpty);
      expect((await dao.getHolding(holding))!.quantity, 100);
      expect((await dao.getHolding(cash))!.quantity, 100);

      final sameDay = await ledger.recordHistorical(
        accountId: account,
        holdingId: holding,
        cashSourceId: cash,
        type: TransactionType.buy,
        quantity: 5,
        price: 1,
        amount: 5,
        occurredAt: DateTime(2026, 7, 12),
      );
      expect(sameDay.ok, isTrue, reason: sameDay.message);
      expect((await dao.getHolding(holding))!.quantity, 105);
      expect((await dao.getHolding(cash))!.quantity, 95);
    },
  );

  for (final bulk in [true, false]) {
    test('quote write ignores a changed instrument (bulk: $bulk)', () async {
      final id = await fund();
      final original = (await dao.getHolding(id))!;
      final source = _PausedQuotes();
      final market = MarketService(
        dao,
        sources: {MarketSource.eastmoney: source},
      );
      final refresh = bulk
          ? market.refreshAll()
          : market.refreshHolding(original);
      expect(await source.requested.future, ['110022']);
      await dao.updateHolding(
        original.copyWith(symbol: const Value('160119'), latestPrice: 8),
      );
      source.response.complete([
        MarketQuote(
          symbol: '110022',
          source: MarketSource.eastmoney,
          name: 'Old fund',
          price: 1.1,
          fetchedAt: DateTime.now(),
        ),
      ]);
      final result = await refresh;
      if (bulk) {
        expect((result as MarketRefreshResult).updated, 0);
      } else {
        expect(result, isNull);
      }
      final edited = (await dao.getHolding(id))!;
      expect(edited.symbol, '160119');
      expect(edited.latestPrice, 8);
    });
  }

  test(
    'backup restore clears old intraday points and discards in-flight samples',
    () async {
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: account,
          name: 'First ledger',
          assetType: 'cash',
          quantity: const Value(150),
        ),
      );
      await dao.upsertSnapshot(
        SnapshotsCompanion.insert(
          date: '2026-11-25',
          totalValue: 100,
          totalCost: 100,
        ),
      );
      final observation = DateTime.utc(2026, 11, 26, 2);
      await recordPortfolioSample(dao, MarketService(dao), observation);
      expect(
        await dao.getSetting(portfolioIntradaySamplesKey),
        contains('50.0'),
      );

      final rates = _PausedRates(dao);
      final pending = recordPortfolioSample(dao, rates, observation);
      await rates.requested.future;
      final restored = await BackupService(dao).importJson(
        jsonEncode({
          'app': 'asset_tracker',
          'version': 2,
          'accounts': [
            {'id': 2, 'name': 'Replacement', 'type': 'general'},
          ],
          'holdings': [
            {
              'id': 3,
              'accountId': 2,
              'name': 'Replacement cash',
              'assetType': 'cash',
              'quantity': 10,
              'costPrice': 10,
            },
          ],
          'transactions': [],
        }),
      );
      expect(restored.ok, isTrue, reason: restored.message);
      expect(await dao.getSetting(portfolioIntradaySamplesKey), isNull);
      rates.response.complete({});
      await pending;
      expect(await dao.getSetting(portfolioIntradaySamplesKey), isNull);
      expect((await dao.getHoldings()).single.quantity, 10);
    },
  );

  test(
    'v18 upgrade preserves transactions and accepts separate funding legs',
    () async {
      final definitions = {
        for (final row
            in await db
                .customSelect(
                  "SELECT name, sql FROM sqlite_schema WHERE name IN ('accounts', 'holdings', 'transactions')",
                )
                .get())
          row.read<String>('name'): row.read<String>('sql'),
      };
      final transactionsSql = definitions['transactions']!.replaceFirst(
        RegExp(
          r'"legacy_sync_key"\s+TEXT(?:\s+NULL)?\s*,\s*',
          caseSensitive: false,
        ),
        '',
      );
      expect(transactionsSql, isNot(contains('legacy_sync_key')));
      final end = transactionsSql.lastIndexOf(')');
      final oldTransactionsSql = transactionsSql.replaceRange(
        end,
        end,
        ', UNIQUE (account_id, holding_id, type, occurred_at, amount)',
      );
      final when = DateTime(2026, 7, 20, 10);
      final old = AppDatabase(
        NativeDatabase.memory(
          setup: (sqlite) {
            sqlite.execute(definitions['accounts']!);
            sqlite.execute(definitions['holdings']!);
            sqlite.execute(oldTransactionsSql);
            sqlite.execute(
              "INSERT INTO accounts (id, name, type) VALUES (1, 'Account', 'general')",
            );
            sqlite.execute('''
        INSERT INTO holdings (id, account_id, name, asset_type, quantity, cost_price)
        VALUES (10, 1, 'Cash A', 'cash', 90, 90),
          (20, 1, 'Cash B', 'cash', 100, 100),
          (30, 1, 'Fund', 'etf', 10, 1)
      ''');
            sqlite.execute(
              '''
        INSERT INTO transactions (
          id, account_id, holding_id, cash_source_id, type,
          quantity, price, amount, occurred_at, cost_moved_amount
        ) VALUES (1, 1, 30, 10, 'buy', 10, 1, 10, ?, 10)
      ''',
              [when.millisecondsSinceEpoch ~/ 1000],
            );
            sqlite.execute('PRAGMA user_version = 18');
          },
        ),
      );
      addTearDown(old.close);
      final upgraded = AssetDao(old);
      final previous = (await upgraded.getTransactions()).single;
      expect(previous.id, 1);
      expect(previous.cashSourceId, 10);
      expect(previous.costMovedAmount, 10);
      expect(previous.legacySyncKey, isNull);

      final ledger = TransactionService(upgraded);
      Future<TransactionResult> buy(int source) => ledger.record(
        accountId: 1,
        holdingId: 30,
        cashSourceId: source,
        type: TransactionType.buy,
        quantity: 10,
        price: 1,
        amount: 10,
        occurredAt: when,
      );
      final distinct = await buy(20);
      expect(distinct.ok, isTrue, reason: distinct.message);
      final duplicate = await buy(20);
      expect(duplicate.ok, isFalse);
      expect(duplicate.message, contains('完全相同'));
      expect(
        (await upgraded.getTransactions()).map((row) => row.cashSourceId),
        unorderedEquals([10, 20]),
      );
      expect((await upgraded.getHolding(20))!.quantity, 90);
      expect((await upgraded.getHolding(30))!.quantity, 20);
      expect(
        (await old.customSelect('PRAGMA user_version').getSingle())
            .data
            .values
            .single,
        old.schemaVersion,
      );
    },
  );
}
