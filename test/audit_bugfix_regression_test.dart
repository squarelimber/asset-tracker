import 'dart:convert';

import 'package:asset_tracker/app/category_earnings_provider.dart';
import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/instrument_registry.dart';
import 'package:asset_tracker/domain/nice_ticks.dart';
import 'package:asset_tracker/domain/performance_metrics.dart';
import 'package:asset_tracker/domain/portfolio_intraday.dart';
import 'package:asset_tracker/domain/range_stats.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/services/history_backfill_service.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/kline_source.dart';
import 'package:asset_tracker/services/market/market_data_source.dart';
import 'package:asset_tracker/services/market/server_market_proxy.dart';
import 'package:asset_tracker/sync/event_sync_service.dart';
import 'package:asset_tracker/sync/sync_api.dart';
import 'package:asset_tracker/sync/sync_service.dart';
import 'package:asset_tracker/ui/components/day_earnings_panel.dart';
import 'package:asset_tracker/ui/pages/assets/balance_calibration_sheet.dart';
import 'package:asset_tracker/ui/pages/assets/instrument_detail_page.dart';
import 'package:asset_tracker/ui/pages/markets/kline_page.dart';
import 'package:asset_tracker/ui/pages/stats/category_earnings_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _StubFallbackSource extends MarketDataSource {
  _StubFallbackSource(super.source);
  int calls = 0;

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) async {
    calls++;
    return [for (final s in symbols) MarketQuote.failure(s, source, 'fallback')];
  }
}

class _FlatHistory extends HistoryDataSource {
  _FlatHistory(this.price) : super(MarketSource.eastmoney);
  final double price;

  @override
  Future<DailyPriceHistory> fetch(
    String symbol,
    DateTime from,
    DateTime to,
  ) async {
    final map = <String, double>{};
    for (
      var d = DateTime(from.year, from.month, from.day);
      !d.isAfter(to);
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      map[todayKey(d)] = price;
    }
    return map;
  }
}

class _StubKlineSource extends KlineSource {
  final requestedBarSymbols = <String>[];
  final requestedIntradaySymbols = <String>[];

  @override
  Future<List<CandleBar>> fetch(
    String symbol,
    KlinePeriod period, {
    bool adjusted = true,
  }) async {
    requestedBarSymbols.add(symbol);
    final base = symbol == 'sz399001' ? 10500.0 : 3300.0;
    return [
      CandleBar(
        date: DateTime(2026, 12, 10),
        open: base,
        high: base + 10,
        low: base - 10,
        close: base,
        volume: 1000,
      ),
      CandleBar(
        date: DateTime(2026, 12, 11),
        open: base,
        high: base + 5,
        low: base - 30,
        close: base - 25.5,
        volume: 1200,
      ),
    ];
  }

  @override
  Future<MarketIntraday?> fetchIntraday(String symbol) async {
    requestedIntradaySymbols.add(symbol);
    final base = symbol == 'sz399001' ? 10500.0 : 3300.0;
    return (
      date: '2026-12-11',
      previousClose: base,
      points: [(minute: 570, value: base - 25.5)],
    );
  }
}

void main() {
  test(
    'PerformanceCalculator uses gross assets (supports negative net worth) and skips malformed dates',
    () {
      SnapshotRow snap(String date, double assets, double cost, double debt) =>
          SnapshotRow(
            date: date,
            currency: 'CNY',
            totalValue: assets - debt, // negative net worth when debt > assets
            totalCost: cost,
            liabilities: debt,
            createdAt: DateTime(2026, 1, 1),
          );

      final summary = const PerformanceCalculator().compute(
        [
          snap('not-a-date', 100000, 100000, 0),
          snap('2026-01-01', 100000, 100000, 150000), // net worth = -50,000
          snap('2026-01-02', 110000, 100000, 150000), // +10% asset return
          snap('2026-01-03', 110000, 100000, 160000), // +10k card spend (debt)
        ],
        minAnnualizeDays: 0,
      );
      expect(summary.days, 3);
      expect(summary.twr, closeTo(0.10, 1e-6));
      expect(summary.xirr, isNotNull);
    },
  );

  test(
    'TransactionCorrection replays calibration rows and reschedule clamps same-day time-of-day',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final svc = TransactionService(dao);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '现金账户', type: 'cash'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '活期',
          assetType: AssetType.cash.storageName,
          quantity: const Value(0),
          costPrice: const Value(0),
          purchaseDate: Value(DateTime.now().subtract(const Duration(days: 5))),
        ),
      );
      final day1 = DateTime.now().subtract(const Duration(days: 3));
      final inc = await svc.record(
        accountId: accId,
        cashTargetId: cashId,
        type: TransactionType.income,
        amount: 1000,
        occurredAt: day1,
      );
      expect(inc.ok, isTrue);

      final cal = await svc.calibrateBalances(
        [
          BalanceCalibrationInput(
            holdingId: cashId,
            newBalance: 1200,
            isOperating: true,
          ),
        ],
        now: DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(cal.ok, isTrue);

      // Correcting the earlier income must replay the later calibration cleanly.
      final txnsBefore = await dao.getTransactions();
      final originalInc = txnsBefore.firstWhere(
        (t) => t.type == TransactionType.income.storageName,
      );
      final preview = await svc.previewCorrection(originalInc, amount: 1500);
      final corrected = await svc.saveCorrection(preview);
      expect(corrected.ok, isTrue, reason: corrected.message);
      final updatedCash = await dao.getHolding(cashId);
      // 1500 + calibration delta (+200) = 1700
      expect(updatedCash!.quantity, closeTo(1700, 1e-6));

      // Rescheduling a yesterday 23:59 transaction onto today must clamp to now.
      final now = DateTime.now();
      final lateYesterday = DateTime(
        now.year,
        now.month,
        now.day - 1,
        23,
        59,
        59,
      );
      final lateTxn = await svc.record(
        accountId: accId,
        cashTargetId: cashId,
        type: TransactionType.income,
        amount: 50,
        occurredAt: lateYesterday,
      );
      expect(lateTxn.ok, isTrue);
      final lateRow = (await dao.getTransactions()).firstWhere(
        (t) => t.amount == 50,
      );
      final moved = await svc.reschedule(lateRow.id, now);
      expect(moved.ok, isTrue, reason: moved.message);
    },
  );

  test(
    'AssetDao.updateTransaction and updateAlertRule persist uuid updates',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '主账户', type: 'general'),
      );
      final txnId = await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          type: 'income',
          amount: 100,
          occurredAt: DateTime(2026, 12, 1),
          uuid: const Value('local-txn-uuid'),
        ),
      );
      final txn = (await dao.getTransaction(txnId))!;
      await dao.updateTransaction(
        txn.copyWith(uuid: const Value('remote-txn-uuid')),
      );
      expect((await dao.getTransaction(txnId))!.uuid, 'remote-txn-uuid');

      final ruleId = await dao.createAlertRule(
        AlertRulesCompanion.insert(
          type: 'concentration',
          name: '集中度',
          uuid: const Value('local-rule-uuid'),
        ),
      );
      final rule = (await dao.getAlertRule(ruleId))!;
      await dao.updateAlertRule(
        rule.copyWith(uuid: const Value('remote-rule-uuid')),
      );
      expect((await dao.getAlertRule(ruleId))!.uuid, 'remote-rule-uuid');
    },
  );

  test(
    'SyncService.forcePullFromRemote replaces newer local rows with rolled-back cloud snapshot',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      await dao.createAccount(
        AccountsCompanion.insert(
          id: const Value(1),
          name: '本地误改名称',
          type: 'general',
          updatedAt: Value(DateTime.utc(2026, 12, 14, 12, 0)),
        ),
      );
      await dao.createAccount(
        AccountsCompanion.insert(
          id: const Value(2),
          name: '本地多余账户',
          type: 'general',
          updatedAt: Value(DateTime.utc(2026, 12, 14, 12, 0)),
        ),
      );

      final client = MockClient((req) async {
        expect(req.url.path, '/api/sync');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'rev': 9,
              'snapshot': {
                'accounts': [
                  {
                    'id': 1,
                    'uuid': 'acc-1',
                    'name': '回滚后的旧名称',
                    'type': 'general',
                    'currency': 'CNY',
                    'createdAt': '2026-12-01T00:00:00.000Z',
                    'updatedAt': '2026-12-10T00:00:00.000Z',
                  },
                ],
                'holdings': <Map<String, dynamic>>[],
                'transactions': <Map<String, dynamic>>[],
                'snapshots': <Map<String, dynamic>>[],
                'alertRules': <Map<String, dynamic>>[],
              },
              'tombstones': <Map<String, dynamic>>[],
            }),
          ),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final sync = SyncService(
        dao,
        apiFactory: (url, token) => SyncApi(url, token: token, client: client),
      );
      final result = await sync.forcePullFromRemote(
        target: (url: 'http://sync.local', token: 'secret'),
      );
      expect(result.ok, isTrue, reason: result.message);
      expect(result.rev, 9);
      final accounts = await dao.getAccounts();
      expect(accounts, hasLength(1));
      expect(accounts.single.name, '回滚后的旧名称');
    },
  );

  test(
    'SyncApi.listRevisions parses sizeBytes and EventSyncService uses entityTable & since with dependency ordering',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      String? pulledQuery;
      Map<String, dynamic>? pushedEvent;
      final client = MockClient((req) async {
        http.Response jsonUtf8(Object body) => http.Response.bytes(
          utf8.encode(jsonEncode(body)),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
        if (req.url.path == '/api/sync/revisions') {
          return jsonUtf8({
            'revisions': [
              {
                'rev': 5,
                'createdAt': '2026-12-12T00:00:00.000Z',
                'deviceId': 'dev-1',
                'sizeBytes': 4096,
              },
            ],
          });
        }
        if (req.url.path == '/api/sync/events' && req.method == 'GET') {
          pulledQuery = req.url.query;
          // Return transaction BEFORE its holding & account to test ordering.
          return jsonUtf8({
            'events': [
              {
                'seq': 1,
                'eventId': 'ev-txn',
                'hlc': '2026-12-12T00:00:02.000Z-0000-dev1',
                'deviceId': 'dev1',
                'entityTable': 'transactions',
                'entityUuid': 'txn-uuid-1',
                'op': 'upsert',
                'payload': {
                  'accountUuid': 'acc-uuid-1',
                  'holdingUuid': 'hold-uuid-1',
                  'type': 'buy',
                  'quantity': 100,
                  'price': 2.0,
                  'amount': 200,
                  'currency': 'CNY',
                  'occurredAt': '2026-12-12T00:00:00.000Z',
                },
              },
              {
                'seq': 2,
                'eventId': 'ev-hold',
                'hlc': '2026-12-12T00:00:01.000Z-0000-dev1',
                'deviceId': 'dev1',
                'entityTable': 'holdings',
                'entityUuid': 'hold-uuid-1',
                'op': 'upsert',
                'payload': {
                  'accountUuid': 'acc-uuid-1',
                  'name': '沪深300ETF',
                  'assetType': 'etf',
                  'quantity': 100,
                  'costPrice': 2.0,
                  'latestPrice': 2.1,
                  'currency': 'CNY',
                },
              },
              {
                'seq': 3,
                'eventId': 'ev-acc',
                'hlc': '2026-12-12T00:00:00.000Z-0000-dev1',
                'deviceId': 'dev1',
                'entityTable': 'accounts',
                'entityUuid': 'acc-uuid-1',
                'op': 'upsert',
                'payload': {'name': '证券账户', 'type': 'stock'},
              },
            ],
            'lastSeq': 3,
            'hasMore': false,
          });
        }
        if (req.url.path == '/api/sync/events' && req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          pushedEvent = (body['events'] as List).first as Map<String, dynamic>;
          return jsonUtf8({'accepted': 1, 'duplicates': 0, 'lastSeq': 4});
        }
        return http.Response('not found', 404);
      });

      final api = SyncApi('http://sync.local', client: client);
      final revs = await api.listRevisions();
      expect(revs!.single.bytes, 4096);

      // Seed one unsynced local event to test push payload wire field.
      await dao.recordLedgerEvent(
        eventId: 'local-ev-1',
        hlc: '2026-12-12T00:00:03.000Z-0000-local',
        deviceId: 'local',
        entityTable: 'accounts',
        entityUuid: 'acc-local-1',
        op: 'upsert',
        payloadJson: jsonEncode({'name': '本地账户', 'type': 'general'}),
        synced: false,
      );

      final eventSync = EventSyncService(
        dao,
        apiFactory: (url, token, deviceId) =>
            SyncApi(url, token: token, deviceId: deviceId, client: client),
      );
      final res = await eventSync.sync(
        target: (url: 'http://sync.local', token: null),
      );
      expect(res.ok, isTrue, reason: res.message);
      expect(pulledQuery, contains('since=0'));
      expect(pushedEvent!['entityTable'], 'accounts');
      final txns = await dao.getTransactions();
      expect(txns, hasLength(1));
      expect(txns.single.holdingId, isNotNull);
    },
  );

  test(
    'ProxyMarketDataSource matches lowercase gold/FX symbols case-insensitively',
    () async {
      final client = MockClient((req) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'quotes': [
                {
                  'symbol': 'AU99.99',
                  'ok': true,
                  'name': '黄金9999',
                  'price': 620.5,
                  'currency': 'CNY',
                },
              ],
            }),
          ),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final proxy = ServerMarketProxyClient(
        () async => (url: 'http://sync.local', token: null),
        client: client,
      );
      final fallback = _StubFallbackSource(MarketSource.sge);
      final source = ProxyMarketDataSource(
        source: MarketSource.sge,
        proxy: proxy,
        directFallback: fallback,
      );
      final quotes = await source.fetch(['au99.99']);
      expect(fallback.calls, 0);
      expect(quotes.single.isSuccess, isTrue);
      expect(quotes.single.price, closeTo(620.5, 1e-6));
    },
  );

  test(
    'intradayPortfolioProfit handles legacy liability, calibration exclusion, and isFxLinked external buy',
    () {
      final now = DateTime(2026, 12, 14, 14, 0);
      final baseline = SnapshotRow(
        date: '2026-12-13',
        currency: 'CNY',
        totalValue: 5000, // 10,000 cash - 5,000 legacy liability
        totalCost: 10000,
        liabilities: 5000,
        createdAt: DateTime(2026, 12, 13),
      );
      final cash = HoldingRow(
        id: 1,
        accountId: 1,
        name: '活期',
        assetType: AssetType.cash.storageName,
        marketSource: 'manual',
        quantity: 12000, // calibrated +2000 operating cash
        costPrice: 12000,
        latestPrice: 1,
        currency: 'CNY',
        archived: false,
        costRecorded: true,
        createdAt: now,
        updatedAt: now,
      );
      final legacyDebt = HoldingRow(
        id: 2,
        accountId: 1,
        name: '旧信用卡',
        assetType: AssetType.liability.storageName,
        marketSource: 'manual',
        quantity: 1,
        costPrice: 5000,
        latestPrice: 5000, // legacy liability balance = 5000
        currency: 'CNY',
        archived: false,
        costRecorded: true,
        createdAt: now,
        updatedAt: now,
      );
      final fxWealth = HoldingRow(
        id: 3,
        accountId: 1,
        name: '美元汇率挂钩理财',
        assetType: AssetType.bankWealth.storageName,
        marketSource: 'forex',
        symbol: 'USD',
        quantity: 1000,
        costPrice: 7.0,
        latestPrice: 7.1, // 7100 CNY already
        currency: 'USD',
        archived: false,
        costRecorded: true,
        createdAt: now,
        updatedAt: now,
      );
      final txns = [
        TransactionRow(
          id: 1,
          accountId: 1,
          holdingId: 1,
          cashTargetId: 1,
          type: TransactionType.calibration.storageName,
          quantity: 2000,
          price: 12000,
          amount: 2000,
          currency: 'CNY',
          occurredAt: now.subtract(const Duration(hours: 2)),
          costMoved: true,
          costMovedAmount: 2000,
          internalMove: false,
          updatedAt: now,
        ),
        TransactionRow(
          id: 2,
          accountId: 1,
          holdingId: 3,
          type: TransactionType.buy.storageName,
          quantity: 1000,
          price: 7.0,
          amount: 7000, // CNY principal for isFxLinked
          currency: 'USD',
          occurredAt: now.subtract(const Duration(hours: 1)),
          costMoved: false,
          internalMove: false,
          updatedAt: now,
        ),
      ];
      // Value = 12000 - 5000 + 7100 = 14100
      // External = +2000 (operating calibration) + 7000 (isFxLinked buy in CNY) = 9000
      // Profit = 14100 - 5000 - 9000 = +100
      final profit = intradayPortfolioProfit(
        baseline: baseline,
        holdings: [cash, legacyDebt, fxWealth],
        transactions: txns,
        rates: const {'USD': 7.1},
        now: now,
      );
      expect(profit, closeTo(100.0, 1e-6));
    },
  );

  test(
    'light gap backfill does not clear historySyncDirtyKey; full rebuild clears it',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final now = DateTime.now();
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '账户', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '基金',
          assetType: AssetType.mutualFund.storageName,
          marketSource: const Value('eastmoney'),
          symbol: const Value('110022'),
          quantity: const Value(100),
          costPrice: const Value(1),
          latestPrice: const Value(1),
          purchaseDate: Value(now.subtract(const Duration(days: 5))),
        ),
      );
      final svc = HistoryBackfillService(
        dao,
        sources: {MarketSource.eastmoney: _FlatHistory(1.0)},
      );
      // Initial full rebuild sets migration markers and clears dirty.
      final first = await svc.backfill(forceRebuild: true, now: now);
      expect(first.ok, isTrue);

      // Mark dirty without fullRebuild flag and simulate a 1-day gap light run.
      await dao.setSetting(historySyncDirtyKey, historyDirtySet);
      final light = await svc.backfill(forceRebuild: false, now: now);
      expect(light.ok, isTrue);
      expect(
        await dao.getSetting(historySyncDirtyKey),
        historyDirtySet,
        reason: 'Light backfill must not clear dirty flag for older days',
      );

      final full = await svc.backfill(forceRebuild: true, now: now);
      expect(full.ok, isTrue);
      expect(await dao.getSetting(historySyncDirtyKey), historyDirtyClear);
    },
  );

  test('RangeStats.annualized guards Infinity and NiceAxis keeps tiny steps', () {
    const extreme = RangeStats(
      startValue: 100,
      endValue: 1000, // 10^365 overflows IEEE 754 double to Infinity
      startCost: 100,
      endCost: 100,
      days: 1,
    );
    expect(extreme.annualized, isNull);

    final tiny = NiceAxis.ticks(0.0, 0.004);
    expect(tiny.ticks.last, greaterThan(0));
    expect(tiny.decimals, greaterThanOrEqualTo(3));
  });

  testWidgets(
    'BalanceCalibrationSheet submits with off-screen rows and does not round untouched >2-decimal holdings',
    (tester) async {
      tester.view.physicalSize = const Size(390, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '现金账户', type: 'cash'),
      );
      final ids = <int>[];
      for (var i = 0; i < 14; i++) {
        ids.add(
          await dao.createHolding(
            HoldingsCompanion.insert(
              id: Value(i + 1),
              accountId: accId,
              name: '资金池 $i',
              assetType: AssetType.cash.storageName,
              quantity: Value(i == 1 ? 1000.1234 : 1000.0 + i),
              costPrice: Value(i == 1 ? 1000.1234 : 1000.0 + i),
              purchaseDate: Value(
                DateTime.now().subtract(const Duration(days: 5)),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            historySyncProvider.overrideWith((ref) => null),
            cnyRatesProvider.overrideWith((ref) async => const {}),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showBalanceCalibrationSheet(context),
                  child: const Text('打开校准'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('打开校准'));
      await tester.pumpAndSettle();

      // Edit the first visible row ('资金池 0', id = 1); bottom rows are
      // off-screen and '资金池 1' (id = 2) has 4 decimals and stays untouched.
      await tester.enterText(find.byType(TextField).first, '1500');
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认校准'));
      await tester.pumpAndSettle();

      expect((await dao.getHolding(ids[0]))!.quantity, closeTo(1500, 1e-6));
      // Untouched >2-decimal holding must remain 1000.1234 (not rounded to 1000.12).
      expect((await dao.getHolding(ids[1]))!.quantity, closeTo(1000.1234, 1e-6));
      // Only 1 calibration transaction should exist.
      final txns = await dao.getTransactions();
      expect(txns, hasLength(1));
      expect(txns.single.holdingId, ids[0]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets(
    'InstrumentDetailPage avoids double FX conversion for isFxLinked wealth and masks cost in privacy mode',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime(2026, 12, 14);
      final account = AccountRow(
        id: 1,
        name: '银行账户',
        type: 'bank',
        currency: 'CNY',
        createdAt: now,
        updatedAt: now,
      );
      final h = HoldingRow(
        id: 1,
        accountId: 1,
        name: '美元汇率挂钩理财',
        assetType: AssetType.bankWealth.storageName,
        marketSource: 'forex',
        symbol: 'USD',
        quantity: 10000,
        costPrice: 7.0,
        latestPrice: 7.1,
        currency: 'USD',
        archived: false,
        costRecorded: true,
        createdAt: now,
        updatedAt: now,
      );
      final key = instrumentKeyForHolding(h);

      final container = ProviderContainer(
        overrides: [
          hideAmountsProvider.overrideWith((ref) => false),
          holdingsProvider.overrideWith((ref) => Stream.value([h])),
          accountsProvider.overrideWith((ref) => Stream.value([account])),
          transactionsProvider.overrideWith((ref) => Stream.value(const [])),
          snapshotsProvider.overrideWith((ref) => Stream.value(const [])),
          historySyncProvider.overrideWith((ref) => null),
          cnyRatesProvider.overrideWith((ref) async => const {'USD': 7.1}),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: InstrumentDetailPage(instrumentKey: key),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Market value must be 71,000.00 (NOT 504,100.00), and no bogus FX attribution card.
      expect(find.text('未找到该标的持仓'), findsNothing);
      expect(find.textContaining('71,000.00'), findsWidgets);
      expect(find.textContaining('504,100'), findsNothing);
      expect(find.textContaining('外币收益双归因'), findsNothing);

      // Privacy mode must mask trade unit cost too.
      container.read(hideAmountsProvider.notifier).state = true;
      await tester.pump();
      expect(find.textContaining('71,000.00'), findsNothing);
      expect(find.text('7'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets(
    'KlinePage reloads header bars when switching symbols in intraday mode and formats negative change cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final stub = _StubKlineSource();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: KlinePage(initialSymbol: 'sh000001', source: stub),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3,274.5'), findsOneWidget);
      expect(find.textContaining('-25.5  -'), findsOneWidget);

      await tester.tap(find.text('分时'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('深证成指'));
      await tester.pumpAndSettle();

      expect(stub.requestedIntradaySymbols, contains('sz399001'));
      expect(stub.requestedBarSymbols, contains('sz399001'));
      expect(find.text('10,474.5'), findsWidgets);
    },
  );

  testWidgets(
    'DayEarningsPanel and CategoryEarningsPage render synchronously without loading flicker on open or live price ticks',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = AppDatabase(NativeDatabase.memory());
      final dao = AssetDao(db);
      final today = DateUtils.dateOnly(DateTime.now());
      final yesterday = DateTime(today.year, today.month, today.day - 1);
      late final int etfId;
      await tester.runAsync(() async {
        final accId = await dao.createAccount(
          AccountsCompanion.insert(name: '证券账户', type: 'stock'),
        );
        etfId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accId,
            name: '黄金ETF',
            assetType: AssetType.etf.storageName,
            symbol: const Value('sh518880'),
            marketSource: const Value('sina'),
            quantity: const Value(1000),
            costPrice: const Value(6.0),
            latestPrice: const Value(6.2),
          ),
        );
        await dao.upsertSnapshot(
          SnapshotsCompanion.insert(
            date: todayKey(yesterday),
            totalValue: 6100,
            totalCost: 6000,
            holdingValues: Value(
              encodeHoldingValues([
                DayHoldingValue(
                  holdingId: etfId,
                  name: '黄金ETF',
                  type: AssetType.etf,
                  value: 6100,
                  cost: 6000,
                  liability: false,
                ),
              ]),
            ),
          ),
        );
        await dao.upsertSnapshot(
          SnapshotsCompanion.insert(
            date: todayKey(today),
            totalValue: 6200,
            totalCost: 6000,
            holdingValues: Value(
              encodeHoldingValues([
                DayHoldingValue(
                  holdingId: etfId,
                  name: '黄金ETF',
                  type: AssetType.etf,
                  value: 6200,
                  cost: 6000,
                  liability: false,
                ),
              ]),
            ),
          ),
        );
      });

      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          historySyncProvider.overrideWith((ref) => null),
          hideAmountsProvider.overrideWith((ref) => false),
          cnyRatesProvider.overrideWith((ref) async => const {}),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await tester.runAsync(db.close);
      });

      // Warm up upstream streams (mirroring PortfolioPage already mounted).
      late final ProviderSubscription<AsyncValue<List<SnapshotRow>>> sSub;
      late final ProviderSubscription<AsyncValue<List<HoldingRow>>> hSub;
      late final ProviderSubscription<AsyncValue<List<TransactionRow>>> tSub;
      late final ProviderSubscription<AsyncValue<StructuralHoldings>> stSub;
      var structureNotifications = 0;
      await tester.runAsync(() async {
        sSub = container.listen(snapshotsProvider, (_, _) {});
        hSub = container.listen(holdingsProvider, (_, _) {});
        tSub = container.listen(transactionsProvider, (_, _) {});
        await container.read(snapshotsProvider.future);
        await container.read(holdingsProvider.future);
        await container.read(transactionsProvider.future);
        stSub = container.listen(holdingsStructureProvider, (_, _) {
          structureNotifications++;
        });
      });

      // 1. DayEarningsPanel must render holding row synchronously on frame 0
      //    (zero CircularProgressIndicator flash).
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(body: DayEarningsPanel(date: today)),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('黄金ETF'), findsOneWidget);

      // Simulate live price tick: structure provider must NOT fire and panel
      // must keep showing the holding without flashing a spinner.
      await tester.runAsync(() async {
        await dao.updateHoldingPrice(etfId, 6.35);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      expect(structureNotifications, 0);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('黄金ETF'), findsOneWidget);

      // 2. CategoryEarningsPage must also render synchronously on frame 0
      //    without flashing a spinner, and stay steady across live price ticks.
      final period = (
        from: todayKey(DateTime(today.year, today.month)),
        to: todayKey(today),
      );
      expect(container.read(categoryEarningsProvider(period)).hasValue, isTrue);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const CategoryEarningsPage(
              initialCategory: AssetCategory.equity,
            ),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('权益'), findsWidgets);

      await tester.runAsync(() async {
        await dao.updateHoldingPrice(etfId, 6.40);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      expect(structureNotifications, 0);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('权益'), findsWidgets);

      stSub.close();
      sSub.close();
      hSub.close();
      tSub.close();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
