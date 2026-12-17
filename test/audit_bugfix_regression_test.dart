import 'dart:convert';

import 'package:asset_tracker/app/category_earnings_provider.dart';
import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/analysis_keys.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/core/market_session.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/cash_flow_adjustments.dart';
import 'package:asset_tracker/domain/credit_card_cycle.dart';
import 'package:asset_tracker/domain/earnings_breakdown.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/instrument_registry.dart';
import 'package:asset_tracker/domain/nice_ticks.dart';
import 'package:asset_tracker/domain/performance_metrics.dart';
import 'package:asset_tracker/domain/portfolio_calculator.dart';
import 'package:asset_tracker/domain/portfolio_intraday.dart';
import 'package:asset_tracker/domain/product_monthly_earnings.dart';
import 'package:asset_tracker/domain/range_stats.dart';
import 'package:asset_tracker/domain/risk_snapshot_validation.dart';
import 'package:asset_tracker/domain/smooth_history.dart';
import 'package:asset_tracker/domain/tracking_series.dart';
import 'package:asset_tracker/domain/trade_stats.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/services/backup_service.dart';
import 'package:asset_tracker/services/csv_export.dart';
import 'package:asset_tracker/services/history_backfill_service.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/kline_source.dart';
import 'package:asset_tracker/services/market/market_data_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/services/market/server_market_proxy.dart';
import 'package:asset_tracker/services/market/sina_source.dart';
import 'package:asset_tracker/services/market/tencent_quote_source.dart';
import 'package:asset_tracker/services/portfolio_analysis_service.dart';
import 'package:asset_tracker/sync/event_sync_service.dart';
import 'package:asset_tracker/sync/sync_api.dart';
import 'package:asset_tracker/sync/sync_service.dart';
import 'package:asset_tracker/ui/components/day_earnings_panel.dart';
import 'package:asset_tracker/ui/pages/assets/balance_calibration_sheet.dart';
import 'package:asset_tracker/ui/pages/assets/instrument_detail_page.dart';
import 'package:asset_tracker/ui/pages/calendar/product_earnings_calendar_page.dart';
import 'package:asset_tracker/ui/pages/markets/kline_page.dart';
import 'package:asset_tracker/ui/pages/stats/category_earnings_page.dart';
import 'package:asset_tracker/ui/pages/transaction_dialogs.dart';
import 'package:asset_tracker/ui/tokens.dart';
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
  final fetchedSymbols = <String>[];

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) async {
    calls++;
    fetchedSymbols.addAll(symbols);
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

  test(
    'SyncService.forcePullFromRemote leaves no stale tombstones so subsequent sync preserves restored rows',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      // Seed local rows that exist before rollback.
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '本地账户', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '本地持仓',
          assetType: 'cash',
          quantity: const Value(5000),
          costPrice: const Value(5000),
          latestPrice: const Value(1),
        ),
      );

      // Remote rollback revision carries an older timestamp than "now".
      final older = DateTime.utc(2026, 12, 1, 8, 0).toIso8601String();
      var remoteSnapshot = <String, dynamic>{
        'accounts': [
          {
            'id': accId,
            'name': '回滚后的账户',
            'type': 'general',
            'currency': 'CNY',
            'note': null,
            'createdAt': older,
            'updatedAt': older,
          },
        ],
        'holdings': [
          {
            'id': 1,
            'accountId': accId,
            'name': '回滚后的持仓',
            'assetType': 'cash',
            'marketSource': 'manual',
            'symbol': null,
            'quantity': 2000.0,
            'costPrice': 2000.0,
            'costRecorded': true,
            'latestPrice': 1.0,
            'costFxRate': null,
            'purchaseDate': null,
            'riskLevel': null,
            'categoryOverride': null,
            'currency': 'CNY',
            'note': null,
            'archived': false,
            'createdAt': older,
            'updatedAt': older,
          },
        ],
        'transactions': <dynamic>[],
        'snapshots': <dynamic>[],
        'alertRules': <dynamic>[],
      };
      var remoteTombstones = <dynamic>[];
      var rev = 3;

      final client = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/api/sync') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'rev': rev,
                'snapshot': remoteSnapshot,
                'tombstones': remoteTombstones,
              }),
            ),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.method == 'PUT' && req.url.path == '/api/sync') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          remoteSnapshot = Map<String, dynamic>.from(body['snapshot'] as Map);
          remoteTombstones = List<dynamic>.from(body['tombstones'] as List);
          rev++;
          return http.Response.bytes(
            utf8.encode(jsonEncode({'ok': true, 'rev': rev})),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });

      final sync = SyncService(
        dao,
        apiFactory: (url, token) => SyncApi(url, token: token, client: client),
      );
      final pulled = await sync.forcePullFromRemote(
        target: (url: 'http://sync.local', token: null),
      );
      expect(pulled.ok, isTrue, reason: pulled.message);
      expect(await dao.getTombstones(), isEmpty);
      expect((await dao.getHoldings()).single.name, '回滚后的持仓');

      // Subsequent normal LWW sync must keep the restored rows instead of
      // deleting them via minted local tombstones.
      await dao.setSetting(SyncSettingsKeys.serverUrl, 'http://sync.local');
      final next = await sync.sync();
      expect(next.ok, isTrue, reason: next.message);
      final holdings = await dao.getHoldings();
      expect(holdings, hasLength(1));
      expect(holdings.single.name, '回滚后的持仓');
      expect(holdings.single.quantity, closeTo(2000, 1e-6));
    },
  );

  test(
    'EventSyncService does not advance pull cursor past concurrent remote events on push',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      await dao.recordLedgerEvent(
        eventId: 'local-ev-push',
        hlc: '2026-12-15T01:00:00.000Z-0000-local',
        deviceId: 'local',
        entityTable: 'accounts',
        entityUuid: 'acc-local-only',
        op: 'upsert',
        payloadJson: jsonEncode({'name': '本地', 'type': 'general'}),
        synced: false,
      );

      final seenSince = <String>[];
      var pullCount = 0;
      final client = MockClient((req) async {
        http.Response jsonUtf8(Object data) => http.Response.bytes(
          utf8.encode(jsonEncode(data)),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
        if (req.method == 'GET' && req.url.path == '/api/sync/events') {
          seenSince.add(req.url.queryParameters['since'] ?? '');
          pullCount++;
          if (pullCount == 1) {
            return jsonUtf8({
              'events': [
                {
                  'seq': 1,
                  'eventId': 'remote-ev-1',
                  'entityTable': 'accounts',
                  'entityUuid': 'acc-r1',
                  'op': 'upsert',
                  'payload': {'name': '远端1', 'type': 'general'},
                  'hlc': '2026-12-15T00:00:01.000Z-0000-r',
                  'deviceId': 'r',
                },
              ],
              'lastSeq': 1,
            });
          }
          // Second sync returns seq 2 that arrived concurrently before push got seq 3.
          return jsonUtf8({
            'events': [
              {
                'seq': 2,
                'eventId': 'remote-ev-2',
                'entityTable': 'accounts',
                'entityUuid': 'acc-r2',
                'op': 'upsert',
                'payload': {'name': '并发远端2', 'type': 'general'},
                'hlc': '2026-12-15T00:00:02.000Z-0000-r',
                'deviceId': 'r',
              },
            ],
            'lastSeq': 3,
          });
        }
        if (req.method == 'POST' && req.url.path == '/api/sync/events') {
          // Concurrent remote event got seq 2, our pushed event got seq 3.
          return jsonUtf8({'accepted': 1, 'duplicates': 0, 'lastSeq': 3});
        }
        return http.Response('not found', 404);
      });

      final eventSync = EventSyncService(
        dao,
        apiFactory: (url, token, deviceId) =>
            SyncApi(url, token: token, deviceId: deviceId, client: client),
      );
      final r1 = await eventSync.sync(
        target: (url: 'http://sync.local', token: null),
      );
      expect(r1.ok, isTrue, reason: r1.message);
      // Cursor must remain at pulled seq 1, NOT jump to push's lastSeq 3.
      expect(await dao.getSetting(SyncSettingsKeys.lastEventSeq), '1');

      final r2 = await eventSync.sync(
        target: (url: 'http://sync.local', token: null),
      );
      expect(r2.ok, isTrue, reason: r2.message);
      expect(seenSince, ['0', '1']);
      expect(
        (await dao.getAccounts()).map((a) => a.name),
        containsAll(['远端1', '并发远端2']),
      );
    },
  );

  test(
    'operating cash calibration withdrawing accumulated gain yields zero fake loss',
    () {
      final now = DateTime(2026, 12, 14, 15, 0);
      // Yesterday: 余额宝 value=10200 (cost=10000, accumulated gain=+200).
      final yesterday = SnapshotRow(
        date: '2026-12-13',
        currency: 'CNY',
        totalValue: 10200,
        totalCost: 10000,
        liabilities: 0,
        holdingValues: encodeHoldingValues([
          const DayHoldingValue(
            holdingId: 1,
            name: '余额宝',
            type: AssetType.cash,
            value: 10200,
            cost: 10000,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 12, 13, 23),
      );
      // Today: calibrated down by -1000 (cost fell proportionally by -980.39,
      // so balance=9200, cost=9019.61). True intraday market profit is 0.
      const costDelta = -1000.0 * (10000.0 / 10200.0);
      final cash = HoldingRow(
        id: 1,
        accountId: 1,
        name: '余额宝',
        assetType: AssetType.cash.storageName,
        marketSource: 'manual',
        quantity: 9200,
        costPrice: 10000 + costDelta,
        latestPrice: 1,
        currency: 'CNY',
        archived: false,
        costRecorded: true,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: now,
      );
      final today = SnapshotRow(
        date: '2026-12-14',
        currency: 'CNY',
        totalValue: 9200,
        totalCost: 10000 + costDelta,
        liabilities: 0,
        holdingValues: encodeHoldingValues([
          DayHoldingValue(
            holdingId: 1,
            name: '余额宝',
            type: AssetType.cash,
            value: 9200,
            cost: 10000 + costDelta,
            liability: false,
          ),
        ]),
        createdAt: now,
      );
      final calib = TransactionRow(
        id: 10,
        accountId: 1,
        holdingId: 1,
        cashSourceId: 1,
        type: TransactionType.calibration.storageName,
        quantity: -1000,
        price: 9200,
        amount: 1000,
        currency: 'CNY',
        occurredAt: now.subtract(const Duration(hours: 1)),
        costMoved: true,
        costMovedAmount: costDelta,
        internalMove: false,
        updatedAt: now,
      );

      final adj = cashFlowAdjustmentsBetween(
        yesterday,
        today,
        transactions: [calib],
      );
      expect(adj.verified, isTrue);
      final rawDiff =
          (today.totalValue - today.totalCost) -
          (yesterday.totalValue - yesterday.totalCost);
      expect(rawDiff + adj.total, closeTo(0.0, 1e-6));

      final intraday = intradayPortfolioProfit(
        baseline: yesterday,
        holdings: [cash],
        transactions: [calib],
        rates: const {},
        now: now,
      );
      expect(intraday, closeTo(0.0, 1e-6));
    },
  );

  test(
    'SmoothHistoryCalculator.sharePriceSeries anchors at purchaseDate when manualNavHistory is empty',
    () {
      final holding = HoldingRow(
        id: 1,
        accountId: 1,
        name: '稳健理财',
        assetType: AssetType.bankWealth.storageName,
        marketSource: 'manual',
        quantity: 1000,
        costPrice: 1.0,
        latestPrice: 1.1,
        currency: 'CNY',
        archived: false,
        costRecorded: true,
        purchaseDate: DateTime(2026, 12, 5),
        createdAt: DateTime(2026, 12, 5),
        updatedAt: DateTime(2026, 12, 15),
      );
      final series = const SmoothHistoryCalculator().sharePriceSeries(
        holding,
        DateTime(2026, 1, 1), // far earlier than purchaseDate
        DateTime(2026, 12, 15),
      );
      // On purchaseDate (Dec 5), price must be costPrice (1.0), not partway up.
      expect(series(DateTime(2026, 12, 5)), closeTo(1.0, 1e-6));
      // Halfway (Dec 10) between Dec 5 and Dec 15 -> geometric midpoint sqrt(1.1).
      expect(
        series(DateTime(2026, 12, 10)),
        closeTo(geometricInterpolate(1.0, 1.1, 5, 10), 1e-6),
      );
      // Today (Dec 15) -> 1.10.
      expect(series(DateTime(2026, 12, 15)), closeTo(1.10, 1e-6));
    },
  );

  test(
    'recordRepayment pairs pre-repayment calibration so remove() reverses both atomically and rejects backdated unbilled',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final service = TransactionService(dao);

      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '储蓄卡',
          assetType: 'savings',
          quantity: const Value(10000),
          costPrice: const Value(10000),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );
      final cardId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '信用卡',
          assetType: 'liability',
          quantity: const Value(1000),
          costPrice: const Value(1),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );

      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
      final rejected = await service.recordRepayment(
        accountId: accId,
        sourceHoldingId: cashId,
        liabilityHoldingId: cardId,
        amount: 2000,
        remainingUnbilled: 500,
        occurredAt: yesterday,
      );
      expect(rejected.ok, isFalse);

      // Today's repayment with unbilled creates paired calibration + transferOut.
      final res = await service.recordRepayment(
        accountId: accId,
        sourceHoldingId: cashId,
        liabilityHoldingId: cardId,
        amount: 2000,
        remainingUnbilled: 500,
        occurredAt: DateTime(now.year, now.month, now.day, 10),
      );
      expect(res.ok, isTrue, reason: res.message);
      expect((await dao.getHolding(cashId))!.quantity, closeTo(8000, 1e-6));
      expect((await dao.getHolding(cardId))!.quantity, closeTo(500, 1e-6));
      final txns = await dao.getTransactions();
      expect(txns, hasLength(2));
      expect(txns.every((t) => t.redemptionGroup!.startsWith('repay:')), isTrue);

      // Deleting the repayment leg must atomically undo the paired calibration too.
      final transferRow = txns.firstWhere((t) => t.type == 'transfer_out');
      final removed = await service.remove(transferRow.id);
      expect(removed.ok, isTrue, reason: removed.message);
      expect(await dao.getTransactions(), isEmpty);
      expect((await dao.getHolding(cashId))!.quantity, closeTo(10000, 1e-6));
      expect((await dao.getHolding(cardId))!.quantity, closeTo(1000, 1e-6));
    },
  );

  test(
    'hasRepaymentForDueCycle ignores opening debt and avoids overlap when statementDay == repaymentDay',
    () {
      final openingDebt = TransactionRow(
        id: 1,
        accountId: 1,
        holdingId: 10,
        cashTargetId: 10,
        type: 'transfer_in',
        amount: 3000,
        currency: 'CNY',
        occurredAt: DateTime(2026, 12, 10),
        costMoved: false,
        internalMove: false,
        opensHolding: true,
        updatedAt: DateTime(2026, 12, 10),
      );
      expect(
        hasRepaymentForDueCycle(
          [openingDebt],
          liabilityId: 10,
          dueDate: DateTime(2026, 12, 15),
          statementDay: 15,
        ),
        isFalse,
      );

      // Statement day == repayment day (15th): a repayment on Dec 15 counts for
      // Dec 15 cycle, NOT for Jan 15 cycle.
      final decRepay = TransactionRow(
        id: 2,
        accountId: 1,
        cashSourceId: 1,
        cashTargetId: 10,
        type: 'transfer_out',
        amount: 3000,
        currency: 'CNY',
        occurredAt: DateTime.utc(2026, 12, 15, 2, 0),
        costMoved: true,
        internalMove: false,
        updatedAt: DateTime.utc(2026, 12, 15, 2, 0),
      );
      expect(
        hasRepaymentForDueCycle(
          [decRepay],
          liabilityId: 10,
          dueDate: DateTime(2026, 12, 15),
          statementDay: 15,
        ),
        isTrue,
      );
      expect(
        hasRepaymentForDueCycle(
          [decRepay],
          liabilityId: 10,
          dueDate: DateTime(2027, 1, 15),
          statementDay: 15,
        ),
        isFalse,
      );
    },
  );

  test(
    'loadAnalysisConnection falls back to sync server when analysisServerUrlKey is blank',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      await dao.setSetting(SyncSettingsKeys.serverUrl, 'https://sync.example.com');
      await dao.setSetting(SyncSettingsKeys.token, 'sync-secret');
      await dao.setSetting(analysisServerUrlKey, '   ');
      await dao.setSetting(analysisServerTokenKey, '');

      final conn = await loadAnalysisConnection(dao);
      expect(conn.url, 'https://sync.example.com');
      expect(conn.token, 'sync-secret');
    },
  );

  test(
    'TencentQuoteSource infers USD/HKD currencies and matches bare US response keys',
    () async {
      final client = MockClient((req) async {
        final fields = List.filled(34, '0');
        fields[1] = 'Test';
        fields[3] = '150.25';
        fields[4] = '148.00';
        fields[30] = '2026-12-15 16:00:00';
        fields[31] = '2.25';
        fields[32] = '1.52';
        return http.Response.bytes(
          utf8.encode(
            'v_usAAPL="${fields.join('~')}";v_hk00700="${fields.join('~')}";',
          ),
          200,
        );
      });
      final quotes = await TencentQuoteSource(
        client: client,
      ).fetch(['usAAPL.OQ', 'hk00700']);
      expect(quotes[0].isSuccess, isTrue);
      expect(quotes[0].currency, 'USD');
      expect(quotes[1].isSuccess, isTrue);
      expect(quotes[1].currency, 'HKD');
    },
  );

  testWidgets(
    'InstrumentDetailPage shows positive interest calibration as red + and negative calibration as green -',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(() async => tester.runAsync(db.close));
      final dao = AssetDao(db);

      late int holdingId;
      late HoldingRow holding;
      await tester.runAsync(() async {
        final accId = await dao.createAccount(
          AccountsCompanion.insert(name: '支付宝', type: 'general'),
        );
        holdingId = await dao.createHolding(
          HoldingsCompanion.insert(
            accountId: accId,
            name: '余额宝',
            assetType: 'cash',
            marketSource: const Value('manual'),
            quantity: const Value(10000),
            costPrice: const Value(10000),
            latestPrice: const Value(1),
            currency: const Value('CNY'),
          ),
        );
        final svc = TransactionService(dao);
        await svc.calibrateBalances([
          BalanceCalibrationInput(
            holdingId: holdingId,
            newBalance: 10012.34,
            isOperating: false,
            note: '余额校准（结息/收益）',
          ),
        ]);
        await svc.calibrateBalances([
          BalanceCalibrationInput(
            holdingId: holdingId,
            newBalance: 9962.34,
            isOperating: true,
            note: '余额校准（日常收支）',
          ),
        ]);
        holding = (await dao.getHolding(holdingId))!;
      });

      final theme = AppTheme.dark();
      final palette = theme.extension<AppPalette>()!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            hideAmountsProvider.overrideWith((ref) => false),
            cnyRatesProvider.overrideWith((ref) async => const {}),
            priceCacheProvider.overrideWith((ref) async => const {}),
          ],
          child: MaterialApp(
            theme: theme,
            home: InstrumentDetailPage(
              instrumentKey: instrumentKeyForHolding(holding),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final posFinder = find.text('+¥12.34');
      final negFinder = find.text('-¥50.00');
      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(posFinder, findsOneWidget);
      expect(negFinder, findsOneWidget);
      expect(tester.widget<Text>(posFinder).style?.color, palette.up);
      expect(tester.widget<Text>(negFinder).style?.color, palette.down);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  test(
    'buildHoldingSetTrackingSeries applies cross-holding transfer adjustments and keeps day-1 profit',
    () {
      // Day 1: only cash (id=1) exists with value=10200, cost=10000 (+200 gain).
      // Day 2: user buys ETF (id=2) with 10200 from cash (costMoved=10000),
      // and ETF rises by +50 to 10250 by close.
      final d1 = SnapshotRow(
        date: '2026-12-01',
        currency: 'CNY',
        totalValue: 10200,
        totalCost: 10000,
        liabilities: 0,
        holdingValues: encodeHoldingValues([
          const DayHoldingValue(
            holdingId: 1,
            name: '余额宝',
            type: AssetType.cash,
            value: 10200,
            cost: 10000,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 12, 1, 20),
      );
      final d2 = SnapshotRow(
        date: '2026-12-02',
        currency: 'CNY',
        totalValue: 10250,
        totalCost: 10000,
        liabilities: 0,
        holdingValues: encodeHoldingValues([
          const DayHoldingValue(
            holdingId: 1,
            name: '余额宝',
            type: AssetType.cash,
            value: 0,
            cost: 0,
            liability: false,
          ),
          const DayHoldingValue(
            holdingId: 2,
            name: '沪深300ETF',
            type: AssetType.etf,
            value: 10250,
            cost: 10000,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 12, 2, 20),
      );
      final buy = TransactionRow(
        id: 1,
        accountId: 1,
        holdingId: 2,
        cashSourceId: 1,
        type: TransactionType.buy.storageName,
        quantity: 2500,
        price: 4.08,
        amount: 10200,
        currency: 'CNY',
        occurredAt: DateTime(2026, 12, 2, 10),
        costMoved: true,
        costMovedAmount: 10000,
        internalMove: false,
        updatedAt: DateTime(2026, 12, 2, 10),
      );

      // ETF subset {2} must get adjustment -200 (carried gain from cash) so
      // day-1 profit = (10250 - 10000) - 200 = +50 (NOT +250, NOT wiped to 0).
      final etfSeries = buildHoldingSetTrackingSeries(
        snapshots: [d1, d2],
        holdingIds: const {2},
        transactions: [buy],
      );
      expect(etfSeries, hasLength(1));
      expect(etfSeries.single.dailyProfit, closeTo(50.0, 1e-6));

      // Cash subset {1} must get adjustment +200 so day-2 profit = 0 (NOT -200).
      final cashSeries = buildHoldingSetTrackingSeries(
        snapshots: [d1, d2],
        holdingIds: const {1},
        transactions: [buy],
      );
      expect(cashSeries, hasLength(2));
      expect(cashSeries[1].dailyProfit, closeTo(0.0, 1e-6));
    },
  );

  test(
    'BackupService.importJson refreshes snapshot createdAt, clears ledger events, and round-trips performance settings',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final backup = BackupService(dao);

      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '现金',
          assetType: 'cash',
          quantity: const Value(1000),
          costPrice: const Value(1000),
          latestPrice: const Value(1),
        ),
      );
      final oldSnapTime = DateTime(2026, 1, 2, 16);
      await dao.upsertSnapshot(
        SnapshotsCompanion.insert(
          date: '2026-01-02',
          totalValue: 1000,
          totalCost: 1000,
          createdAt: Value(oldSnapTime),
        ),
      );
      await dao.setSetting(performanceStartDateSettingKey, '2026-01-01');
      await dao.setSetting(riskFreeRateSettingKey, '0.025');
      final exported = await backup.exportJson();

      // Seed stale pre-restore event log & cursor.
      await dao.recordLedgerEvent(
        eventId: 'stale-ev-1',
        hlc: '2026-12-15T00:00:00.000Z-0000-dev',
        deviceId: 'dev',
        entityTable: 'accounts',
        entityUuid: 'acc-stale',
        op: 'upsert',
        payloadJson: '{}',
        synced: false,
      );
      await dao.setSetting(SyncSettingsKeys.lastEventSeq, '42');
      await dao.deleteSetting(performanceStartDateSettingKey);
      await dao.deleteSetting(riskFreeRateSettingKey);

      final res = await backup.importJson(exported);
      expect(res.ok, isTrue, reason: res.message);
      expect(await dao.getLedgerEvents(), isEmpty);
      expect(await dao.getSetting(SyncSettingsKeys.lastEventSeq), isNull);
      expect(
        await dao.getSetting(performanceStartDateSettingKey),
        '2026-01-01',
      );
      expect(await dao.getSetting(riskFreeRateSettingKey), '0.025');
      final restoredSnap = (await dao.getSnapshots()).single;
      expect(restoredSnap.createdAt.isAfter(oldSnapTime), isTrue);
    },
  );

  test(
    'CsvExport.transactionsDetailed preserves source and target holdings for transfers and repayments',
    () {
      final now = DateTime(2026, 12, 15, 10);
      final repay = TransactionRow(
        id: 1,
        accountId: 1,
        holdingId: null,
        cashSourceId: 10,
        cashTargetId: 20,
        type: TransactionType.transferOut.storageName,
        amount: 3000,
        currency: 'CNY',
        occurredAt: now,
        note: '招行还款',
        costMoved: true,
        internalMove: false,
        updatedAt: now,
      );
      final csv = const CsvExport().transactionsDetailed(
        [repay],
        {10: '招行储蓄卡', 20: '招行信用卡'},
        {1: '招行'},
      );
      final dataRow = csv.trimRight().split('\n')[1];
      expect(dataRow, contains('"招行储蓄卡"'));
      expect(dataRow, contains('"招行信用卡"'));
    },
  );

  test(
    'ProxyMarketDataSource chunks >80 symbols and preserves requested symbol casing',
    () async {
      final requestCounts = <int>[];
      final client = MockClient((req) async {
        final syms = (req.url.queryParameters['symbols'] ?? '').split(',');
        requestCounts.add(syms.length);
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'quotes': [
                for (final s in syms)
                  {
                    'symbol': s.toUpperCase(),
                    'ok': true,
                    'name': s,
                    'price': 10.0,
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
      final source = ProxyMarketDataSource(
        source: MarketSource.sina,
        proxy: proxy,
        directFallback: _StubFallbackSource(MarketSource.sina),
      );
      final requested = [for (var i = 0; i < 95; i++) 'sh600${i.toString().padLeft(3, '0')}'];
      final quotes = await source.fetch(requested);
      expect(requestCounts, [80, 15]);
      expect(quotes, hasLength(95));
      expect(quotes.first.symbol, 'sh600000');
      expect(quotes.last.symbol, 'sh600094');
    },
  );

  test(
    'isHoldingMarketActive uses US DST in 2027+ fallback and MarketService skips archived/isFxLinked FX fetches',
    () async {
      // 2027-07-06 (Tue) is US EDT (UTC-4): 13:30 UTC == 09:30 EDT (open),
      // 20:05 UTC == 16:05 EDT (closed, whereas hardcoded UTC-5 would say 15:05 open).
      expect(
        isHoldingMarketActive(
          DateTime.utc(2027, 7, 6, 13, 30),
          source: MarketSource.sina,
          symbol: 'usAAPL',
          currency: 'USD',
        ),
        isTrue,
      );
      expect(
        isHoldingMarketActive(
          DateTime.utc(2027, 7, 6, 20, 5),
          source: MarketSource.sina,
          symbol: 'usAAPL',
          currency: 'USD',
        ),
        isFalse,
      );

      // MarketService must skip archived holdings & isFxLinked USD wealth FX lookups.
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '归档美股',
          assetType: 'stock',
          marketSource: const Value('sina'),
          symbol: const Value('usAAPL'),
          quantity: const Value(10),
          costPrice: const Value(200),
          latestPrice: const Value(210),
          currency: const Value('USD'),
          archived: const Value(true),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '美元挂钩理财',
          assetType: 'bank_wealth',
          marketSource: const Value('forex'),
          symbol: const Value('USD'),
          quantity: const Value(1000),
          costPrice: const Value(7.1),
          latestPrice: const Value(7.2),
          currency: const Value('USD'),
        ),
      );

      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '港币活期',
          assetType: 'savings',
          marketSource: const Value('manual'),
          quantity: const Value(500),
          costPrice: const Value(1),
          latestPrice: const Value(1),
          currency: const Value('hkd'),
        ),
      );

      final sinaStub = _StubFallbackSource(MarketSource.sina);
      final fxStub = _StubFallbackSource(MarketSource.forex);
      final service = MarketService(
        dao,
        sources: {MarketSource.sina: sinaStub, MarketSource.forex: fxStub},
      );
      final res = await service.refreshAll();
      expect(res.failed, 0);
      expect(sinaStub.calls, 0);
      // Only the active non-isFxLinked HKD holding triggers an FX fetch (uppercased);
      // archived USD stock and isFxLinked USD bank wealth are skipped.
      expect(fxStub.calls, 1);
      expect(fxStub.fetchedSymbols, ['HKD']);

      // SinaSource rejects Infinity prices.
      final infClient = MockClient(
        (_) async => http.Response(
          'var hq_str_sh600519="茅台,100,100,Infinity,${List.filled(30, '0').join(',')}";',
          200,
        ),
      );
      final infQuotes = await SinaSource(client: infClient).fetch(['sh600519']);
      expect(infQuotes.single.isSuccess, isFalse);
    },
  );

  test(
    'Scheme A cash-credited sell with fees keeps cash P/L-neutral and attributes realized gain to stock',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final service = TransactionService(dao);
      final acc = await dao.createAccount(
        AccountsCompanion.insert(name: '券商', type: 'broker'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '现金账户',
          assetType: AssetType.cash.storageName,
          quantity: const Value(2000),
          costPrice: const Value(2000),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );
      final stockId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '测试股票',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh600000'),
          quantity: const Value(0),
          costPrice: const Value(0),
          latestPrice: const Value(12),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );

      // Buy 100 @ 10 + fee 5 = 1005 -> diluted unit cost = 10.05, cash 1:1.
      final buyRes = await service.record(
        accountId: acc,
        holdingId: stockId,
        type: TransactionType.buy,
        quantity: 100,
        price: 10,
        amount: 1005,
        cashSourceId: cashId,
        occurredAt: DateTime(2026, 1, 2, 10),
      );
      expect(buyRes.ok, isTrue, reason: buyRes.message);
      var cash = (await dao.getHolding(cashId))!;
      var stock = (await dao.getHolding(stockId))!;
      expect(cash.quantity, closeTo(995, 1e-6));
      expect(cash.costPrice, closeTo(995, 1e-6));
      expect(stock.costPrice, closeTo(10.05, 1e-6));

      // Sell 50 @ 12 - fee 10 = net 590 -> sold principal = 502.5, realized = +87.5.
      final sellRes = await service.record(
        accountId: acc,
        holdingId: stockId,
        type: TransactionType.sell,
        quantity: 50,
        price: 12,
        amount: 590,
        cashTargetId: cashId,
        occurredAt: DateTime(2026, 1, 3, 14),
      );
      expect(sellRes.ok, isTrue, reason: sellRes.message);
      cash = (await dao.getHolding(cashId))!;
      stock = (await dao.getHolding(stockId))!;
      expect(cash.quantity, closeTo(1585, 1e-6));
      expect(cash.costPrice, closeTo(1585, 1e-6));
      expect(stock.quantity, closeTo(50, 1e-6));

      final holdings = await dao.getHoldings();
      final txns = await dao.getTransactions();
      final summary = const PortfolioCalculator().compute(
        holdings,
        sellTransactions: txns,
      );
      // Unrealized on remaining 50 shares: 50 * (12 - 10.05) = +97.5
      // Realized on sold 50 shares (after 10 fee): 590 - 502.5 = +87.5
      // Total profit = +185.0 (gross 200 - 5 buy fee - 10 sell fee).
      expect(summary.realizedProfit, closeTo(87.5, 1e-6));
      expect(summary.unrealizedProfit, closeTo(97.5, 1e-6));
      expect(summary.totalProfit, closeTo(185.0, 1e-6));

      final stats = const TradeStatsCalculator().compute(txns, holdings);
      expect(stats.realizedProfit, closeTo(87.5, 1e-6));

      // Backfill & risk validation must reconcile cleanly with 0 cash P/L.
      final backfill = HistoryBackfillService(
        dao,
        sources: {MarketSource.sina: _FlatHistory(12)},
      );
      final bfRes = await backfill.backfill(
        forceRebuild: true,
        now: DateTime.now().add(const Duration(seconds: 5)),
      );
      expect(bfRes.ok, isTrue, reason: bfRes.message);
      final snaps = await dao.getSnapshots();
      final sellSnapIdx = snaps.indexWhere((s) => s.date == '2026-01-03');
      expect(sellSnapIdx, greaterThan(0));
      final sellDayTxns = txns
          .where((t) => todayKey(t.occurredAt.toLocal()) == '2026-01-03')
          .toList();
      expect(
        riskSnapshotValidationIssue(
          snaps[sellSnapIdx - 1],
          snaps[sellSnapIdx],
          sellDayTxns,
        ),
        isNull,
      );
      final bd = earningsBreakdownOf(snaps, '2026-01-03', transactions: txns);
      expect(bd.verified, isTrue, reason: bd.issue);
      final cashRow = bd.rows.where((r) => r.holdingId == cashId).firstOrNull;
      expect(cashRow?.profit ?? 0.0, closeTo(0.0, 1e-6));
      final stockRow = bd.rows.singleWhere((r) => r.holdingId == stockId);
      // On Jan 3 stock was priced at 12 on Jan 2 close too, sold 50 @ 12 - 10 fee -> -10 fee impact.
      expect(stockRow.profit, closeTo(-10.0, 1e-6));
    },
  );

  test(
    'SmoothHistoryCalculator.amountHistory stays symmetric with amountPrincipal for legacy sells without costMovedAmount',
    () {
      const calc = SmoothHistoryCalculator();
      final cash = HoldingRow(
        id: 23,
        accountId: 1,
        name: '现金账户',
        assetType: AssetType.cash.storageName,
        marketSource: 'manual',
        quantity: 18473.0,
        costPrice: 12849.2,
        costRecorded: true,
        latestPrice: 1.0,
        currency: 'CNY',
        purchaseDate: DateTime(2026, 1, 1),
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        archived: false,
      );
      final legacySell = TransactionRow(
        id: 14,
        accountId: 1,
        holdingId: 18,
        cashTargetId: 23,
        type: TransactionType.sell.storageName,
        quantity: 18200,
        price: 1.015,
        amount: 18473.0,
        currency: 'CNY',
        occurredAt: DateTime(2026, 9, 2, 14),
        costMoved: true,
        costMovedAmount: null,
        internalMove: false,
        updatedAt: DateTime(2026, 9, 2, 14),
      );
      final soldPrincipalById = {14: 12849.2};
      final values = calc.amountHistory(
        cash,
        [legacySell],
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 9, 5),
        today: DateTime(2026, 9, 5),
        soldPrincipalById: soldPrincipalById,
      );
      final principals = calc.amountPrincipal(
        cash,
        [legacySell],
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 9, 5),
        today: DateTime(2026, 9, 5),
        soldPrincipalById: soldPrincipalById,
      );
      // Before 2026-09-02, both balance and principal must be 0 (not -5623.80 cliff).
      expect(values['2026-01-01'], closeTo(0.0, 1e-6));
      expect(principals['2026-01-01'], closeTo(0.0, 1e-6));
      expect(values['2026-09-01'], closeTo(0.0, 1e-6));
      expect(principals['2026-09-01'], closeTo(0.0, 1e-6));
      // On 2026-09-02, balance jumps by full proceeds 18473 while principal jumps by 12849.2.
      expect(values['2026-09-02'], closeTo(18473.0, 1e-6));
      expect(principals['2026-09-02'], closeTo(12849.2, 1e-6));
    },
  );

  test(
    'syncAmount, syncFeeFromAmount, and sellProfitText link qty, price, fee, and net amount bidirectionally',
    () {
      final qtyCtrl = TextEditingController(text: '1000');
      final priceCtrl = TextEditingController(text: '10');
      final feeCtrl = TextEditingController(text: '5');
      final amountCtrl = TextEditingController();
      addTearDown(() {
        qtyCtrl.dispose();
        priceCtrl.dispose();
        feeCtrl.dispose();
        amountCtrl.dispose();
      });

      // Buy: amount = gross + fee
      syncAmount(qtyCtrl, priceCtrl, amountCtrl, feeCtrl: feeCtrl, isSell: false);
      expect(amountCtrl.text, '10005.00');

      // Buy: editing actual amount derives fee
      amountCtrl.text = '10012.50';
      syncFeeFromAmount(qtyCtrl, priceCtrl, amountCtrl, feeCtrl, isSell: false);
      expect(feeCtrl.text, '12.50');

      // Sell: amount = gross - fee
      feeCtrl.text = '150';
      syncAmount(qtyCtrl, priceCtrl, amountCtrl, feeCtrl: feeCtrl, isSell: true);
      expect(amountCtrl.text, '9850.00');

      // Sell: editing net proceeds derives fee and updates expected profit
      amountCtrl.text = '9504.67';
      syncFeeFromAmount(qtyCtrl, priceCtrl, amountCtrl, feeCtrl, isSell: true);
      expect(feeCtrl.text, '495.33');

      final holding = HoldingRow(
        id: 1,
        accountId: 1,
        name: '测试基金',
        assetType: AssetType.mutualFund.storageName,
        marketSource: 'eastmoney',
        quantity: 1000,
        costPrice: 8.0,
        costRecorded: true,
        latestPrice: 10.0,
        currency: 'CNY',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        archived: false,
      );
      // Net proceeds 9504.67 - cost 8000 = +1504.67
      expect(
        sellProfitText(qtyCtrl, priceCtrl, holding, amountCtrl: amountCtrl),
        contains('+¥1,504.67'),
      );
    },
  );

  testWidgets(
    'ProductEarningsCalendarPage hides pure cash by default while keeping bankDeposit and liquidWealth',
    (tester) async {
      final report = ProductEarningsReport([
        const ProductEarnings(
          name: '证券现金',
          type: AssetType.cash,
          closed: false,
          holdingIds: [1],
          daily: [
            (date: '2026-01-01', value: 10000, cost: 10000),
            (date: '2026-01-02', value: 9980, cost: 10000),
          ],
        ),
        const ProductEarnings(
          name: '余额宝',
          type: AssetType.bankDeposit,
          closed: false,
          holdingIds: [2],
          daily: [
            (date: '2026-01-01', value: 10000, cost: 10000),
            (date: '2026-01-02', value: 10050, cost: 10000),
          ],
        ),
        const ProductEarnings(
          name: '天天宝',
          type: AssetType.liquidWealth,
          closed: false,
          holdingIds: [3],
          daily: [
            (date: '2026-01-01', value: 10000, cost: 10000),
            (date: '2026-01-02', value: 10030, cost: 10000),
          ],
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            productEarningsReportProvider(2026).overrideWith(
              (ref) async => report,
            ),
            holdingsProvider.overrideWith((ref) => const Stream.empty()),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: ProductEarningsCalendarPage(
              initialMonth: DateTime(2026, 1, 15),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default: pure cash hidden, yield-bearing cash products kept!
      expect(find.text('余额宝'), findsWidgets);
      expect(find.text('天天宝'), findsWidgets);
      expect(find.text('证券现金'), findsNothing);

      // Tapping 含纯现金 reveals pure cash too.
      await tester.tap(find.text('含纯现金'));
      await tester.pumpAndSettle();
      expect(find.text('证券现金'), findsWidgets);
    },
  );
}
