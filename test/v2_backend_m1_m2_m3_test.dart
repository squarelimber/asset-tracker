import 'dart:convert';

import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/uuid_v7.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/instrument_registry.dart';
import 'package:asset_tracker/domain/performance_metrics.dart';
import 'package:asset_tracker/domain/smooth_history.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/services/backup_service.dart';
import 'package:asset_tracker/services/data_migration_service.dart';
import 'package:asset_tracker/services/market/caching_history_source.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/market_data_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/services/market/server_market_proxy.dart';
import 'package:asset_tracker/sync/event_sync_service.dart';
import 'package:asset_tracker/sync/sync_api.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _RecordingQuoteSource extends MarketDataSource {
  _RecordingQuoteSource(super.source, this._handler);

  final Future<List<MarketQuote>> Function(List<String> symbols) _handler;
  final List<List<String>> calls = [];

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) {
    calls.add(List<String>.from(symbols));
    return _handler(symbols);
  }
}

class _RecordingHistorySource extends HistoryDataSource {
  _RecordingHistorySource(super.source, this._handler);

  final Future<DailyPriceHistory> Function(
    String symbol,
    DateTime from,
    DateTime to,
  )
  _handler;
  final List<({String symbol, DateTime from, DateTime to})> calls = [];

  @override
  Future<DailyPriceHistory> fetch(String symbol, DateTime from, DateTime to) {
    calls.add((symbol: symbol, from: from, to: to));
    return _handler(symbol, from, to);
  }
}

AppDatabase _openMemoryDb() => AppDatabase(NativeDatabase.memory());

void main() {
  group('M1: ServerMarketProxyClient & Proxy adapters', () {
    test('serves quotes via proxy with bearer auth and falls back only for missing symbols', () async {
      String? seenAuth;
      final mockHttp = MockClient((req) async {
        seenAuth = req.headers['Authorization'];
        expect(req.url.path, '/api/market/quotes');
        expect(req.url.queryParameters['source'], 'sina');
        return http.Response(
          jsonEncode({
            'quotes': [
              {
                'symbol': 'sh518880',
                'ok': true,
                'name': '黄金ETF',
                'price': 8.62,
                'currency': 'CNY',
                'prevClose': 8.55,
                'change': 0.07,
                'changePct': 0.82,
                'quoteDate': '2026-12-09',
                'fetchedAt': '2026-12-09T06:00:00Z',
              },
              {
                'symbol': 'sh510300',
                'ok': false,
                'error': 'cache miss',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final proxy = ServerMarketProxyClient(
        () async => (url: 'https://sync.example.com/', token: 'secret-tok'),
        client: mockHttp,
      );
      final direct = _RecordingQuoteSource(MarketSource.sina, (syms) async {
        return [
          for (final s in syms)
            MarketQuote(
              symbol: s,
              source: MarketSource.sina,
              name: '沪深300ETF',
              price: 4.15,
              currency: 'CNY',
              fetchedAt: DateTime(2026, 12, 9),
            ),
        ];
      });

      final adapter = ProxyMarketDataSource(
        source: MarketSource.sina,
        proxy: proxy,
        directFallback: direct,
      );

      final quotes = await adapter.fetch(['sh518880', 'sh510300']);
      expect(seenAuth, 'Bearer secret-tok');
      expect(quotes.length, 2);
      expect(quotes[0].symbol, 'sh518880');
      expect(quotes[0].price, 8.62);
      expect(quotes[1].symbol, 'sh510300');
      expect(quotes[1].price, 4.15);
      // Direct fallback was ONLY invoked for the missed symbol.
      expect(direct.calls, [
        ['sh510300'],
      ]);
    });

    test('falls back directly when proxy is unconfigured or returns 500', () async {
      final unconfigured = ServerMarketProxyClient(() async => null);
      final direct = _RecordingHistorySource(
        MarketSource.sina,
        (s, from, to) async => {'2026-12-08': 8.55},
      );
      final adapter = ProxyHistoryDataSource(
        source: MarketSource.sina,
        proxy: unconfigured,
        directFallback: direct,
      );
      final res = await adapter.fetch(
        'sh518880',
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 8),
      );
      expect(res, {'2026-12-08': 8.55});
      expect(direct.calls.length, 1);

      final failingProxy = ServerMarketProxyClient(
        () async => (url: 'https://sync.example.com', token: null),
        client: MockClient((_) async => http.Response('err', 500)),
      );
      final adapter2 = ProxyHistoryDataSource(
        source: MarketSource.sina,
        proxy: failingProxy,
        directFallback: direct,
      );
      final res2 = await adapter2.fetch(
        'sh518880',
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 8),
      );
      expect(res2, {'2026-12-08': 8.55});
      expect(direct.calls.length, 2);
    });
  });

  group('M1: Solution A Balance Calibration', () {
    late AppDatabase db;
    late AssetDao dao;
    late TransactionService txService;

    setUp(() {
      db = _openMemoryDb();
      dao = AssetDao(db);
      txService = TransactionService(dao);
    });

    tearDown(() => db.close());

    test('calibrates operating cash (0 fake P/L), yield-bearing wealth (+yield), and liability, and rolls back cleanly', () async {
      final operatingAccId = await dao.createAccount(
        AccountsCompanion.insert(
          name: '招商银行工资卡',
          type: 'bank',
          isOperating: const Value(true),
        ),
      );
      final wealthAccId = await dao.createAccount(
        AccountsCompanion.insert(
          name: '支付宝理财',
          type: 'fund_platform',
          isOperating: const Value(false),
        ),
      );

      final cashId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: operatingAccId,
          name: '活期余额',
          assetType: AssetType.cash.storageName,
          quantity: const Value(10000),
          costPrice: const Value(10000),
          costRecorded: const Value(true),
          purchaseDate: Value(DateTime(2026, 11, 1)),
        ),
      );
      final yuebaoId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: wealthAccId,
          name: '余额宝',
          assetType: AssetType.liquidWealth.storageName,
          quantity: const Value(50000),
          costPrice: const Value(50000),
          costRecorded: const Value(true),
          purchaseDate: Value(DateTime(2026, 11, 1)),
        ),
      );
      final cardId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: operatingAccId,
          name: '招行信用卡',
          assetType: AssetType.liability.storageName,
          quantity: const Value(3200),
          costPrice: const Value(1),
          purchaseDate: Value(DateTime(2026, 11, 1)),
        ),
      );

      final res = await txService.calibrateBalances([
        BalanceCalibrationInput(
          holdingId: cashId,
          newBalance: 8500,
          occurredAt: DateTime(2026, 12, 1),
        ),
        BalanceCalibrationInput(
          holdingId: yuebaoId,
          newBalance: 50420,
          occurredAt: DateTime(2026, 12, 1),
        ),
        BalanceCalibrationInput(
          holdingId: cardId,
          newBalance: 1200,
          occurredAt: DateTime(2026, 12, 1),
        ),
        // No-op calibration should be skipped cleanly.
        BalanceCalibrationInput(
          holdingId: cardId,
          newBalance: 1200,
          occurredAt: DateTime(2026, 12, 1),
        ),
      ]);

      expect(res.ok, isTrue);
      expect(res.calibratedCount, 3);
      expect(res.skipped, 1);

      final cashAfter = (await dao.getHolding(cashId))!;
      expect(cashAfter.quantity, 8500);
      expect(cashAfter.costPrice, 8500); // Operating cash: 0 fake P/L!

      final yuebaoAfter = (await dao.getHolding(yuebaoId))!;
      expect(yuebaoAfter.quantity, 50420);
      expect(yuebaoAfter.costPrice, 50000); // Yield-bearing: +420 yield!

      final cardAfter = (await dao.getHolding(cardId))!;
      expect(cardAfter.quantity, 1200);

      // SmoothHistoryCalculator respects operating vs yield calibration semantics.
      final smooth = const SmoothHistoryCalculator();
      final cashFlows = await dao.getTransactionsForHolding(cashId);
      final cashPrincipal = smooth.amountPrincipal(
        cashAfter,
        cashFlows,
        from: DateTime(2026, 11, 28),
        to: DateTime(2026, 12, 2),
        today: DateTime(2026, 12, 2),
      );
      expect(cashPrincipal['2026-11-30'], closeTo(10000, 1e-6));
      expect(cashPrincipal['2026-12-01'], closeTo(8500, 1e-6));

      final yuebaoFlows = await dao.getTransactionsForHolding(yuebaoId);
      final yuebaoPrincipal = smooth.amountPrincipal(
        yuebaoAfter,
        yuebaoFlows,
        from: DateTime(2026, 11, 28),
        to: DateTime(2026, 12, 2),
        today: DateTime(2026, 12, 2),
      );
      expect(yuebaoPrincipal['2026-11-30'], closeTo(50000, 1e-6));
      expect(yuebaoPrincipal['2026-12-01'], closeTo(50000, 1e-6));

      // Rollback restores exact original balances and principals.
      for (final item in res.items) {
        final undo = await txService.remove(item.transactionId);
        expect(undo.ok, isTrue);
      }
      expect((await dao.getHolding(cashId))!.quantity, closeTo(10000, 1e-6));
      expect((await dao.getHolding(cashId))!.costPrice, closeTo(10000, 1e-6));
      expect((await dao.getHolding(yuebaoId))!.quantity, closeTo(50000, 1e-6));
      expect((await dao.getHolding(yuebaoId))!.costPrice, closeTo(50000, 1e-6));
      expect((await dao.getHolding(cardId))!.quantity, closeTo(3200, 1e-6));
    });

    test('rejects share-based holding calibration', () async {
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '券商', type: 'broker'),
      );
      final etfId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '黄金ETF',
          assetType: AssetType.etf.storageName,
          symbol: const Value('518880'),
          quantity: const Value(1000),
          costPrice: const Value(8.55),
        ),
      );
      final res = await txService.calibrateBalances([
        BalanceCalibrationInput(holdingId: etfId, newBalance: 1200),
      ]);
      expect(res.ok, isFalse);
      expect(res.message, contains('份额类资产'));
    });
  });

  group('M2: Local PriceHistory, FxHistory & CachingHistoryDataSource', () {
    late AppDatabase db;
    late AssetDao dao;

    setUp(() {
      db = _openMemoryDb();
      dao = AssetDao(db);
    });

    tearDown(() => db.close());

    test('serves covered ranges offline with 0 upstream calls and fetches only missing tail incrementally', () async {
      final dataset = {
        '2026-11-01': 8.10,
        '2026-11-02': 8.15,
        '2026-11-05': 8.20,
        '2026-11-10': 8.30,
        '2026-11-12': 8.40,
        '2026-11-15': 8.55,
      };
      var shouldThrow = false;
      final upstream = _RecordingHistorySource(MarketSource.sina, (
        sym,
        from,
        to,
      ) async {
        if (shouldThrow) throw Exception('offline');
        final fromStr =
            '${from.year}-${from.month.toString().padLeft(2, '0')}-${from.day.toString().padLeft(2, '0')}';
        final toStr =
            '${to.year}-${to.month.toString().padLeft(2, '0')}-${to.day.toString().padLeft(2, '0')}';
        return {
          for (final e in dataset.entries)
            if (e.key.compareTo(fromStr) >= 0 && e.key.compareTo(toStr) <= 0)
              e.key: e.value,
        };
      });

      final cached = CachingHistoryDataSource(
        dao: dao,
        upstream: upstream,
        clock: () => DateTime(2026, 12, 1),
      );

      // 1. Cold fetch populates local SQLite PriceHistory.
      final first = await cached.fetch(
        'sh518880',
        DateTime(2026, 11, 1),
        DateTime(2026, 11, 10),
      );
      expect(first.keys, containsAll(['2026-11-01', '2026-11-10']));
      expect(upstream.calls.length, 1);

      // 2. Offline repeat fetch (same window & sub-window) makes ZERO upstream calls.
      shouldThrow = true;
      final second = await cached.fetch(
        'sh518880',
        DateTime(2026, 11, 2),
        DateTime(2026, 11, 10),
      );
      expect(second, {'2026-11-02': 8.15, '2026-11-05': 8.20, '2026-11-10': 8.30});
      expect(upstream.calls.length, 1);

      // 3. Extending tail to Nov 15 only fetches incremental slice (Nov 7..Nov 15).
      shouldThrow = false;
      final third = await cached.fetch(
        'sh518880',
        DateTime(2026, 11, 1),
        DateTime(2026, 11, 15),
      );
      expect(third['2026-11-15'], 8.55);
      expect(upstream.calls.length, 2);
      expect(upstream.calls.last.from, DateTime(2026, 11, 7));
      expect(upstream.calls.last.to, DateTime(2026, 11, 15));
    });

    test('MarketService.loadCnyRates persists FX observations into FxHistory', () async {
      final market = MarketService(
        dao,
        sources: {
          MarketSource.forex: _RecordingQuoteSource(MarketSource.forex, (
            syms,
          ) async {
            return [
              MarketQuote(
                symbol: 'USD',
                source: MarketSource.forex,
                name: '美元/人民币',
                price: 7.24,
                currency: 'CNY',
                quoteDate: '2026-12-09',
                fetchedAt: DateTime(2026, 12, 9, 10),
              ),
            ];
          }),
        },
      );

      final rates = await market.loadCnyRates(['USD']);
      expect(rates['USD'], 7.24);
      final stored = await dao.getFxRateOnOrBefore('USD', '2026-12-09');
      expect(stored, 7.24);
    });
  });

  group('M2: PerformanceCalculator (TWR, XIRR, Drawdown, Sharpe) & FX Attribution', () {
    test('TWR stays immune to large external deposit while capturing true return and drawdown', () {
      SnapshotRow snap(String date, double value, double cost) => SnapshotRow(
        date: date,
        currency: 'CNY',
        totalValue: value,
        totalCost: cost,
        liabilities: 0,
        createdAt: DateTime.parse(date),
      );

      // Day 1: 100k value, 100k cost
      // Day 2: +10% gain -> 110k value, 100k cost
      // Day 3: +100k external deposit (flat day) -> 210k value, 200k cost (0% TWR!)
      // Day 4: -10% drop on 210k -> 189k value, 200k cost (max drawdown = 10%)
      // Day 5: recovers to 210k -> 210k value, 200k cost (recovery = 1 day)
      final snapshots = [
        snap('2026-01-01', 100000, 100000),
        snap('2026-01-02', 110000, 100000),
        snap('2026-01-03', 210000, 200000),
        snap('2026-01-04', 189000, 200000),
        snap('2026-01-05', 210000, 200000),
      ];

      final summary = const PerformanceCalculator().compute(
        snapshots,
        minAnnualizeDays: 0,
      );
      // Cumulative TWR = (1.10) * (1.00) * (0.90) * (210/189) - 1 = +10.0%
      expect(summary.twr, closeTo(0.10, 1e-6));
      expect(summary.maxDrawdown, closeTo(-0.10, 1e-6));
      expect(summary.maxDrawdownStart, '2026-01-02');
      expect(summary.maxDrawdownEnd, '2026-01-04');
      expect(summary.recoveryDays, 1);
      expect(summary.annualizedVolatility, isNotNull);
      expect(summary.sharpeRatio, isNotNull);
    });

    test('XIRR matches exact 1-year annualized return', () {
      SnapshotRow snap(String date, double value, double cost) => SnapshotRow(
        date: date,
        currency: 'CNY',
        totalValue: value,
        totalCost: cost,
        liabilities: 0,
        createdAt: DateTime.parse(date),
      );
      final summary = const PerformanceCalculator().compute([
        snap('2025-01-01', 10000, 10000),
        snap('2026-01-01', 11000, 10000),
      ]);
      expect(summary.xirr, closeTo(0.10, 1e-4));
    });

    test('attributeCurrencyReturn satisfies assetGainCny + fxGainCny == totalGainCny exactly', () {
      final attr = attributeCurrencyReturn(
        marketNative: 1200,
        costNative: 1000,
        costFxRate: 7.0,
        currentFxRate: 7.35,
      );
      expect(attr.assetGainCny, closeTo(1400, 1e-9)); // +200 USD * 7.0
      expect(attr.fxGainCny, closeTo(420, 1e-9)); // 1200 USD * +0.35
      expect(attr.assetGainCny + attr.fxGainCny, closeTo(attr.totalGainCny, 1e-9));
      expect(attr.assetReturnPct, closeTo(0.20, 1e-9));
      expect(attr.fxReturnPct, closeTo(0.05, 1e-9));
    });
  });

  group('M3: UuidV7, HlcClock, Instruments deduplication & EventSyncService', () {
    test('UuidV7 generates strictly monotonic valid v7 strings', () {
      final ids = [for (var i = 0; i < 50; i++) UuidV7.generate()];
      final v7Pattern = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      for (var i = 0; i < ids.length; i++) {
        expect(v7Pattern.hasMatch(ids[i]), isTrue);
        if (i > 0) {
          expect(ids[i].compareTo(ids[i - 1]), greaterThan(0));
        }
      }
    });

    test('HlcClock preserves causal order across skewed clocks', () {
      final devA = HlcClock('dev-a');
      final devB = HlcClock('dev-b');
      final t1 = devA.tick(DateTime.utc(2026, 12, 9, 10, 0, 0));
      // Device B's wall clock is 5 minutes behind Device A.
      final t2 = devB.receive(t1, DateTime.utc(2026, 12, 9, 9, 55, 0));
      expect(HlcClock.compare(t2, t1), greaterThan(0));
    });

    test('Instruments deduplicates same ETF across two accounts and DataMigrationService preserves v20 columns', () async {
      final db = _openMemoryDb();
      addTearDown(db.close);
      await DataMigrationService(db).run();
      final dao = AssetDao(db);

      final brokerA = await dao.createAccount(
        AccountsCompanion.insert(name: '华泰证券', type: 'broker'),
      );
      final brokerB = await dao.createAccount(
        AccountsCompanion.insert(name: '东方财富', type: 'broker'),
      );

      final h1 = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: brokerA,
          name: '黄金ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('518880'),
          quantity: const Value(1000),
          costPrice: const Value(8.55),
        ),
      );
      final h2 = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: brokerB,
          name: '华安黄金ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh518880'),
          quantity: const Value(500),
          costPrice: const Value(8.60),
        ),
      );

      final linked = await dao.backfillInstrumentsForAllHoldings();
      expect(linked, 2);

      final instruments = await dao.getInstruments();
      expect(instruments.length, 1);
      expect(instruments.first.canonicalKey, 'sina:sh518880');

      final row1 = (await dao.getHolding(h1))!;
      final row2 = (await dao.getHolding(h2))!;
      expect(row1.instrumentUuid, isNotNull);
      expect(row1.instrumentUuid, row2.instrumentUuid);

      final grouped = groupHoldingsByInstrument([row1, row2]);
      expect(grouped.length, 1);
      expect(grouped.values.first.length, 2);

      // Backup export & restore preserves UUIDs and re-links instruments cleanly.
      final backupJson = await BackupService(dao).exportJson();
      final importRes = await BackupService(dao).importJson(backupJson);
      expect(importRes.ok, isTrue);
      final restored = await dao.getHoldings();
      expect(restored.every((h) => h.uuid != null && h.instrumentUuid != null), isTrue);
    });

    test('two offline devices converge via EventSyncService with zero ID collisions and HLC LWW', () async {
      // Shared in-memory v2 event server simulating /api/sync/events.
      final serverLog = <Map<String, dynamic>>[];
      var nextSeq = 0;

      MockClient createServerClient() => MockClient((req) async {
        const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
        if (req.url.path == '/api/sync/events' && req.method == 'GET') {
          final sinceSeq = int.tryParse(req.url.queryParameters['since_seq'] ?? '0') ?? 0;
          final page = serverLog.where((e) => (e['seq'] as int) > sinceSeq).toList();
          final lastSeq = page.isEmpty ? sinceSeq : page.last['seq'] as int;
          return http.Response(
            jsonEncode({'events': page, 'lastSeq': lastSeq, 'hasMore': false}),
            200,
            headers: jsonHeaders,
          );
        }
        if (req.url.path == '/api/sync/events' && req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final incoming = (body['events'] as List).cast<Map<String, dynamic>>();
          var accepted = 0;
          for (final ev in incoming) {
            if (serverLog.any((e) => e['eventId'] == ev['eventId'])) continue;
            nextSeq++;
            serverLog.add({...ev, 'seq': nextSeq});
            accepted++;
          }
          return http.Response(
            jsonEncode({'accepted': accepted, 'lastSeq': nextSeq}),
            200,
            headers: jsonHeaders,
          );
        }
        return http.Response('not found', 404);
      });

      final dbA = _openMemoryDb();
      final dbB = _openMemoryDb();
      addTearDown(dbA.close);
      addTearDown(dbB.close);
      final daoA = AssetDao(dbA);
      final daoB = AssetDao(dbB);

      var timeA = DateTime.utc(2026, 12, 9, 10, 0, 0);
      var timeB = DateTime.utc(2026, 12, 9, 10, 1, 0);

      final syncA = EventSyncService(
        daoA,
        clock: () => timeA,
        apiFactory: (url, token, devId) =>
            SyncApi(url, token: token, deviceId: devId, client: createServerClient()),
      );
      final syncB = EventSyncService(
        daoB,
        clock: () => timeB,
        apiFactory: (url, token, devId) =>
            SyncApi(url, token: token, deviceId: devId, client: createServerClient()),
      );

      // Both devices create accounts offline with the SAME local integer id=1!
      final accAId = await daoA.createAccount(
        AccountsCompanion.insert(id: const Value(1), name: '设备A账户', type: 'bank'),
      );
      final accA = (await daoA.getAccount(accAId))!;
      final holdAId = await daoA.createHolding(
        HoldingsCompanion.insert(
          id: const Value(1),
          accountId: accAId,
          name: '黄金ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('518880'),
          quantity: const Value(100),
          costPrice: const Value(8.55),
        ),
      );
      final holdA = (await daoA.getHolding(holdAId))!;
      await syncA.seedCurrentStateAsEvents();

      await daoB.createAccount(
        AccountsCompanion.insert(id: const Value(1), name: '设备B账户', type: 'broker'),
      );
      await syncB.seedCurrentStateAsEvents();

      const target = (url: 'https://sync.example.com', token: 'tok');

      // Round 1: A pushes, B pulls+pushes, A pulls -> both converge with 2 distinct accounts!
      final rA1 = await syncA.sync(target: target);
      expect(rA1.ok, isTrue);
      expect(rA1.pushed, 2);

      final rB1 = await syncB.sync(target: target);
      expect(rB1.ok, isTrue);
      expect(rB1.applied, 2);
      expect(rB1.pushed, 1);

      final rA2 = await syncA.sync(target: target);
      expect(rA2.ok, isTrue);
      expect(rA2.applied, 1);

      final accountsOnA = await daoA.getAccounts();
      final accountsOnB = await daoB.getAccounts();
      expect(accountsOnA.map((a) => a.name).toSet(), {'设备A账户', '设备B账户'});
      expect(accountsOnB.map((a) => a.name).toSet(), {'设备A账户', '设备B账户'});
      expect(
        (await daoB.getHoldingByUuid(holdA.uuid!))?.name,
        '黄金ETF',
      );

      // Round 2: Concurrent edit to Device A's account name; B edits later -> B's HLC wins on both!
      timeA = DateTime.utc(2026, 12, 9, 10, 5, 0);
      await syncA.recordUpsert(
        entityType: EventEntityTypes.account,
        entityUuid: accA.uuid!,
        payload: EventSyncService.exportAccountPayload(
          accA.copyWith(name: 'A修改名', updatedAt: timeA),
        ),
      );
      await daoA.updateAccount(accA.copyWith(name: 'A修改名'), now: timeA);

      timeB = DateTime.utc(2026, 12, 9, 10, 6, 0);
      final accAOnB = (await daoB.getAccountByUuid(accA.uuid!))!;
      await syncB.recordUpsert(
        entityType: EventEntityTypes.account,
        entityUuid: accA.uuid!,
        payload: EventSyncService.exportAccountPayload(
          accAOnB.copyWith(name: 'B更新名', updatedAt: timeB),
        ),
      );
      await daoB.updateAccount(accAOnB.copyWith(name: 'B更新名'), now: timeB);

      await syncA.sync(target: target);
      await syncB.sync(target: target);
      await syncA.sync(target: target);

      expect((await daoA.getAccountByUuid(accA.uuid!))!.name, 'B更新名');
      expect((await daoB.getAccountByUuid(accA.uuid!))!.name, 'B更新名');

      // Also verify legacy v1 server (404) triggers clean serverUnsupported fallback signal.
      final legacySync = EventSyncService(
        daoA,
        apiFactory: (url, token, devId) => SyncApi(
          url,
          token: token,
          deviceId: devId,
          client: MockClient((_) async => http.Response('not found', 404)),
        ),
      );
      final legacyRes = await legacySync.sync(target: target);
      expect(legacyRes.ok, isFalse);
      expect(legacyRes.serverUnsupported, isTrue);
    });
  });
}
