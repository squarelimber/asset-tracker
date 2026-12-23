import 'dart:async';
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
import 'package:asset_tracker/domain/daily_earnings.dart';
import 'package:asset_tracker/domain/earnings_breakdown.dart';
import 'package:asset_tracker/domain/external_sale_gains.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/instrument_registry.dart';
import 'package:asset_tracker/domain/legacy_cash_sale_migration.dart';
import 'package:asset_tracker/domain/legacy_transfer_principal.dart';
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
import 'package:asset_tracker/services/market/caching_history_source.dart';
import 'package:asset_tracker/services/market/eastmoney_fund_quote_source.dart';
import 'package:asset_tracker/services/market/eastmoney_source.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/kline_source.dart';
import 'package:asset_tracker/services/market/market_data_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/services/market/server_market_proxy.dart';
import 'package:asset_tracker/services/market/sina_source.dart';
import 'package:asset_tracker/services/market/tencent_history_source.dart';
import 'package:asset_tracker/services/market/tencent_quote_source.dart';
import 'package:asset_tracker/services/portfolio_analysis_service.dart';
import 'package:asset_tracker/services/snapshot_service.dart';
import 'package:asset_tracker/sync/event_sync_service.dart';
import 'package:asset_tracker/sync/sync_api.dart';
import 'package:asset_tracker/sync/sync_format.dart';
import 'package:asset_tracker/sync/sync_merge.dart';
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
      expect(sinaStub.calls, 0);
      // Active isFxLinked USD bank wealth refreshes its latestPrice via forex
      // ('USD'), while loadCnyRates only fetches 'HKD' for 港币活期 (skipping
      // archived USD stock and not double-fetching USD for isFxLinked wealth).
      expect(fxStub.calls, 2);
      expect(fxStub.fetchedSymbols, ['USD', 'HKD']);
      expect(res.failed, 1);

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

  test(
    'HistoryBackfillService clamps amount-based smoothing start to each holding purchaseDate (no day-1 cliff)',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      final acc = await dao.createAccount(
        AccountsCompanion.insert(name: '综合', type: 'general'),
      );
      // Earlier holding opens 2024-01-01 (shifts portfolio windowStart back 2 years).
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '余额宝',
          assetType: AssetType.bankDeposit.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(51000),
          costPrice: const Value(50000),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2024, 1, 1)),
        ),
      );
      // Later cash-like holding opens 2026-01-01 with +1000 accrued interest.
      final ttbId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '天天宝',
          assetType: AssetType.liquidWealth.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(101000),
          costPrice: const Value(100000),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );

      final bf = HistoryBackfillService(dao);
      final res = await bf.backfill(
        forceRebuild: true,
        now: DateTime(2026, 3, 1, 12),
      );
      expect(res.ok, isTrue, reason: res.message);

      final snaps = await dao.getSnapshots();
      final day1 = snaps.singleWhere((s) => s.date == '2026-01-01');
      final vals1 = snapshotHoldingValues(day1)!;
      final ttbDay1 = vals1.singleWhere((v) => v.holdingId == ttbId);
      // On 2026-01-01 (its own purchaseDate), value must equal principal (no
      // 2024..2025 pre-inception gain dumped onto day 1!).
      expect(ttbDay1.value, closeTo(100000.0, 1e-6));
      expect(ttbDay1.cost, closeTo(100000.0, 1e-6));

      final last = snaps.singleWhere((s) => s.date == '2026-03-01');
      final ttbLast = snapshotHoldingValues(last)!
          .singleWhere((v) => v.holdingId == ttbId);
      expect(ttbLast.value, closeTo(101000.0, 1e-6));
      expect(ttbLast.cost, closeTo(100000.0, 1e-6));
    },
  );

  test(
    'LegacyCashSaleMigration eliminates phantom broker-cash losses, restores sold realized profit, reconciles downstream buys, and is idempotent',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      final acc = await dao.createAccount(
        AccountsCompanion.insert(name: '兴业证券', type: 'broker'),
      );
      // 余额宝 opened earlier (2025-01-01) with real interest.
      final yebId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '余额宝',
          assetType: AssetType.bankDeposit.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(88893.64),
          costPrice: const Value(87926.28),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2025, 1, 1)),
          updatedAt: Value(DateTime(2026, 1, 1)),
        ),
      );
      // Pure broker cash opened 2026-01-01; user previously aligned cost == quantity.
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '现金账户',
          assetType: AssetType.cash.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(83531.09),
          costPrice: const Value(83531.09),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 1, 1)),
          updatedAt: Value(DateTime(2026, 1, 1)),
        ),
      );
      // 半导体ETF: sold partially on 2026-02-05 (legacy null costMovedAmount, +5623.80 gain).
      final semiId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '半导体ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh512480'),
          quantity: const Value(10000),
          costPrice: const Value(0.706), // 18200 * 0.706 = 12849.20
          latestPrice: const Value(1.015),
          purchaseDate: Value(DateTime(2026, 1, 1)),
          updatedAt: Value(DateTime(2026, 1, 1)),
        ),
      );
      // 兴业银行: sold out on 2026-03-03 (legacy internalMove=true, costMovedAmount=64195, +8695 gain).
      final bankId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '兴业银行',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh601166'),
          quantity: const Value(0),
          costPrice: const Value(17.35), // 3700 * 17.35 = 64195
          latestPrice: const Value(19.70),
          purchaseDate: Value(DateTime(2026, 1, 1)),
          updatedAt: Value(DateTime(2026, 1, 1)),
        ),
      );
      // 纳指ETF: bought on 2026-03-03 from cash with artificially reduced costMovedAmount (7220.05 vs 8060.00).
      final ndxId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '纳指ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh513100'),
          quantity: const Value(5000),
          costPrice: const Value(7220.05 / 5000),
          latestPrice: const Value(1.65),
          purchaseDate: Value(DateTime(2026, 1, 1)),
          updatedAt: Value(DateTime(2026, 1, 1)),
        ),
      );
      // 广发多因子: sold into 余额宝 at a -2809.40 loss (legacy carried-cost).
      final gfId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '广发多因子',
          assetType: AssetType.mutualFund.storageName,
          marketSource: const Value('eastmoney'),
          symbol: const Value('002943'),
          quantity: const Value(0),
          costPrice: const Value(95594.40 / 22000),
          latestPrice: const Value(92785.0 / 22000),
          purchaseDate: Value(DateTime(2026, 1, 1)),
          updatedAt: Value(DateTime(2026, 1, 1)),
        ),
      );

      // Legacy transactions mimicking pre-v0.14.6 carried-cost ledger:
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(semiId),
          cashTargetId: Value(cashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(18200),
          price: const Value(1.015),
          amount: 18473.0,
          occurredAt: DateTime(2026, 2, 5, 14),
          costMoved: const Value(true),
          costMovedAmount: const Value(null),
          internalMove: const Value(false),
          updatedAt: Value(DateTime(2026, 2, 5, 14)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          cashSourceId: Value(yebId),
          cashTargetId: Value(cashId),
          type: TransactionType.transferOut.storageName,
          amount: 9287.20,
          occurredAt: DateTime(2026, 2, 20, 14),
          costMoved: const Value(true),
          costMovedAmount: const Value(9133.73),
          internalMove: const Value(false),
          updatedAt: Value(DateTime(2026, 2, 20, 14)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(bankId),
          cashTargetId: Value(cashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(3700),
          price: const Value(19.70),
          amount: 72890.0,
          occurredAt: DateTime(2026, 3, 3, 14),
          costMoved: const Value(true),
          costMovedAmount: const Value(64195.0),
          internalMove: const Value(true),
          updatedAt: Value(DateTime(2026, 3, 3, 14)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(ndxId),
          cashSourceId: Value(cashId),
          type: TransactionType.buy.storageName,
          quantity: const Value(5000),
          price: const Value(1.612),
          amount: 8060.0,
          occurredAt: DateTime(2026, 3, 3, 15),
          costMoved: const Value(true),
          costMovedAmount: const Value(7220.05),
          internalMove: const Value(false),
          updatedAt: Value(DateTime(2026, 3, 3, 15)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(gfId),
          cashTargetId: Value(yebId),
          type: TransactionType.sell.storageName,
          quantity: const Value(22000),
          price: const Value(92785.0 / 22000),
          amount: 92785.0,
          occurredAt: DateTime(2026, 3, 10, 14),
          costMoved: const Value(true),
          costMovedAmount: const Value(95594.40),
          internalMove: const Value(true),
          updatedAt: Value(DateTime(2026, 3, 10, 14)),
        ),
      );

      final migration = LegacyCashSaleMigration(dao);
      final applied = await migration.apply(now: DateTime(2026, 4, 1, 9));
      expect(applied.hasChanges, isTrue);
      expect(applied.migratedSellCount, 3);
      expect(applied.normalizedBuyCount, 1);
      expect(applied.normalizedOutflowCount, 0);

      // Idempotent: second plan must report zero changes.
      final secondPlan = await migration.plan();
      expect(secondPlan.hasChanges, isFalse);

      // Check reconciled holdings:
      final cashAfter = (await dao.getHolding(cashId))!;
      expect(cashAfter.quantity, closeTo(83531.09, 1e-6));
      // Preserves the un-migrated +153.47 proportional transfer gain from 余额宝
      // so SmoothHistoryCalculator computes exact 0.00 monthly P&L while
      // staying 100% compatible with TransactionCorrection.
      expect(cashAfter.costPrice, closeTo(83531.09 - 153.47, 1e-2));

      final ndxAfter = (await dao.getHolding(ndxId))!;
      // Restored from 7220.05 to full 8060.00 purchase cost.
      expect(ndxAfter.quantity * ndxAfter.costPrice, closeTo(8060.0, 1e-4));

      final yebAfter = (await dao.getHolding(yebId))!;
      // Sheds -2809.40 carried fund loss: 87926.28 - 2809.40 = 85116.88.
      expect(yebAfter.costPrice, closeTo(85116.88, 1e-2));

      // Rebuild snapshots and verify cash account monthly P&L is 0.00 in EVERY month!
      final bf = HistoryBackfillService(
        dao,
        sources: {
          MarketSource.sina: _FlatHistory(1.5),
          MarketSource.eastmoney: _FlatHistory(4.2),
        },
      );
      final bfRes = await bf.backfill(
        forceRebuild: true,
        now: DateTime(2026, 4, 1, 10),
      );
      expect(bfRes.ok, isTrue, reason: bfRes.message);

      final snaps = await dao.getSnapshots();
      final txns = await dao.getTransactions();
      final cashSeries = buildHoldingSetTrackingSeries(
        snapshots: snaps,
        holdingIds: {cashId},
        transactions: txns,
      );
      final cashBars = buildMonthlyProfitBars(cashSeries, 2026);
      for (final bar in cashBars) {
        expect(
          bar.profit,
          closeTo(0.0, 1e-4),
          reason: '2026-${bar.month} cash monthly profit must be 0 after migration',
        );
      }

      // Realized profits returned to sold holdings with zero attribution issues.
      final issues = <EarningsAttributionIssue>[];
      productsFromSnapshots(snaps, transactions: txns, onIssue: issues.add);
      expect(issues, isEmpty);

      final holdingsAfter = await dao.getHoldings();
      final summary = const PortfolioCalculator().compute(
        holdingsAfter,
        sellTransactions: txns,
      );
      // 5623.80 (半导体ETF) + 8695.00 (兴业银行) - 2809.40 (广发多因子) = 11509.40.
      expect(summary.realizedProfit, closeTo(5623.80 + 8695.00 - 2809.40, 1e-2));
    },
  );

  test(
    'LegacyCashSaleMigration conserves total profit when pure cash was NOT manually aligned',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      final acc = await dao.createAccount(
        AccountsCompanion.insert(name: '券商', type: 'broker'),
      );
      // Pure cash still carries +2000 profit from a legacy sell (qty 12000, cost 10000).
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '券商现金',
          assetType: AssetType.cash.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(12000),
          costPrice: const Value(10000),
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
          costPrice: const Value(10),
          latestPrice: const Value(12),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(stockId),
          cashTargetId: Value(cashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(1000),
          price: const Value(12),
          amount: 12000,
          occurredAt: DateTime(2026, 2, 1, 14),
          costMoved: const Value(true),
          costMovedAmount: const Value(10000),
          internalMove: const Value(true),
        ),
      );

      final beforeSummary = const PortfolioCalculator().compute(
        await dao.getHoldings(),
        sellTransactions: await dao.getTransactions(),
      );
      expect(beforeSummary.totalProfit, closeTo(2000.0, 1e-6));

      await LegacyCashSaleMigration(dao).apply(now: DateTime(2026, 2, 2, 10));

      final cashAfter = (await dao.getHolding(cashId))!;
      expect(cashAfter.costPrice, closeTo(12000.0, 1e-6));

      final afterSummary = const PortfolioCalculator().compute(
        await dao.getHoldings(),
        sellTransactions: await dao.getTransactions(),
      );
      expect(afterSummary.unrealizedProfit, closeTo(0.0, 1e-6));
      expect(afterSummary.realizedProfit, closeTo(2000.0, 1e-6));
      expect(afterSummary.totalProfit, closeTo(beforeSummary.totalProfit, 1e-6));
    },
  );

  test(
    'LegacyCashSaleMigration handles splits (ev.amount), closed holding costPrice, internal redemption cascade, pure-cash outflows, and whole-second timestamps',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      final acc = await dao.createAccount(
        AccountsCompanion.insert(name: '券商', type: 'broker'),
      );
      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '现金',
          assetType: AssetType.cash.storageName,
          marketSource: const Value('manual'),
          quantity: const Value(0),
          costPrice: const Value(0),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );
      final stockX = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: 'StockX',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh600001'),
          quantity: const Value(0),
          costPrice: const Value(8),
          latestPrice: const Value(10),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );
      final stockA = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: 'StockA',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh600002'),
          quantity: const Value(0),
          costPrice: const Value(4), // 100 @ 8 -> 2:1 split -> 200 @ 4
          latestPrice: const Value(5),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );
      final fundB = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: 'FundB',
          assetType: AssetType.mutualFund.storageName,
          marketSource: const Value('eastmoney'),
          symbol: const Value('000001'),
          quantity: const Value(1000),
          costPrice: const Value(0.8),
          latestPrice: const Value(1.0),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );

      final tSameSec = DateTime(2026, 3, 1, 12, 0, 5);
      // 1. Legacy sell StockX (+200 gain -> cash 1000/800).
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(stockX),
          cashTargetId: Value(cashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(10),
          amount: 1000,
          occurredAt: DateTime(2026, 1, 10, 10),
          costMoved: const Value(true),
          costMovedAmount: const Value(800),
          internalMove: const Value(true),
          updatedAt: Value(tSameSec),
        ),
      );
      // 2. Buy StockA 100 shares from cash (amount=1000, old costMovedAmount=800 -> diff +200).
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(stockA),
          cashSourceId: Value(cashId),
          type: TransactionType.buy.storageName,
          quantity: const Value(100),
          price: const Value(10),
          amount: 1000,
          occurredAt: DateTime(2026, 1, 15, 10),
          costMoved: const Value(true),
          costMovedAmount: const Value(800),
          internalMove: const Value(false),
          updatedAt: Value(tSameSec),
        ),
      );
      // 3. 2:1 split on StockA (ratio stored in `amount`, `quantity` is null!).
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(stockA),
          type: TransactionType.split.storageName,
          amount: 2.0,
          occurredAt: DateTime(2026, 1, 20, 10),
          costMoved: const Value(false),
          internalMove: const Value(false),
          updatedAt: Value(tSameSec),
        ),
      );
      // 4. Internal redemption of all 200 shares of StockA -> 1000 shares of FundB.
      final redeemSellId = await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(stockA),
          type: TransactionType.sell.storageName,
          quantity: const Value(200),
          price: const Value(5),
          amount: 1000,
          occurredAt: DateTime(2026, 2, 1, 10),
          costMoved: const Value(true),
          costMovedAmount: const Value(800),
          internalMove: const Value(true),
          redemptionGroup: const Value('grp-1'),
          updatedAt: Value(tSameSec),
        ),
      );
      final redeemBuyId = await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: acc,
          holdingId: Value(fundB),
          type: TransactionType.buy.storageName,
          quantity: const Value(1000),
          price: const Value(1),
          amount: 1000,
          occurredAt: DateTime(2026, 2, 1, 10),
          costMoved: const Value(true),
          costMovedAmount: const Value(800),
          internalMove: const Value(true),
          redemptionGroup: const Value('grp-1'),
          updatedAt: Value(tSameSec),
        ),
      );

      final applied = await LegacyCashSaleMigration(dao).apply(now: tSameSec);
      // Timestamp must advance strictly past existing whole-second updatedAt.
      expect(applied.appliedAt!.isAfter(tSameSec), isTrue);

      // StockA's closed unit cost updated from 4.0 to 5.0 (1000 / 200 post-split).
      final stockAAfter = (await dao.getHolding(stockA))!;
      expect(stockAAfter.costPrice, closeTo(5.0, 1e-6));

      // Redemption pair updated from 800 -> 1000, and FundB's costPrice updated from 0.8 -> 1.0.
      expect((await dao.getTransaction(redeemSellId))!.costMovedAmount, closeTo(1000.0, 1e-6));
      expect((await dao.getTransaction(redeemBuyId))!.costMovedAmount, closeTo(1000.0, 1e-6));
      final fundBAfter = (await dao.getHolding(fundB))!;
      expect(fundBAfter.costPrice, closeTo(1.0, 1e-6));

      // Total portfolio profit conserved at +200 (zero double-counting!).
      final summary = const PortfolioCalculator().compute(
        await dao.getHoldings(),
        sellTransactions: await dao.getTransactions(),
      );
      expect(summary.realizedProfit, closeTo(200.0, 1e-6));
      expect(summary.unrealizedProfit, closeTo(0.0, 1e-6));
      expect(summary.totalProfit, closeTo(200.0, 1e-6));
    },
  );

  test(
    'resolveLegacyTransferPrincipal succeeds on days containing a Scheme-A sell plus a legacy unknown-cost flow',
    () {
      final d1 = SnapshotRow(
        date: '2026-05-01',
        currency: 'CNY',
        totalValue: 2000,
        totalCost: 1800,
        liabilities: 0,
        realizedProfit: 0,
        holdingValues: encodeHoldingValues(const [
          DayHoldingValue(
            holdingId: 1,
            name: 'StockA',
            type: AssetType.stock,
            value: 1000,
            cost: 800,
            liability: false,
          ),
          DayHoldingValue(
            holdingId: 2,
            name: 'Cash',
            type: AssetType.cash,
            value: 1000,
            cost: 1000,
            liability: false,
          ),
          DayHoldingValue(
            holdingId: 3,
            name: 'Cash2',
            type: AssetType.cash,
            value: 0,
            cost: 0,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 5, 1, 20),
      );
      // Day 2: Scheme-A sell StockA (amount=1000, externalSellPrincipal=800,
      // cashTarget=2 gets +1000 cost) AND legacy transfer 2->3 with unknown costMovedAmount (500).
      final d2 = SnapshotRow(
        date: '2026-05-02',
        currency: 'CNY',
        totalValue: 2000,
        totalCost: 2000,
        liabilities: 0,
        realizedProfit: 200,
        holdingValues: encodeHoldingValues(const [
          DayHoldingValue(
            holdingId: 1,
            name: 'StockA',
            type: AssetType.stock,
            value: 0,
            cost: 0,
            liability: false,
            realizedProfit: 200,
          ),
          DayHoldingValue(
            holdingId: 2,
            name: 'Cash',
            type: AssetType.cash,
            value: 1500,
            cost: 1500,
            liability: false,
          ),
          DayHoldingValue(
            holdingId: 3,
            name: 'Cash2',
            type: AssetType.cash,
            value: 500,
            cost: 500,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 5, 2, 20),
      );
      final schemeASell = TransactionRow(
        id: 10,
        accountId: 1,
        holdingId: 1,
        cashTargetId: 2,
        type: TransactionType.sell.storageName,
        quantity: 100,
        price: 10,
        amount: 1000,
        currency: 'CNY',
        occurredAt: DateTime(2026, 5, 2, 10),
        costMoved: true,
        costMovedAmount: 1000,
        externalSellPrincipal: 800,
        internalMove: false,
        updatedAt: DateTime(2026, 5, 2, 10),
      );
      final legacyTransfer = TransactionRow(
        id: 11,
        accountId: 1,
        cashSourceId: 2,
        cashTargetId: 3,
        type: TransactionType.transferOut.storageName,
        amount: 500,
        currency: 'CNY',
        occurredAt: DateTime(2026, 5, 2, 11),
        costMoved: true,
        costMovedAmount: null,
        internalMove: false,
        updatedAt: DateTime(2026, 5, 2, 11),
      );

      final resolved = resolveLegacyTransferPrincipal(
        [d1, d2],
        [schemeASell, legacyTransfer],
      );
      final recovered = resolved.singleWhere((t) => t.id == 11);
      expect(recovered.costMovedAmount, closeTo(500.0, 1e-6));
    },
  );

  test(
    'ensureInstrumentForHolding reuses synced instrumentUuid without overwriting it',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      final acc = await dao.createAccount(
        AccountsCompanion.insert(name: 'A', type: 'general'),
      );
      const syncedInstUuid = '01950000-0000-7000-8000-000000000042';
      final hId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '沪深300ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh510300'),
          instrumentUuid: const Value(syncedInstUuid),
        ),
      );
      final h = (await dao.getHolding(hId))!;
      final resolvedUuid = await dao.ensureInstrumentForHolding(h);
      expect(resolvedUuid, syncedInstUuid);
      expect((await dao.getHolding(hId))!.instrumentUuid, syncedInstUuid);
    },
  );

  test(
    'SyncMerger prefers remote post-migration snapshots over stale local snapshots and sets transactionsChanged',
    () {
      final t1 = DateTime(2026, 6, 1, 10, 0, 0).toIso8601String();
      final t2 = DateTime(2026, 6, 1, 11, 0, 0).toIso8601String();
      final t3 = DateTime(2026, 6, 1, 12, 0, 0).toIso8601String();
      final local = {
        SyncTables.accounts: const <Map<String, dynamic>>[],
        SyncTables.holdings: const <Map<String, dynamic>>[],
        SyncTables.transactions: [
          {
            'id': 1,
            'accountId': 1,
            'holdingId': 1,
            'cashTargetId': 2,
            'type': 'sell',
            'amount': 1200.0,
            'currency': 'CNY',
            'occurredAt': t1,
            'costMoved': true,
            'costMovedAmount': 1000.0,
            'internalMove': true,
            'updatedAt': t1,
          },
        ],
        SyncTables.snapshots: [
          {
            'date': '2026-06-01',
            'currency': 'CNY',
            'totalValue': 1200.0,
            'totalCost': 1000.0,
            'liabilities': 0.0,
            'createdAt': t3, // Newer local wall clock, but computed pre-migration!
            'updatedAt': t3,
          },
        ],
        SyncTables.alertRules: const <Map<String, dynamic>>[],
      };
      final remote = {
        SyncTables.accounts: const <Map<String, dynamic>>[],
        SyncTables.holdings: const <Map<String, dynamic>>[],
        SyncTables.transactions: [
          {
            'id': 1,
            'accountId': 1,
            'holdingId': 1,
            'cashTargetId': 2,
            'type': 'sell',
            'amount': 1200.0,
            'currency': 'CNY',
            'occurredAt': t1,
            'costMoved': true,
            'costMovedAmount': 1200.0,
            'externalSellPrincipal': 1000.0,
            'internalMove': false,
            'updatedAt': t2,
          },
        ],
        SyncTables.snapshots: [
          {
            'date': '2026-06-01',
            'currency': 'CNY',
            'totalValue': 1200.0,
            'totalCost': 1200.0,
            'liabilities': 0.0,
            'realizedProfit': 200.0,
            'createdAt': t2, // Rebuilt at/after remote migration at t2!
            'updatedAt': t2,
          },
        ],
        SyncTables.alertRules: const <Map<String, dynamic>>[],
      };

      final outcome = const SyncMerger().merge(
        local: local,
        remote: remote,
        remoteTombstones: const [],
        localTombstones: const [],
      );
      expect(outcome.transactionsChanged, isTrue);
      final snap = outcome.tables[SyncTables.snapshots]!.single;
      // Remote post-migration snapshot (totalCost=1200, realizedProfit=200) must win!
      expect(snap['totalCost'], 1200.0);
      expect(snap['realizedProfit'], 200.0);
    },
  );

  test(
    'ExternalSaleGains._fillSnapshot appends zero-balance realized-only rows so snapshotHoldingValues reconciles',
    () {
      final soldHolding = HoldingRow(
        id: 5,
        accountId: 1,
        name: 'SoldStock',
        assetType: AssetType.stock.storageName,
        marketSource: 'sina',
        quantity: 0,
        costPrice: 10,
        costRecorded: true,
        latestPrice: 12,
        currency: 'CNY',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        archived: false,
      );
      final sale = TransactionRow(
        id: 1,
        accountId: 1,
        holdingId: 5,
        type: TransactionType.sell.storageName,
        quantity: 100,
        price: 12,
        amount: 1200,
        currency: 'CNY',
        occurredAt: DateTime(2026, 2, 1, 14),
        costMoved: true,
        externalSellPrincipal: 1000,
        internalMove: false,
        updatedAt: DateTime(2026, 2, 1, 14),
      );
      final legacySnap = SnapshotRow(
        date: '2026-02-05',
        currency: 'CNY',
        totalValue: 5000,
        totalCost: 5000,
        liabilities: 0,
        realizedProfit: null,
        holdingValues: encodeHoldingValues(const [
          DayHoldingValue(
            holdingId: 2,
            name: 'Cash',
            type: AssetType.cash,
            value: 5000,
            cost: 5000,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 2, 5, 20),
      );
      final filled = ExternalSaleGains([soldHolding], [sale], const {})
          .fillLegacy([legacySnap])
          .single;
      expect(filled.realizedProfit, closeTo(200.0, 1e-6));
      final decoded = snapshotHoldingValues(filled);
      expect(decoded, isNotNull);
      expect(
        decoded!.singleWhere((v) => v.holdingId == 5).realizedProfit,
        closeTo(200.0, 1e-6),
      );
    },
  );

  test(
    'buildHoldingSetTrackingSeries skips post-exit zero rows, sliceTrackingSeries(all) keeps day-1 profit, and syncFeeFromAmount clears ghost fees',
    () {
      final s1 = SnapshotRow(
        date: '2026-01-01',
        currency: 'CNY',
        totalValue: 1000,
        totalCost: 1000,
        liabilities: 0,
        holdingValues: encodeHoldingValues(const [
          DayHoldingValue(
            holdingId: 1,
            name: 'Cash',
            type: AssetType.cash,
            value: 1000,
            cost: 1000,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 1, 1, 20),
      );
      final s2 = SnapshotRow(
        date: '2026-01-02',
        currency: 'CNY',
        totalValue: 2100,
        totalCost: 2000,
        liabilities: 0,
        holdingValues: encodeHoldingValues(const [
          DayHoldingValue(
            holdingId: 1,
            name: 'Cash',
            type: AssetType.cash,
            value: 1000,
            cost: 1000,
            liability: false,
          ),
          DayHoldingValue(
            holdingId: 2,
            name: 'StockA',
            type: AssetType.stock,
            value: 1100,
            cost: 1000,
            liability: false,
          ),
        ]),
        createdAt: DateTime(2026, 1, 2, 20),
      );
      final s3 = SnapshotRow(
        date: '2026-01-03',
        currency: 'CNY',
        totalValue: 1000,
        totalCost: 1000,
        liabilities: 0,
        realizedProfit: 100,
        holdingValues: encodeHoldingValues(const [
          DayHoldingValue(
            holdingId: 1,
            name: 'Cash',
            type: AssetType.cash,
            value: 1000,
            cost: 1000,
            liability: false,
          ),
          DayHoldingValue(
            holdingId: 2,
            name: 'StockA',
            type: AssetType.stock,
            value: 0,
            cost: 0,
            liability: false,
            realizedProfit: 100,
          ),
        ]),
        createdAt: DateTime(2026, 1, 3, 20),
      );
      final s4 = SnapshotRow(
        date: '2026-02-01',
        currency: 'CNY',
        totalValue: 1000,
        totalCost: 1000,
        liabilities: 0,
        realizedProfit: 100,
        holdingValues: encodeHoldingValues(const [
          DayHoldingValue(
            holdingId: 1,
            name: 'Cash',
            type: AssetType.cash,
            value: 1000,
            cost: 1000,
            liability: false,
          ),
          DayHoldingValue(
            holdingId: 2,
            name: 'StockA',
            type: AssetType.stock,
            value: 0,
            cost: 0,
            liability: false,
            realizedProfit: 100,
          ),
        ]),
        createdAt: DateTime(2026, 2, 1, 20),
      );

      final full = buildHoldingSetTrackingSeries(
        snapshots: [s1, s2, s3, s4],
        holdingIds: const {2},
      );
      // 2026-02-01 (post-exit 0/0 row) must not be emitted.
      expect(full.map((p) => p.date), ['2026-01-02', '2026-01-03']);
      final allSliced = sliceTrackingSeries(full, TrackingRange.all);
      // Opening-day +100 profit must survive TrackingRange.all.
      expect(allSliced.first.cumulativeProfit, closeTo(100.0, 1e-6));
      expect(allSliced.last.cumulativeProfit, closeTo(100.0, 1e-6));

      // Clearing amountCtrl must also clear ghost fee.
      final qtyCtrl = TextEditingController(text: '100');
      final priceCtrl = TextEditingController(text: '10');
      final amountCtrl = TextEditingController(text: '995');
      final feeCtrl = TextEditingController();
      addTearDown(() {
        qtyCtrl.dispose();
        priceCtrl.dispose();
        amountCtrl.dispose();
        feeCtrl.dispose();
      });
      syncFeeFromAmount(qtyCtrl, priceCtrl, amountCtrl, feeCtrl, isSell: true);
      expect(feeCtrl.text, '5.00');
      amountCtrl.clear();
      syncFeeFromAmount(qtyCtrl, priceCtrl, amountCtrl, feeCtrl, isSell: true);
      expect(feeCtrl.text, isEmpty);
    },
  );

  test(
    'LegacyCashSaleMigration guards drained yield cash, budget-caps mixed pure-cash outflows, and keeps final-cycle costPrice',
    () async {
      // Scenario A: pure cash receives +300 gain from incoming 余额宝 transfer
      // AND +200 gain from legacy stock sell, then spends 5000 (outflow carries
      // 4500 cost, rawDiff = +500 > totalSellGain = +200). Normalization must
      // cap outflow cost adjustment to +200 so incoming 余额宝 gain is preserved.
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '综合', type: 'general'),
      );
      final yuebaoId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '余额宝',
          assetType: AssetType.liquidWealth.storageName,
          quantity: const Value(0),
          costPrice: const Value(0),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      final pureCashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '券商资金',
          assetType: AssetType.cash.storageName,
          quantity: const Value(2000),
          costPrice: const Value(1700), // carries +300 remaining gain
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      final stockId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '股票A',
          assetType: AssetType.stock.storageName,
          quantity: const Value(0),
          costPrice: const Value(10),
          costRecorded: const Value(true),
          latestPrice: const Value(12),
          currency: const Value('CNY'),
        ),
      );
      final bondId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '债基B',
          assetType: AssetType.mutualFund.storageName,
          quantity: const Value(5000),
          costPrice: const Value(4500 / 5000), // received 4500 carried cost
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );

      // Earlier transfer from 余额宝 (carries +300 gain) into pure cash.
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(pureCashId),
          cashSourceId: Value(yuebaoId),
          cashTargetId: Value(pureCashId),
          type: TransactionType.transferIn.storageName,
          amount: 5000,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 5, 10),
          costMoved: const Value(true),
          costMovedAmount: const Value(4700),
          internalMove: const Value(true),
        ),
      );
      // Pre-sell outflow from pure cash must NOT be touched by migration.
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(pureCashId),
          cashSourceId: Value(pureCashId),
          type: TransactionType.transferOut.storageName,
          amount: 1000,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 6, 10),
          costMoved: const Value(true),
          costMovedAmount: const Value(900),
        ),
      );
      // Legacy carried-cost sell of stock into pure cash (+200 gain).
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(stockId),
          cashTargetId: Value(pureCashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(12),
          amount: 1200,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 10, 14),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );
      // Subsequent buy of bond from pure cash carrying 4500 cost (rawDiff = +500).
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(bondId),
          cashSourceId: Value(pureCashId),
          type: TransactionType.buy.storageName,
          quantity: const Value(5000),
          price: const Value(1),
          amount: 5000,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 12, 14),
          costMoved: const Value(true),
          costMovedAmount: const Value(4500),
          internalMove: const Value(true),
        ),
      );

      final res = await LegacyCashSaleMigration(dao).apply(
        now: DateTime(2026, 2, 1),
      );
      expect(res.migratedSellCount, 1);

      final txns = await dao.getTransactions();
      final preWithdraw = txns.firstWhere(
        (t) => t.type == TransactionType.transferOut.storageName,
      );
      // Outflow before firstSellAt must remain untouched.
      expect(preWithdraw.costMovedAmount, closeTo(900.0, 1e-6));

      final bondBuy = txns.firstWhere(
        (t) => t.type == TransactionType.buy.storageName,
      );
      // Only +200 (the migrated sell gain) is absorbed into bondBuy costMovedAmount
      // (4500 + 200 = 4700), keeping 余额宝's +300 gain intact.
      expect(bondBuy.costMovedAmount, closeTo(4700.0, 1e-6));

      final updatedBond = await dao.getHolding(bondId);
      expect(updatedBond!.quantity * updatedBond.costPrice, closeTo(4700.0, 1e-6));

      final updatedCash = await dao.getHolding(pureCashId);
      // Pure cash still holds the +300 gain from 余额宝 (costPrice = 1700, quantity = 2000).
      expect(updatedCash!.costPrice, closeTo(1700.0, 1e-6));
    },
  );

  test(
    'LegacyCashSaleMigration skips drained yield-bearing cash and keeps final-cycle costPrice on multi-cycle closed stock',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '账户', type: 'general'),
      );
      // Yield-bearing cash (liquidWealth) that is now drained (quantity = 0).
      final drainedYieldCashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '天天宝',
          assetType: AssetType.liquidWealth.storageName,
          quantity: const Value(0),
          costPrice: const Value(0),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(drainedYieldCashId),
          type: TransactionType.calibration.storageName,
          amount: 10,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 2),
        ),
      );
      // Pure cash for multi-cycle closed stock test.
      final pureCashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '资金池',
          assetType: AssetType.cash.storageName,
          quantity: const Value(5000),
          costPrice: const Value(4600),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      final stockIntoYieldId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '卖出到天天宝',
          assetType: AssetType.stock.storageName,
          quantity: const Value(0),
          costPrice: const Value(10),
          costRecorded: const Value(true),
          latestPrice: const Value(8),
          currency: const Value('CNY'),
        ),
      );
      // Loss sell into drained yield-bearing cash must be SKIPPED (not double-counted).
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(stockIntoYieldId),
          cashTargetId: Value(drainedYieldCashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(8),
          amount: 800,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 5),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );

      // Multi-cycle closed stock:
      // Cycle 1: buy 100 @ 10 -> sell 100 @ 12 (gain +200 into pureCash)
      // Cycle 2: buy 100 @ 20 (funded from pureCash carrying 1800 cost) -> sell 100 @ 22
      final multiCycleStockId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '多轮清仓股',
          assetType: AssetType.stock.storageName,
          quantity: const Value(0),
          costPrice: const Value(18), // old carried unit cost from cycle 2
          costRecorded: const Value(true),
          latestPrice: const Value(22),
          currency: const Value('CNY'),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(multiCycleStockId),
          cashSourceId: Value(pureCashId),
          type: TransactionType.buy.storageName,
          quantity: const Value(100),
          price: const Value(10),
          amount: 1000,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 10),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(multiCycleStockId),
          cashTargetId: Value(pureCashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(12),
          amount: 1200,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 15),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );
      // Cycle 2 buy funded from pureCash carrying 1800 cost (200 gain from cycle 1).
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(multiCycleStockId),
          cashSourceId: Value(pureCashId),
          type: TransactionType.buy.storageName,
          quantity: const Value(100),
          price: const Value(20),
          amount: 2000,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 20),
          costMoved: const Value(true),
          costMovedAmount: const Value(1800),
          internalMove: const Value(true),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(multiCycleStockId),
          cashTargetId: Value(pureCashId),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(22),
          amount: 2200,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 25),
          costMoved: const Value(true),
          costMovedAmount: const Value(1800),
          internalMove: const Value(true),
        ),
      );

      final res = await LegacyCashSaleMigration(dao).apply(
        now: DateTime(2026, 2, 1),
      );
      // Drained yield-bearing cash sale skipped; only the 2 pureCash sales migrated.
      expect(res.migratedSellCount, 2);

      final closedStock = await dao.getHolding(multiCycleStockId);
      // Must preserve cycle 2's final sold unit cost (20), not cycle 1's (10).
      expect(closedStock!.costPrice, closeTo(20.0, 1e-6));
    },
  );

  test(
    'SyncMerger guards against stale un-rebuilt remote snapshots and flags local transaction deletions',
    () {
      final t1 = DateTime(2026, 6, 1, 10, 0, 0).toIso8601String();
      final t2 = DateTime(2026, 6, 1, 11, 0, 0).toIso8601String();
      final t3 = DateTime(2026, 6, 1, 12, 0, 0).toIso8601String();

      // Case 1: Remote has a newer transaction (t2) but an OLDER un-rebuilt
      // snapshot (t1 < t2). Newer local snapshot (t3) must NOT be clobbered.
      final outcome1 = const SyncMerger().merge(
        local: {
          SyncTables.accounts: const <Map<String, dynamic>>[],
          SyncTables.holdings: const <Map<String, dynamic>>[],
          SyncTables.transactions: [
            {
              'id': 1,
              'accountId': 1,
              'holdingId': 1,
              'type': 'buy',
              'amount': 1000.0,
              'currency': 'CNY',
              'occurredAt': t1,
              'updatedAt': t1,
            },
          ],
          SyncTables.snapshots: [
            {
              'date': '2026-06-01',
              'currency': 'CNY',
              'totalValue': 1050.0,
              'totalCost': 1000.0,
              'liabilities': 0.0,
              'createdAt': t3,
              'updatedAt': t3,
            },
          ],
          SyncTables.alertRules: const <Map<String, dynamic>>[],
        },
        remote: {
          SyncTables.accounts: const <Map<String, dynamic>>[],
          SyncTables.holdings: const <Map<String, dynamic>>[],
          SyncTables.transactions: [
            {
              'id': 1,
              'accountId': 1,
              'holdingId': 1,
              'type': 'buy',
              'amount': 1000.0,
              'currency': 'CNY',
              'occurredAt': t1,
              'updatedAt': t2,
            },
          ],
          SyncTables.snapshots: [
            {
              'date': '2026-06-01',
              'currency': 'CNY',
              'totalValue': 1000.0,
              'totalCost': 1000.0,
              'liabilities': 0.0,
              'createdAt': t1,
              'updatedAt': t1,
            },
          ],
          SyncTables.alertRules: const <Map<String, dynamic>>[],
        },
        remoteTombstones: const [],
        localTombstones: const [],
      );
      expect(outcome1.transactionsChanged, isTrue);
      expect(outcome1.tables[SyncTables.snapshots]!.single['totalValue'], 1050.0);

      // Case 2: Remote updates txn 1 (with rebuilt snapshot at t2), while local
      // deleted txn 9 (tombstoned, absent from merged) and has a snapshot at t3.
      // Because merged.length (1) != remote.length (2), localTransactionsNewer
      // must be true so remote's snapshot (which still includes deleted txn 9)
      // does NOT overwrite local's snapshot!
      final outcome2 = const SyncMerger().merge(
        local: {
          SyncTables.accounts: const <Map<String, dynamic>>[],
          SyncTables.holdings: const <Map<String, dynamic>>[],
          SyncTables.transactions: [
            {
              'id': 1,
              'accountId': 1,
              'holdingId': 1,
              'type': 'buy',
              'amount': 1000.0,
              'currency': 'CNY',
              'occurredAt': t1,
              'updatedAt': t1,
            },
          ],
          SyncTables.snapshots: [
            {
              'date': '2026-06-01',
              'currency': 'CNY',
              'totalValue': 1000.0,
              'totalCost': 1000.0,
              'liabilities': 0.0,
              'createdAt': t3,
              'updatedAt': t3,
            },
          ],
          SyncTables.alertRules: const <Map<String, dynamic>>[],
        },
        remote: {
          SyncTables.accounts: const <Map<String, dynamic>>[],
          SyncTables.holdings: const <Map<String, dynamic>>[],
          SyncTables.transactions: [
            {
              'id': 1,
              'accountId': 1,
              'holdingId': 1,
              'type': 'buy',
              'amount': 1000.0,
              'currency': 'CNY',
              'occurredAt': t1,
              'updatedAt': t2,
            },
            {
              'id': 9,
              'accountId': 1,
              'holdingId': 1,
              'type': 'buy',
              'amount': 500.0,
              'currency': 'CNY',
              'occurredAt': t1,
              'updatedAt': t1,
            },
          ],
          SyncTables.snapshots: [
            {
              'date': '2026-06-01',
              'currency': 'CNY',
              'totalValue': 1500.0,
              'totalCost': 1500.0,
              'liabilities': 0.0,
              'createdAt': t2,
              'updatedAt': t2,
            },
          ],
          SyncTables.alertRules: const <Map<String, dynamic>>[],
        },
        remoteTombstones: const [],
        localTombstones: [
          TombstoneEntry(
            table: SyncTables.transactions,
            rowKey: '9',
            deletedAt: DateTime(2026, 6, 1, 11, 0, 0),
          ),
        ],
      );
      expect(outcome2.tables[SyncTables.transactions]!.map((r) => r['id']), [1]);
      expect(outcome2.transactionsChanged, isTrue);
      expect(outcome2.tables[SyncTables.snapshots]!.single['totalValue'], 1000.0);
    },
  );

  test(
    'CachingHistoryDataSource does not poison disjoint gap coverage or persist inverted today window',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      final calls = <String>[];
      final upstream = _RecordingHistorySource((symbol, from, to) async {
        calls.add('${todayKey(from)}..${todayKey(to)}');
        final map = <String, double>{};
        for (
          var d = DateTime(from.year, from.month, from.day);
          !d.isAfter(to);
          d = DateTime(d.year, d.month, d.day + 1)
        ) {
          // Simulate unsettled today: omit 2026-06-10.
          final k = todayKey(d);
          if (k != '2026-06-10') map[k] = 10.0;
        }
        return map;
      });

      final cache = CachingHistoryDataSource(
        dao: dao,
        upstream: upstream,
        clock: () => DateTime(2026, 6, 10, 10, 0),
      );

      // Fetch unsettled today only -> must NOT persist inverted coverage (from > to).
      final todayRes = await cache.fetch(
        '000001',
        DateTime(2026, 6, 10),
        DateTime(2026, 6, 10),
      );
      expect(todayRes, isEmpty);
      expect(
        await dao.getSetting('price_hist_cov:eastmoney:000001'),
        isNull,
      );

      // Fetch recent range [2025-06-01, 2025-06-05], then disjoint older range
      // [2025-01-01, 2025-01-05]. The unfetched gap [2025-03-01, 2025-03-05]
      // must still hit upstream instead of being falsely treated as cached.
      calls.clear();
      await cache.fetch('000001', DateTime(2025, 6, 1), DateTime(2025, 6, 5));
      await cache.fetch('000001', DateTime(2025, 1, 1), DateTime(2025, 1, 5));
      expect(calls, ['2025-06-01..2025-06-05', '2025-01-01..2025-01-05']);

      final gapRes = await cache.fetch(
        '000001',
        DateTime(2025, 3, 1),
        DateTime(2025, 3, 5),
      );
      expect(gapRes.length, 5);
      expect(calls.length, 3);
    },
  );

  test(
    'Eastmoney sources preserve 0.00% flat-day prevClose, TencentHistorySource handles uppercase US symbols, and sliceTrackingSeries preserves day-1 profit on short 1M range',
    () async {
      // 1. EastmoneySource 0.00% flat day
      final emClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'Data': {
              'LSJZList': [
                {'FSRQ': '2026-06-01', 'DWJZ': '1.2345', 'JZZZL': '0.00'},
              ],
            },
          }),
          200,
        ),
      );
      final emQuote = (await EastmoneySource(client: emClient).fetch(['000001'])).single;
      expect(emQuote.isSuccess, isTrue);
      expect(emQuote.prevClose, closeTo(1.2345, 1e-6));
      expect(emQuote.change, closeTo(0.0, 1e-6));

      // 2. EastmoneyFundQuoteSource 0.00% flat day
      final emMobClient = MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'Datas': [
                {
                  'FCODE': '000001',
                  'SHORTNAME': '平盘债基',
                  'PDATE': '2026-06-01',
                  'NAV': '1.2345',
                  'NAVCHGRT': '0.00',
                },
              ],
            }),
          ),
          200,
        ),
      );
      final emMobQuote =
          (await EastmoneyFundQuoteSource(client: emMobClient).fetch(['000001']))
              .single;
      expect(emMobQuote.isSuccess, isTrue);
      expect(emMobQuote.prevClose, closeTo(1.2345, 1e-6));
      expect(emMobQuote.change, closeTo(0.0, 1e-6));

      // 3. TencentHistorySource uppercase US symbol (USAAPL)
      final txClient = MockClient((req) async {
        final u = req.url.toString();
        if (u.contains('qt.gtimg.cn/q=usAAPL')) {
          return http.Response('v_usAAPL="200~Apple~AAPL.OQ~230.0";', 200);
        }
        if (u.contains('usAAPL.OQ')) {
          return http.Response(
            jsonEncode({
              'data': {
                'usAAPL.OQ': {
                  'qfqday': [
                    ['2026-06-01', '228.0', '231.0', '232.0', '227.0', '100'],
                  ],
                },
              },
            }),
            200,
          );
        }
        return http.Response('', 404);
      });
      final hist = await TencentHistorySource(client: txClient).fetch(
        'USAAPL',
        DateTime(2026, 6, 1),
        DateTime(2026, 6, 1),
      );
      expect(hist['2026-06-01'], closeTo(231.0, 1e-6));

      // 4. sliceTrackingSeries with TrackingRange.m1 when startIdx == 0
      final shortSeries = [
        TrackingPoint(
          date: '2026-06-01',
          marketValue: 1100,
          costBasis: 1000,
          liabilities: 0,
          cumulativeProfit: 100,
          dailyProfit: 100,
        ),
        TrackingPoint(
          date: '2026-06-05',
          marketValue: 1150,
          costBasis: 1000,
          liabilities: 0,
          cumulativeProfit: 150,
          dailyProfit: 50,
        ),
      ];
      final slicedM1 = sliceTrackingSeries(shortSeries, TrackingRange.m1);
      expect(slicedM1.first.cumulativeProfit, closeTo(100.0, 1e-6));
      expect(slicedM1.last.cumulativeProfit, closeTo(150.0, 1e-6));
    },
  );

  test(
    'MarketService concurrent refreshAll waits for in-flight refreshLive and still refreshes mutual funds',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '场外基金',
          assetType: AssetType.mutualFund.storageName,
          marketSource: const Value('eastmoney'),
          symbol: const Value('000001'),
          quantity: const Value(100),
          costPrice: const Value(1.0),
          latestPrice: const Value(1.0),
          currency: const Value('CNY'),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: 'BTC',
          assetType: AssetType.crypto.storageName,
          marketSource: const Value('coingecko'),
          symbol: const Value('bitcoin'),
          quantity: const Value(1),
          costPrice: const Value(500000),
          latestPrice: const Value(500000),
          currency: const Value('CNY'),
        ),
      );

      final gate = Completer<void>();
      final cgSource = _DelayedQuoteSource(
        MarketSource.coingecko,
        gate: gate.future,
        price: 510000,
      );
      final emSource = _DelayedQuoteSource(
        MarketSource.eastmoney,
        price: 1.25,
      );
      final service = MarketService(
        dao,
        sources: {
          MarketSource.coingecko: cgSource,
          MarketSource.eastmoney: emSource,
        },
      );

      final liveFuture = service.refreshLive();
      // Start full refresh while liveOnly is still in flight.
      final fullFuture = service.refreshAll();
      gate.complete();
      await Future.wait([liveFuture, fullFuture]);

      // Mutual fund must have been refreshed by refreshAll even though
      // refreshLive skipped it!
      expect(emSource.calls, 1);
      final holdings = await dao.getHoldings();
      final fund = holdings.firstWhere((h) => h.symbol == '000001');
      expect(fund.latestPrice, closeTo(1.25, 1e-6));
    },
  );

  test(
    'SnapshotService settles yesterday mutual-fund NAV on quoteDate instead of leaking onto T+1, and settles pre-close A-share snapshots',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final fundId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '场外债基',
          assetType: AssetType.mutualFund.storageName,
          marketSource: const Value('eastmoney'),
          symbol: const Value('000001'),
          quantity: const Value(1000),
          costPrice: const Value(1.0),
          latestPrice: const Value(1.0),
          currency: const Value('CNY'),
          purchaseDate: Value(DateTime(2026, 12, 1)),
        ),
      );
      final stockId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '测试股票',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh600519'),
          quantity: const Value(100),
          costPrice: const Value(10.0),
          latestPrice: const Value(10.0),
          currency: const Value('CNY'),
          purchaseDate: Value(DateTime(2026, 12, 1)),
        ),
      );

      // Day T-2 (2026-12-21): baseline snapshot @ fund=1.00, stock=10.00.
      await SnapshotService(
        dao,
        clock: () => DateTime.utc(2026, 12, 21, 14, 0), // 22:00 CST
      ).ensureTodaySnapshot(force: true);

      // Day T-1 (2026-12-22 14:00 CST = 06:00 UTC): opened app before A-share
      // close (15:00) and before fund NAV release (21:00), so snapshot froze
      // on stale fund=1.00 and midday stock=10.00.
      await SnapshotService(
        dao,
        clock: () => DateTime.utc(2026, 12, 22, 6, 0), // 14:00 CST
      ).ensureTodaySnapshot(force: true);

      // Day T (2026-12-23 10:00 CST = 02:00 UTC):
      // - Mutual fund publishes official 2026-12-22 NAV = 1.02 (+20 CNY).
      // - A-share opens on 2026-12-23 with prevClose = 10.50 (+50 on 12-22)
      //   and live price = 10.60 (+10 on 12-23).
      final market = MarketService(
        dao,
        sources: {
          MarketSource.eastmoney: _DatedQuoteSource(
            MarketSource.eastmoney,
            price: 1.02,
            quoteDate: '2026-12-22',
            prevClose: 1.00,
          ),
          MarketSource.sina: _DatedQuoteSource(
            MarketSource.sina,
            price: 10.60,
            quoteDate: '2026-12-23',
            prevClose: 10.50,
          ),
        },
      );
      final refresh = await market.refreshAll();
      expect(refresh.failed, 0);

      // MarketService must also persist the immutable dated fund NAV to PriceHistory.
      final persistedHist = await dao.getPriceHistory(
        MarketSource.eastmoney.storageName,
        '000001',
      );
      expect(persistedHist['2026-12-22'], closeTo(1.02, 1e-6));

      // Also simulate a same-day buy of +500 fund shares on 2026-12-23:
      // 2026-12-22 must still settle using 1000 replayed shares, NOT 1500!
      await TransactionService(dao).record(
        accountId: accId,
        holdingId: fundId,
        type: TransactionType.buy,
        quantity: 500,
        price: 1.02,
        amount: 510,
        occurredAt: DateTime(2026, 12, 23, 9, 30),
      );

      await SnapshotService(
        dao,
        clock: () => DateTime.utc(2026, 12, 23, 2, 0), // 10:00 CST
      ).ensureTodaySnapshot(force: true);

      final snaps = await dao.getSnapshots();
      final byDate = {for (final s in snaps) s.date: s};
      final daily = const DailyEarningsCalculator().compute(snaps);
      final dailyByDate = {for (final d in daily) d.date: d};

      // 2026-12-21 baseline untouched (1000 + 1000 = 2000).
      expect(byDate['2026-12-21']!.totalValue, closeTo(2000.0, 1e-6));
      // 2026-12-22 settled: fund 1000*1.02=1020 (+20) + stock 100*10.50=1050 (+50) = 2070.
      expect(byDate['2026-12-22']!.totalValue, closeTo(2070.0, 1e-6));
      expect(dailyByDate['2026-12-22']!.profit, closeTo(70.0, 1e-6));
      // 2026-12-23: fund gain is 0 (already attributed to 12-22!), stock gain is +10.
      expect(dailyByDate['2026-12-23']!.profit, closeTo(10.0, 1e-6));

      // Per-holding breakdown confirms fund=0 on 12-23 and +20 on 12-22.
      final bd22 = earningsBreakdownOf(
        snaps,
        '2026-12-22',
        transactions: await dao.getTransactions(),
      );
      final bd23 = earningsBreakdownOf(
        snaps,
        '2026-12-23',
        transactions: await dao.getTransactions(),
      );
      expect(
        bd22.rows.firstWhere((r) => r.holdingId == fundId).profit,
        closeTo(20.0, 1e-6),
      );
      expect(
        bd23.rows.firstWhere((r) => r.holdingId == fundId).profit,
        closeTo(0.0, 1e-6),
      );
      expect(
        bd22.rows.firstWhere((r) => r.holdingId == stockId).profit,
        closeTo(50.0, 1e-6),
      );
      expect(
        bd23.rows.firstWhere((r) => r.holdingId == stockId).profit,
        closeTo(10.0, 1e-6),
      );
    },
  );

  test(
    'SnapshotService does NOT overwrite post-close A-share snapshot with next-day ex-dividend prevClose, and Eastmoney CachingHistoryDataSource does not cache unpublished yesterday',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '除息股',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh600000'),
          quantity: const Value(100),
          costPrice: const Value(10.0),
          latestPrice: const Value(10.0),
          currency: const Value('CNY'),
          purchaseDate: Value(DateTime(2026, 12, 1)),
        ),
      );

      // Yesterday snapshot written AFTER 15:05 CST (16:00 CST = 08:00 UTC):
      // already has official close 10.00.
      await SnapshotService(
        dao,
        clock: () => DateTime.utc(2026, 12, 22, 8, 0),
      ).ensureTodaySnapshot(force: true);

      // Next morning ex-dividend: Sina reports adjusted prevClose = 9.50.
      await MarketService(
        dao,
        sources: {
          MarketSource.sina: _DatedQuoteSource(
            MarketSource.sina,
            price: 9.60,
            quoteDate: '2026-12-23',
            prevClose: 9.50,
          ),
        },
      ).refreshAll();
      await SnapshotService(
        dao,
        clock: () => DateTime.utc(2026, 12, 23, 2, 0),
      ).ensureTodaySnapshot(force: true);

      final snap22 = await dao.getSnapshot('2026-12-22', 'CNY');
      // Must remain untouched at 1000.0 (not overwritten to 950.0).
      expect(snap22!.totalValue, closeTo(1000.0, 1e-6));

      // Multi-day trading gap guard: Wednesday 2026-12-16 frozen pre-close,
      // Thursday 2026-12-17 skipped, Friday 2026-12-18 opens with prevClose = 11.0.
      // Wednesday must NOT be overwritten with Thursday's close!
      final gapDb = AppDatabase(NativeDatabase.memory());
      addTearDown(gapDb.close);
      final gapDao = AssetDao(gapDb);
      final gapAcc = await gapDao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final yuebaoId = await gapDao.createHolding(
        HoldingsCompanion.insert(
          accountId: gapAcc,
          name: '余额宝',
          assetType: AssetType.liquidWealth.storageName,
          quantity: const Value(1000),
          costPrice: const Value(900), // carries +100 profit
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
          purchaseDate: Value(DateTime(2026, 12, 1)),
        ),
      );
      final gapFundId = await gapDao.createHolding(
        HoldingsCompanion.insert(
          accountId: gapAcc,
          name: '场外基金',
          assetType: AssetType.mutualFund.storageName,
          marketSource: const Value('eastmoney'),
          symbol: const Value('000003'),
          quantity: const Value(1000),
          costPrice: const Value(1.0),
          latestPrice: const Value(1.0),
          currency: const Value('CNY'),
          purchaseDate: Value(DateTime(2026, 12, 1)),
        ),
      );
      await gapDao.createHolding(
        HoldingsCompanion.insert(
          accountId: gapAcc,
          name: '跨日股票',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh600001'),
          quantity: const Value(100),
          costPrice: const Value(10.0),
          latestPrice: const Value(10.0),
          currency: const Value('CNY'),
          purchaseDate: Value(DateTime(2026, 12, 1)),
        ),
      );
      // Record snapshot on 2026-12-15, then spend from 余额宝 on 2026-12-16 so
      // 2026-12-16 carries non-zero cumulative profitAdjustment (+10)!
      await SnapshotService(
        gapDao,
        clock: () => DateTime.utc(2026, 12, 15, 14, 0),
      ).ensureTodaySnapshot(force: true);
      await TransactionService(gapDao).record(
        accountId: gapAcc,
        cashTargetId: yuebaoId,
        type: TransactionType.expense,
        amount: 100,
        occurredAt: DateTime.utc(2026, 12, 16, 4, 0),
      );
      // Align transaction updatedAt with simulated clock on 2026-12-16.
      final expTxn = (await gapDao.getTransactions()).single;
      await gapDao.updateTransaction(
        expTxn,
        now: DateTime.utc(2026, 12, 16, 4, 0),
      );
      // Clear dirty flag (same-day expense doesn't invalidate history).
      await gapDao.setSetting(historySyncDirtyKey, historyDirtyClear);
      // Wednesday 2026-12-16 14:00 CST (pre-close, non-zero profitAdjustment).
      await SnapshotService(
        gapDao,
        clock: () => DateTime.utc(2026, 12, 16, 6, 0),
      ).ensureTodaySnapshot(force: true);
      expect(
        (await gapDao.getSnapshot('2026-12-16', 'CNY'))!.profitAdjustment,
        closeTo(10.0, 1e-6),
      );

      // Friday 2026-12-18 10:00 CST: fund publishes 2026-12-16 NAV = 1.05
      // (must settle 12-16 EVEN WITH non-zero profitAdjustment!), while stock
      // opens Friday with Thursday's prevClose = 11.0 (must NOT overwrite 12-16!).
      await MarketService(
        gapDao,
        sources: {
          MarketSource.eastmoney: _DatedQuoteSource(
            MarketSource.eastmoney,
            price: 1.05,
            quoteDate: '2026-12-16',
          ),
          MarketSource.sina: _DatedQuoteSource(
            MarketSource.sina,
            price: 11.2,
            quoteDate: '2026-12-18',
            prevClose: 11.0,
          ),
        },
      ).refreshAll();
      await SnapshotService(
        gapDao,
        clock: () => DateTime.utc(2026, 12, 18, 2, 0),
      ).ensureTodaySnapshot(force: true);

      final snap16 = (await gapDao.getSnapshot('2026-12-16', 'CNY'))!;
      final vals16 = snapshotHoldingValues(snap16)!;
      // Fund settled to 1050.0 despite non-zero profitAdjustment (+10)!
      expect(
        vals16.firstWhere((v) => v.holdingId == gapFundId).value,
        closeTo(1050.0, 1e-6),
      );
      // Stock stayed at 1000.0 (Thursday's prevClose 11.0 did NOT overwrite Wed!).
      expect(
        vals16.firstWhere((v) => v.name == '跨日股票').value,
        closeTo(1000.0, 1e-6),
      );
      expect(snap16.profitAdjustment, closeTo(10.0, 1e-6));

      // Eastmoney CachingHistoryDataSource: when fetching on 2026-12-23 while
      // upstream only has up to 2026-12-21 (QDII / delayed CDN), coverage must
      // NOT advance to 2026-12-22 so a later call picks up 2026-12-22.
      var published22 = false;
      var fetchCount = 0;
      final cache = CachingHistoryDataSource(
        dao: dao,
        clock: () => DateTime(2026, 12, 23, 9, 0),
        upstream: _RecordingHistorySource((symbol, from, to) async {
          fetchCount++;
          return {
            '2026-12-21': 1.00,
            if (published22) '2026-12-22': 1.03,
          };
        }),
      );
      final first = await cache.fetch(
        '000002',
        DateTime(2026, 12, 21),
        DateTime(2026, 12, 22),
      );
      expect(first, {'2026-12-21': 1.00});
      expect(fetchCount, 1);

      published22 = true;
      final second = await cache.fetch(
        '000002',
        DateTime(2026, 12, 21),
        DateTime(2026, 12, 22),
      );
      expect(second, {'2026-12-21': 1.00, '2026-12-22': 1.03});
      expect(fetchCount, 2);
    },
  );

  test(
    'CachingHistoryDataSource fails on empty historical tail, never freezes intraday today bar, and heals qfq scale drift',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);

      var mode = 'initial';
      var calls = 0;
      final upstream = _SinaRecordingHistorySource((symbol, from, to) async {
        calls++;
        if (mode == 'initial') {
          return {
            '2026-06-01': 10.0,
            '2026-06-02': 10.2,
            '2026-06-03': 10.5, // intraday bar on today
          };
        }
        if (mode == 'post_close') {
          return {
            '2026-06-01': 10.0,
            '2026-06-02': 10.2,
            '2026-06-03': 10.8, // closing bar on today
          };
        }
        if (mode == 'waf_empty') {
          return const {};
        }
        // qfq rescaled after dividend/split (-5% across history)
        return {
          for (
            var d = DateTime(from.year, from.month, from.day);
            !d.isAfter(to);
            d = DateTime(d.year, d.month, d.day + 1)
          )
            todayKey(d): 9.5,
        };
      });

      var now = DateTime(2026, 6, 3, 10, 30);
      final cache = CachingHistoryDataSource(
        dao: dao,
        upstream: upstream,
        clock: () => now,
      );

      // 1. Midday fetch on 06-03 must NOT freeze today (06-03) in coverage.
      final midday = await cache.fetch(
        'sh518880',
        DateTime(2026, 6, 1),
        DateTime(2026, 6, 3),
      );
      expect(midday['2026-06-03'], closeTo(10.5, 1e-6));
      expect(
        await dao.getSetting('price_hist_cov:quote:sina:sh518880'),
        '2026-06-01|2026-06-02',
      );

      // Post-close fetch on same day must hit upstream and get 10.8.
      mode = 'post_close';
      now = DateTime(2026, 6, 3, 16, 0);
      final postClose = await cache.fetch(
        'sh518880',
        DateTime(2026, 6, 1),
        DateTime(2026, 6, 3),
      );
      expect(postClose['2026-06-03'], closeTo(10.8, 1e-6));
      expect(calls, 2);

      // 2. Multi-day gap (now = 06-08, cov.to = 06-02 < yesterday 06-07):
      // empty upstream response (WAF 501) must throw instead of silently
      // serving stale cache.
      mode = 'waf_empty';
      now = DateTime(2026, 6, 8, 10, 0);
      await expectLater(
        () => cache.fetch(
          'sh518880',
          DateTime(2026, 6, 1),
          DateTime(2026, 6, 8),
        ),
        throwsStateError,
      );

      // 3. qfq scale drift on overlapping bar triggers full-window refresh
      // so old (10.0) and new (9.5) scales are never stitched together.
      mode = 'rescaled';
      final healed = await cache.fetch(
        'sh518880',
        DateTime(2026, 6, 1),
        DateTime(2026, 6, 8),
      );
      expect(healed['2026-06-01'], closeTo(9.5, 1e-6));
      expect(healed['2026-06-08'], closeTo(9.5, 1e-6));
    },
  );

  test(
    'HistoryBackfillService aligns Tencent qfq history with recorded splits so pre-split value is not divided by ratio^2',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '证券', type: 'general'),
      );
      final hId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '拆股ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh510300'),
          quantity: const Value(200), // post-split 200 shares
          costPrice: const Value(10.0), // post-split unit cost 10
          costRecorded: const Value(true),
          latestPrice: const Value(10.0),
          currency: const Value('CNY'),
          purchaseDate: Value(DateTime(2026, 5, 30)),
        ),
      );
      // Recorded 2-for-1 split on 2026-06-01.
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(hId),
          type: TransactionType.split.storageName,
          amount: 2.0,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 6, 1, 9, 0),
        ),
      );

      final backfill = HistoryBackfillService(
        dao,
        enableLocalCache: false,
        sources: {
          // Tencent qfq history already has 10.0 both before & after split.
          MarketSource.sina: _SinaRecordingHistorySource((s, from, to) async => {
            '2026-05-30': 10.0,
            '2026-05-31': 10.0,
            '2026-06-01': 10.0,
            '2026-06-02': 10.0,
          }),
        },
      );
      final res = await backfill.backfill(
        now: DateTime(2026, 6, 2, 16, 0),
        forceRebuild: true,
      );
      expect(res.ok, isTrue);

      final snaps = {
        for (final s in await dao.getSnapshots()) s.date: s,
      };
      // Pre-split (100 shares * (10.0 qfq * 2.0) = 2000) == post-split (200 * 10.0 = 2000).
      expect(snaps['2026-05-31']!.totalValue, closeTo(2000.0, 1e-6));
      expect(snaps['2026-06-01']!.totalValue, closeTo(2000.0, 1e-6));
      expect(snaps['2026-06-02']!.totalValue, closeTo(2000.0, 1e-6));
    },
  );

  test(
    'LegacyCashSaleMigration guards drained transfer-target cash B and unmigrated drained-yield downstream sells',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      // Case 1: Pure Cash A -> transfer to Cash B -> Cash B drained (qty=0).
      final cashA = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '现金A',
          assetType: AssetType.cash.storageName,
          quantity: const Value(0),
          costPrice: const Value(0),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      final cashB = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '现金B',
          assetType: AssetType.cash.storageName,
          quantity: const Value(0),
          costPrice: const Value(0),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      final stockX = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '股票X',
          assetType: AssetType.stock.storageName,
          quantity: const Value(0),
          costPrice: const Value(10),
          costRecorded: const Value(true),
          latestPrice: const Value(12),
          currency: const Value('CNY'),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(stockX),
          cashTargetId: Value(cashA),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(12),
          amount: 1200,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 5),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(cashA),
          cashSourceId: Value(cashA),
          cashTargetId: Value(cashB),
          type: TransactionType.transferOut.storageName,
          amount: 1200,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 1, 6),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );

      // Case 2: Pure Cash C (active) -> buy Stock B -> legacy sell Stock B into
      // drained 余额宝 Y. Must skip normalizing buyB so +200 is not double-counted.
      final cashC = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '现金C',
          assetType: AssetType.cash.storageName,
          quantity: const Value(2000),
          costPrice: const Value(2000),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      final yuebaoY = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '余额宝Y',
          assetType: AssetType.liquidWealth.storageName,
          quantity: const Value(0),
          costPrice: const Value(0),
          costRecorded: const Value(true),
          latestPrice: const Value(1),
          currency: const Value('CNY'),
        ),
      );
      final stockC1 = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '股票C1',
          assetType: AssetType.stock.storageName,
          quantity: const Value(0),
          costPrice: const Value(10),
          costRecorded: const Value(true),
          latestPrice: const Value(12),
          currency: const Value('CNY'),
        ),
      );
      final stockB = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '股票B',
          assetType: AssetType.stock.storageName,
          quantity: const Value(0),
          costPrice: const Value(10),
          costRecorded: const Value(true),
          latestPrice: const Value(13),
          currency: const Value('CNY'),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(stockC1),
          cashTargetId: Value(cashC),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(12),
          amount: 1200,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 2, 1),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );
      final buyBId = await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(stockB),
          cashSourceId: Value(cashC),
          type: TransactionType.buy.storageName,
          quantity: const Value(100),
          price: const Value(12),
          amount: 1200,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 2, 2),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(stockB),
          cashTargetId: Value(yuebaoY),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(13),
          amount: 1300,
          currency: const Value('CNY'),
          occurredAt: DateTime(2026, 2, 3),
          costMoved: const Value(true),
          costMovedAmount: const Value(1000),
          internalMove: const Value(true),
        ),
      );

      await LegacyCashSaleMigration(dao).apply(now: DateTime(2026, 3, 1));

      // Drained Cash B must keep costPrice == 0 (never +200 phantom loss).
      expect((await dao.getHolding(cashB))!.costPrice, closeTo(0.0, 1e-6));
      // buyB must NOT be normalized (kept at 1000) because sellB into drained
      // 余额宝Y cannot absorb the propagated +200 delta.
      final buyBRow = (await dao.getTransactions()).firstWhere(
        (t) => t.id == buyBId,
      );
      expect(buyBRow.costMovedAmount, closeTo(1000.0, 1e-6));
    },
  );

  test(
    'SyncMerger prefers remote rebuilt snapshots on remote-only transaction deletions, and createHolding/importJson keep dirty flags accurate',
    () async {
      final t1 = DateTime(2026, 6, 1, 10, 0, 0).toIso8601String();
      final t2 = DateTime(2026, 6, 1, 11, 0, 0).toIso8601String();
      final t3 = DateTime(2026, 6, 1, 12, 0, 0).toIso8601String();
      final outcome = const SyncMerger().merge(
        local: {
          SyncTables.accounts: const <Map<String, dynamic>>[],
          SyncTables.holdings: const <Map<String, dynamic>>[],
          SyncTables.transactions: [
            {
              'id': 1,
              'accountId': 1,
              'holdingId': 1,
              'type': 'buy',
              'amount': 1000.0,
              'currency': 'CNY',
              'occurredAt': t1,
              'updatedAt': t1,
            },
          ],
          SyncTables.snapshots: [
            {
              'date': '2026-06-01',
              'currency': 'CNY',
              'totalValue': 1000.0,
              'totalCost': 1000.0,
              'liabilities': 0.0,
              'createdAt': t3, // Stale local pre-deletion snapshot
              'updatedAt': t3,
            },
          ],
          SyncTables.alertRules: const <Map<String, dynamic>>[],
        },
        remote: {
          SyncTables.accounts: const <Map<String, dynamic>>[],
          SyncTables.holdings: const <Map<String, dynamic>>[],
          SyncTables.transactions: const <Map<String, dynamic>>[],
          SyncTables.snapshots: [
            {
              'date': '2026-06-01',
              'currency': 'CNY',
              'totalValue': 0.0,
              'totalCost': 0.0,
              'liabilities': 0.0,
              'createdAt': t2, // Rebuilt after remote deletion at t2
              'updatedAt': t2,
            },
          ],
          SyncTables.alertRules: const <Map<String, dynamic>>[],
        },
        remoteTombstones: [
          TombstoneEntry(
            table: SyncTables.transactions,
            rowKey: '1',
            deletedAt: DateTime(2026, 6, 1, 11, 0, 0),
          ),
        ],
        localTombstones: const [],
      );
      expect(outcome.tables[SyncTables.transactions], isEmpty);
      expect(outcome.tables[SyncTables.snapshots]!.single['totalValue'], 0.0);

      // Same-day createHolding must NOT dirty history; backdated one MUST.
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final txSvc = TransactionService(dao);
      await txSvc.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '今日新建',
          assetType: AssetType.cash.storageName,
          quantity: const Value(500),
          costPrice: const Value(500),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime.now()),
        ),
      );
      expect(await dao.getSetting(historySyncDirtyKey), isNull);

      await txSvc.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '补录旧持仓',
          assetType: AssetType.cash.storageName,
          quantity: const Value(500),
          costPrice: const Value(500),
          latestPrice: const Value(1),
          purchaseDate: Value(DateTime.now().subtract(const Duration(days: 5))),
        ),
      );
      expect(await dao.getSetting(historySyncDirtyKey), historyDirtySet);

      // Restoring a backup with snapshots clears stale historySyncDirtyKey.
      await SnapshotService(dao).ensureTodaySnapshot(force: true);
      final json = await BackupService(dao).exportJson();
      await dao.setSetting(historySyncDirtyKey, historyDirtySet);
      final imported = await BackupService(dao).importJson(json);
      expect(imported.ok, isTrue);
      expect(await dao.getSetting(historySyncDirtyKey), historyDirtyClear);
    },
  );

  test(
    'HK/US quoteObservationIsToday & slash dates, FX force-refresh, CoinGecko USD conversion, and InstrumentDetailPage archived filter',
    () async {
      // 1. Slash HK date parsing
      expect(parseMarketQuoteDate('2026/10/13 16:08:06'), '2026-10-13');

      // 2. US afternoon live session on China National Day (2026-10-02 02:00 CST
      //    == 2026-10-01 14:00 EDT) must count as today for US stocks.
      final usSessionNow = DateTime.utc(2026, 10, 1, 18, 0);
      expect(
        quoteObservationIsToday(
          usSessionNow,
          fetchedAt: usSessionNow,
          quoteDate: '2026-10-01',
          source: MarketSource.sina,
          symbol: 'sina:usAAPL',
          currency: 'USD',
        ),
        isTrue,
      );
      // China-only holiday (2026-10-02 11:00 CST): HK market is open -> true.
      final cnHolidayHkOpen = DateTime.utc(2026, 10, 2, 3, 0);
      expect(
        quoteObservationIsToday(
          cnHolidayHkOpen,
          fetchedAt: cnHolidayHkOpen,
          quoteDate: '2026-10-02',
          source: MarketSource.sina,
          symbol: 'sina:hk00700',
          currency: 'HKD',
        ),
        isTrue,
      );
      // HK-only holiday (2026-07-01 11:00 CST): HK market closed -> false.
      final hkHoliday = DateTime.utc(2026, 7, 1, 3, 0);
      expect(
        quoteObservationIsToday(
          hkHoliday,
          fetchedAt: hkHoliday,
          quoteDate: '2026-07-01',
          source: MarketSource.sina,
          symbol: 'sina:hk00700',
          currency: 'HKD',
        ),
        isFalse,
      );

      // 3. CoinGecko CNY quote converted into USD for USD crypto holding, AND
      //    MarketService.refreshAll() force-refreshes FX rates even within 24h TTL.
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '默认', type: 'general'),
      );
      final btcId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: 'Bitcoin',
          assetType: AssetType.crypto.storageName,
          marketSource: const Value('coingecko'),
          symbol: const Value('bitcoin'),
          quantity: const Value(1),
          costPrice: const Value(90000),
          latestPrice: const Value(95000),
          currency: const Value('USD'),
        ),
      );
      // Seed recent (within 24h TTL) cached USD FX = 7.00.
      await dao.upsertPriceCache(
        PriceCacheCompanion(
          symbol: const Value('forex:USD'),
          source: const Value('forex'),
          name: const Value('USD'),
          price: const Value(7.00),
          currency: const Value('CNY'),
          fetchedAt: Value(DateTime.now().subtract(const Duration(hours: 2))),
        ),
      );
      final fxSource = _DatedQuoteSource(
        MarketSource.forex,
        price: 7.20,
        quoteDate: todayKey(),
      );
      final cgSource = _DatedQuoteSource(
        MarketSource.coingecko,
        price: 720000.0, // CNY
        quoteDate: todayKey(),
      );
      final mkt = MarketService(
        dao,
        sources: {
          MarketSource.forex: fxSource,
          MarketSource.coingecko: cgSource,
        },
      );
      final res = await mkt.refreshAll();
      expect(res.failed, 0);
      // USD FX must have been force-refreshed from 7.00 -> 7.20!
      final rates = await mkt.loadCnyRates(['USD']);
      expect(rates['USD'], closeTo(7.20, 1e-6));
      // BTC USD holding must store 720,000 / 7.20 = 100,000 USD (NOT 720,000!).
      final btc = (await dao.getHolding(btcId))!;
      expect(btc.latestPrice, closeTo(100000.0, 1e-4));
    },
  );

  testWidgets(
    'InstrumentDetailPage excludes archived holdings from merged totals when active holdings exist',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accA = await dao.createAccount(
        AccountsCompanion.insert(name: '证券A', type: 'general'),
      );
      final accB = await dao.createAccount(
        AccountsCompanion.insert(name: '证券B', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accA,
          name: '黄金ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh518880'),
          quantity: const Value(1000),
          costPrice: const Value(5.0),
          latestPrice: const Value(6.0),
          currency: const Value('CNY'),
          archived: const Value(false),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accB,
          name: '黄金ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh518880'),
          quantity: const Value(500),
          costPrice: const Value(5.0),
          latestPrice: const Value(6.0),
          currency: const Value('CNY'),
          archived: const Value(true),
        ),
      );
      final key = instrumentKeyForHolding(
        (await dao.getHoldings()).first,
      );
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          hideAmountsProvider.overrideWith((ref) => false),
          cnyRatesProvider.overrideWith((ref) async => const {}),
          priceCacheProvider.overrideWith((ref) async => const {}),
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

      // Active value is 1000 * 6.0 = 6,000.00 (NOT 1500 * 6.0 = 9,000.00!).
      expect(find.textContaining('6,000.00'), findsWidgets);
      expect(find.textContaining('9,000.00'), findsNothing);
    },
  );
}

class _SinaRecordingHistorySource extends HistoryDataSource {
  _SinaRecordingHistorySource(this._fn) : super(MarketSource.sina);
  final Future<DailyPriceHistory> Function(String, DateTime, DateTime) _fn;

  @override
  Future<DailyPriceHistory> fetch(String symbol, DateTime from, DateTime to) =>
      _fn(symbol, from, to);
}

class _DatedQuoteSource extends MarketDataSource {
  _DatedQuoteSource(
    super.source, {
    required this.price,
    required this.quoteDate,
    this.prevClose,
  });

  final double price;
  final String quoteDate;
  final double? prevClose;

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) async => [
    for (final s in symbols)
      MarketQuote(
        symbol: s,
        source: source,
        name: s,
        price: price,
        currency: 'CNY',
        prevClose: prevClose,
        change: prevClose == null ? null : price - prevClose!,
        changePct: prevClose == null ? null : (price - prevClose!) / prevClose!,
        quoteDate: quoteDate,
        fetchedAt: DateTime.now(),
      ),
  ];
}

class _RecordingHistorySource extends HistoryDataSource {
  _RecordingHistorySource(this._fn) : super(MarketSource.eastmoney);
  final Future<DailyPriceHistory> Function(String, DateTime, DateTime) _fn;

  @override
  Future<DailyPriceHistory> fetch(String symbol, DateTime from, DateTime to) =>
      _fn(symbol, from, to);
}

class _DelayedQuoteSource extends MarketDataSource {
  _DelayedQuoteSource(super.source, {this.gate, required this.price});
  final Future<void>? gate;
  final double price;
  int calls = 0;

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) async {
    calls++;
    if (gate != null) await gate;
    return [
      for (final s in symbols)
        MarketQuote(
          symbol: s,
          source: source,
          name: s,
          price: price,
          currency: 'CNY',
          fetchedAt: DateTime.now(),
        ),
    ];
  }
}
