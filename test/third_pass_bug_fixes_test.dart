import 'dart:convert';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_cost.dart';
import 'package:asset_tracker/domain/trade_stats.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/services/market/coingecko_source.dart';
import 'package:asset_tracker/services/market/gold_fx_source.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/tencent_quote_source.dart';
import 'package:asset_tracker/sync/sync_api.dart';
import 'package:asset_tracker/sync/sync_merge.dart';
import 'package:asset_tracker/sync/sync_service.dart';
import 'package:asset_tracker/ui/pages/transaction_dialogs.dart';
import 'package:asset_tracker/ui/pages/transactions/transactions_page.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('Market source fixes', () {
    test('TencentGoldFxAdapter resolves FX currency codes and dotted US symbols',
        () async {
      final client = MockClient((req) async {
        final url = req.url.toString();
        if (url.contains('whUSDCNY')) {
          final fxFields = List.filled(15, '0');
          fxFields[1] = 'USD/CNY';
          fxFields[3] = '7.2100';
          fxFields[6] = '7.2000';
          fxFields[12] = '0.0100';
          fxFields[13] = '0.14';
          return http.Response.bytes(
            utf8.encode('v_whUSDCNY="${fxFields.join('~')}";'),
            200,
          );
        }
        if (url.contains('usAAPL.OQ')) {
          final stockFields = List.filled(34, '0');
          stockFields[1] = 'Apple';
          stockFields[3] = '230.50';
          stockFields[4] = '228.00';
          stockFields[30] = '2026-12-08 16:00:00';
          stockFields[31] = '2.50';
          stockFields[32] = '1.10';
          return http.Response.bytes(
            utf8.encode('v_usAAPL.OQ="${stockFields.join('~')}";'),
            200,
          );
        }
        return http.Response('', 404);
      });

      final fxAdapter = TencentGoldFxAdapter(client: client);
      final usd = (await fxAdapter.fetch(['USD'])).single;
      expect(usd.isSuccess, isTrue);
      expect(usd.symbol, 'USD');
      expect(usd.price, closeTo(7.21, 1e-6));

      final quoteSource = TencentQuoteSource(client: client);
      final aapl = (await quoteSource.fetch(['usAAPL.OQ'])).single;
      expect(aapl.isSuccess, isTrue);
      expect(aapl.price, closeTo(230.5, 1e-6));
    });

    test('GoldFxSource reads prevClose from hf_XAU index 7, not index 1',
        () async {
      final client = MockClient((req) async {
        final url = req.url.toString();
        if (url.contains('fx_susdcny')) {
          return http.Response(
            'var hq_str_fx_susdcny="12:00:00,7.20,7.20,7.20,0,7.20,7.20,7.19,7.20";',
            200,
          );
        }
        // index 1 is changePct (+0.50), index 7 is prevClose (2600.00).
        return http.Response(
          'var hq_str_hf_XAU="2613.00,0.50,0,0,0,0,12:00:00,2600.00,0";',
          200,
        );
      });
      final quote = (await GoldFxSource(client: client).fetch(['XAU'])).single;
      expect(quote.isSuccess, isTrue);
      expect(quote.changePct, closeTo((2613 - 2600) / 2600, 1e-6));
    });

    test('CoinGeckoSource guards changePct <= -100 against Infinity', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'bitcoin': {'cny': 100.0, 'cny_24h_change': -100.0},
          }),
          200,
        ),
      );
      final q =
          (await CoinGeckoSource(client: client).fetch(['bitcoin'])).single;
      expect(q.isSuccess, isTrue);
      expect(q.prevClose, isNull);
      expect(q.change, isNull);
    });

    test('EastmoneyHistorySource interprets CST midnight timestamps in UTC+8',
        () async {
      // 2026-05-05 00:00:00+08:00 == 2026-05-04T16:00:00Z
      final cstMidnight = DateTime.utc(2026, 5, 4, 16, 0).millisecondsSinceEpoch;
      final client = MockClient(
        (_) async => http.Response(
          'var Data_netWorthTrend = [{"x":$cstMidnight,"y":1.2345}];',
          200,
        ),
      );
      final map = await EastmoneyHistorySource(client: client).fetch(
        '110022',
        DateTime(2026, 5, 1),
        DateTime(2026, 5, 10),
      );
      expect(map.keys, ['2026-05-05']);
      expect(map['2026-05-05'], closeTo(1.2345, 1e-6));
    });
  });

  group('Ledger rollback & cost basis fixes', () {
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

    test('remove() reverses opening liability transaction cleanly', () async {
      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final debtId = await txService.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '房贷',
          assetType: 'liability',
          quantity: const Value(5000),
          costPrice: const Value(1),
          latestPrice: const Value(1),
        ),
      );
      final txns = await dao.getTransactions();
      expect(txns, hasLength(1));

      final removed = await txService.remove(txns.single.id);
      expect(removed.ok, isTrue, reason: removed.message);
      expect((await dao.getHolding(debtId))!.quantity, closeTo(0, 1e-6));
      expect(await dao.getTransactions(), isEmpty);
    });

    test('dividend into unset-principal cash preserves gain instead of inflating principal',
        () async {
      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '现金',
          assetType: 'savings',
          quantity: const Value(1000),
          costPrice: const Value(0),
          costRecorded: const Value(false),
          latestPrice: const Value(1),
        ),
      );
      final stockId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '股票',
          assetType: 'stock',
          quantity: const Value(100),
          costPrice: const Value(10),
          latestPrice: const Value(10),
        ),
      );

      final res = await txService.record(
        accountId: accountId,
        holdingId: stockId,
        type: TransactionType.dividend,
        amount: 200,
        cashTargetId: cashId,
      );
      expect(res.ok, isTrue, reason: res.message);

      final cash = (await dao.getHolding(cashId))!;
      expect(cash.quantity, closeTo(1200, 1e-6));
      expect(cash.costRecorded, isTrue);
      expect(effectiveCostOf(cash), closeTo(1000, 1e-6));
    });

    test('deleting dividend enforces chronological order and clamped-cost guard',
        () async {
      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '现金',
          assetType: 'savings',
          quantity: const Value(1000),
          costPrice: const Value(1000),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
        ),
      );
      final stockId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '股票',
          assetType: 'stock',
          quantity: const Value(100),
          costPrice: const Value(10),
          latestPrice: const Value(10),
        ),
      );

      final div = await txService.record(
        accountId: accountId,
        holdingId: stockId,
        type: TransactionType.dividend,
        amount: 200,
        cashTargetId: cashId,
        occurredAt: DateTime(2026, 10, 1),
      );
      expect(div.ok, isTrue);
      final divRow =
          (await dao.getTransactions()).firstWhere((t) => t.type == 'dividend');
      await txService.record(
        accountId: accountId,
        holdingId: stockId,
        type: TransactionType.sell,
        quantity: 50,
        price: 10,
        amount: 500,
        cashTargetId: cashId,
        occurredAt: DateTime(2026, 10, 2),
      );

      // Must reject deleting the older dividend before the newer sell.
      final blocked = await txService.remove(divRow.id);
      expect(blocked.ok, isFalse);
      expect((await dao.getHolding(stockId))!.costPrice, closeTo(8, 1e-6));
    });

    test('TradeStats.count reports actual transaction count', () {
      final now = DateTime(2026, 12, 8);
      final txns = [
        for (var i = 1; i <= 5; i++)
          TransactionRow(
            id: i,
            accountId: 1,
            holdingId: null,
            cashSourceId: null,
            cashTargetId: 1,
            type: 'income',
            quantity: null,
            price: null,
            amount: 100,
            currency: 'CNY',
            occurredAt: now,
            note: null,
            costMoved: true,
            costMovedAmount: null,
            externalSellPrincipal: null,
            internalMove: false,
            redemptionGroup: null,
            opensHolding: null,
            recordedAtMicros: i,
            legacySyncKey: null,
            ledgerUpdatedAt: null,
            updatedAt: now,
          ),
      ];
      final stats = const TradeStatsCalculator().compute(txns, const []);
      expect(stats.count, 5);
    });
  });

  group('Sync dedup & tombstone fixes', () {
    test('dedup bumps rewritten transaction updatedAt and does not leak holding tombstone',
        () async {
      final t1 = DateTime.utc(2026, 12, 1, 10, 0, 0);
      final t2 = DateTime.utc(2026, 12, 1, 11, 0, 0);
      final local = {
        'accounts': [
          {
            'id': 1,
            'name': '证券',
            'type': 'general',
            'currency': 'CNY',
            'createdAt': t1.toIso8601String(),
            'updatedAt': t1.toIso8601String(),
          },
        ],
        'holdings': [
          {
            'id': 100,
            'accountId': 1,
            'name': '黄金ETF',
            'assetType': 'etf',
            'marketSource': 'sina',
            'symbol': 'sh518880',
            'quantity': 100.0,
            'costPrice': 8.0,
            'latestPrice': 8.5,
            'currency': 'CNY',
            'archived': false,
            'costRecorded': true,
            'createdAt': t1.toIso8601String(),
            'updatedAt': t1.toIso8601String(),
          },
        ],
        'transactions': [
          {
            'id': 50,
            'accountId': 1,
            'holdingId': 100,
            'type': 'buy',
            'quantity': 100.0,
            'price': 8.0,
            'amount': 800.0,
            'currency': 'CNY',
            'occurredAt': t1.toIso8601String(),
            'costMoved': true,
            'internalMove': false,
            'updatedAt': t1.toIso8601String(),
          },
        ],
        'snapshots': <Map<String, dynamic>>[],
        'alertRules': <Map<String, dynamic>>[],
      };
      final remote = {
        'accounts': local['accounts'],
        'holdings': [
          {
            ...(local['holdings'] as List).first as Map<String, dynamic>,
            'id': 200,
            'updatedAt': t2.toIso8601String(),
          },
        ],
        'transactions': local['transactions'],
        'snapshots': <Map<String, dynamic>>[],
        'alertRules': <Map<String, dynamic>>[],
      };

      final merged = const SyncMerger().merge(
        local: local,
        remote: remote,
        localTombstones: const [],
        remoteTombstones: const [],
      );
      expect(merged.dedupeHoldingKeys, contains('100'));
      final rewritten = (merged.tables['transactions'] as List).single
          as Map<String, dynamic>;
      expect(rewritten['holdingId'], 200);
      expect(
        DateTime.parse(rewritten['updatedAt'] as String).isAfter(t1),
        isTrue,
      );
      // No tombstone should be emitted for dedup-dropped holding 100.
      expect(
        merged.tombstones.any((t) => t.table == 'holdings' && t.rowKey == '100'),
        isFalse,
      );
    });

    test('SyncService does not write a local tombstone for dedup-dropped holding and rejects orphan holdings on deleted accounts',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      final dao = AssetDao(db);
      addTearDown(db.close);

      final t1 = DateTime.utc(2026, 12, 1, 10, 0, 0);
      final t2 = DateTime.utc(2026, 12, 1, 11, 0, 0);
      await dao.createAccount(
        AccountsCompanion.insert(
          id: const Value(1),
          name: '账户A',
          type: 'general',
          createdAt: Value(t1),
          updatedAt: Value(t1),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          id: const Value(100),
          accountId: 1,
          name: '黄金ETF',
          assetType: 'etf',
          marketSource: const Value('sina'),
          symbol: const Value('sh518880'),
          quantity: const Value(100),
          costPrice: const Value(8),
          latestPrice: const Value(8.5),
          createdAt: Value(t1),
          updatedAt: Value(t1),
        ),
      );

      final client = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response(
            jsonEncode({
              'rev': 1,
              'snapshot': {
                'accounts': [],
                'holdings': [],
                'transactions': [],
                'snapshots': [],
                'alertRules': [],
              },
              'tombstones': [
                {
                  'table': 'accounts',
                  'rowKey': '1',
                  'deletedAt': t2.toIso8601String(),
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'rev': 2}), 200);
      });

      final result = await SyncService(
        dao,
        apiFactory: (url, token) => SyncApi(url, token: token, client: client),
      ).sync(
        target: (url: 'http://sync.local', token: ''),
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('仍在使用的账户或持仓'));
    });
  });

  group('UI fixes', () {
    testWidgets('sell dialog updates estimated profit live when typing qty and price',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final dao = AssetDao(db);
      addTearDown(db.close);

      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '券商', type: 'general'),
      );
      final holdingId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '黄金ETF',
          assetType: 'etf',
          quantity: const Value(100),
          costPrice: const Value(8.0),
          latestPrice: const Value(9.0),
        ),
      );
      final holding = (await dao.getHolding(holdingId))!;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            hideAmountsProvider.overrideWith((ref) => false),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: ElevatedButton(
                  onPressed: () =>
                      showHoldingTransactionDialog(context, ref, holding),
                  child: const Text('记一笔'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('记一笔'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卖出'));
      await tester.pumpAndSettle();

      expect(find.text('预计落袋收益：--'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, '数量 / 份额 / 克数'),
        '50',
      );
      await tester.enterText(find.widgetWithText(TextField, '单价'), '10');
      await tester.pump();

      expect(find.text('预计落袋收益：+¥100.00'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('TransactionsPage clear filters resets account and date dropdowns',
        (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final dao = AssetDao(db);
      addTearDown(db.close);

      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '招商银行', type: 'general'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '活期',
          assetType: 'savings',
          quantity: const Value(1000),
          costPrice: const Value(1000),
          latestPrice: const Value(1),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accountId,
          type: 'income',
          amount: 100,
          cashTargetId: Value(cashId),
          occurredAt: DateTime.now(),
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
            home: const TransactionsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Select account and date preset.
      await tester.tap(find.text('全部账户'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('招商银行').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('全部').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('近3月').last);
      await tester.pumpAndSettle();

      expect(find.text('清除筛选'), findsOneWidget);
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();

      expect(find.text('全部账户'), findsOneWidget);
      expect(find.text('近3月'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  });
}
