import 'dart:async';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/portfolio_intraday.dart';
import 'package:asset_tracker/services/market/market_data_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubSource implements MarketDataSource {
  _StubSource(this.source, this._handler);

  @override
  final MarketSource source;
  final Future<List<MarketQuote>> Function(List<String> symbols) _handler;
  int calls = 0;

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) {
    calls++;
    return _handler(symbols);
  }
}

void main() {
  test(
    'MarketService.refreshAll persists fast Sina quotes before slow Eastmoney finishes',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '主账户', type: 'general'),
      );
      final etfId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '沪深300ETF',
          assetType: 'etf',
          marketSource: const Value('sina'),
          symbol: const Value('sh510300'),
          quantity: const Value(1000),
          costPrice: const Value(4.0),
          latestPrice: const Value(4.0),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '场外基金A',
          assetType: 'mutual_fund',
          marketSource: const Value('eastmoney'),
          symbol: const Value('000001'),
          quantity: const Value(1000),
          costPrice: const Value(1.0),
          latestPrice: const Value(1.0),
        ),
      );

      final slowFund = Completer<List<MarketQuote>>();
      final sinaFetched = Completer<void>();
      final market = MarketService(
        dao,
        sources: {
          MarketSource.sina: _StubSource(MarketSource.sina, (symbols) async {
            final res = [
              for (final s in symbols)
                MarketQuote(
                  symbol: s,
                  source: MarketSource.sina,
                  name: '沪深300ETF',
                  price: 4.25,
                  currency: 'CNY',
                  fetchedAt: DateTime.now(),
                ),
            ];
            if (!sinaFetched.isCompleted) sinaFetched.complete();
            return res;
          }),
          MarketSource.eastmoney: _StubSource(
            MarketSource.eastmoney,
            (_) => slowFund.future,
          ),
        },
      );

      final refreshFuture = market.refreshAll();
      await sinaFetched.future;
      // Allow the Sina transaction microtasks to commit while Eastmoney is
      // still blocked on slowFund.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final etfMidFlight = await dao.getHolding(etfId);
      expect(
        etfMidFlight!.latestPrice,
        closeTo(4.25, 1e-6),
        reason: 'Fast Sina quotes must persist without waiting for slow sources',
      );

      slowFund.complete([
        MarketQuote(
          symbol: '000001',
          source: MarketSource.eastmoney,
          name: '场外基金A',
          price: 1.05,
          currency: 'CNY',
          fetchedAt: DateTime.now(),
        ),
      ]);
      final result = await refreshFuture;
      expect(result.updated, 2);
      expect(result.failed, 0);
    },
  );

  test(
    'MarketService.refreshLive skips off-market eastmoney funds during A-share open',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '主账户', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '沪深300ETF',
          assetType: 'etf',
          marketSource: const Value('sina'),
          symbol: const Value('sh510300'),
          quantity: const Value(1000),
          costPrice: const Value(4.0),
          latestPrice: const Value(4.0),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '场外基金A',
          assetType: 'mutual_fund',
          marketSource: const Value('eastmoney'),
          symbol: const Value('000001'),
          quantity: const Value(1000),
          costPrice: const Value(1.0),
          latestPrice: const Value(1.0),
        ),
      );

      final sina = _StubSource(MarketSource.sina, (symbols) async => [
        for (final s in symbols)
          MarketQuote(
            symbol: s,
            source: MarketSource.sina,
            name: '沪深300ETF',
            price: 4.18,
            currency: 'CNY',
            fetchedAt: DateTime.now(),
          ),
      ]);
      final eastmoney = _StubSource(MarketSource.eastmoney, (_) async => []);
      final market = MarketService(
        dao,
        sources: {MarketSource.sina: sina, MarketSource.eastmoney: eastmoney},
      );

      // Wednesday 10:30 CST (02:30 UTC) — A-share morning session open.
      final aShareOpen = DateTime.utc(2026, 12, 9, 2, 30);
      final result = await market.refreshLive(now: aShareOpen);
      expect(result.updated, 1);
      expect(sina.calls, 1);
      expect(eastmoney.calls, 0);
    },
  );

  test(
    'liveTodayEarningProvider stays live while historySyncProvider is loading',
    () async {
      final now = DateTime.now();
      final todayStr = todayKey(now);
      final yesterdayStr = todayKey(now.subtract(const Duration(days: 1)));

      final yesterdaySnap = SnapshotRow(
        date: yesterdayStr,
        currency: 'CNY',
        totalValue: 4000,
        totalCost: 4000,
        liabilities: 0,
        holdingValues: encodeHoldingValues([
          const DayHoldingValue(
            holdingId: 1,
            name: '沪深300ETF',
            type: AssetType.etf,
            value: 4000,
            cost: 4000,
            liability: false,
          ),
        ]),
        createdAt: now.subtract(const Duration(days: 1)),
      );
      final todaySnap = SnapshotRow(
        date: todayStr,
        currency: 'CNY',
        totalValue: 4050,
        totalCost: 4000,
        liabilities: 0,
        holdingValues: encodeHoldingValues([
          const DayHoldingValue(
            holdingId: 1,
            name: '沪深300ETF',
            type: AssetType.etf,
            value: 4050,
            cost: 4000,
            liability: false,
          ),
        ]),
        createdAt: now,
      );
      final liveHolding = HoldingRow(
        id: 1,
        accountId: 1,
        name: '沪深300ETF',
        assetType: 'etf',
        marketSource: 'sina',
        symbol: 'sh510300',
        quantity: 1000,
        costPrice: 4.0,
        latestPrice: 4.20, // +150 above today's 4050 snapshot -> +200 total today
        currency: 'CNY',
        archived: false,
        costRecorded: true,
        createdAt: now,
        updatedAt: now.add(const Duration(seconds: 5)),
      );

      final neverDone = Completer<dynamic>();
      final container = ProviderContainer(
        overrides: [
          snapshotsProvider.overrideWith(
            (ref) => Stream.value([yesterdaySnap, todaySnap]),
          ),
          holdingsProvider.overrideWith((ref) => Stream.value([liveHolding])),
          transactionsProvider.overrideWith((ref) => Stream.value(const [])),
          historyDirtyFlagProvider.overrideWith((ref) => Stream.value(null)),
          historySyncProvider.overrideWith((ref) async {
            await neverDone.future;
            return null;
          }),
          cnyRatesProvider.overrideWith((ref) async => const {}),
          priceCacheProvider.overrideWith((ref) async => const {}),
        ],
      );
      addTearDown(container.dispose);

      // Let stream providers emit their initial values.
      await container.read(snapshotsProvider.future);
      await container.read(holdingsProvider.future);
      await container.read(transactionsProvider.future);
      await container.read(historyDirtyFlagProvider.future);
      // Kick historySyncProvider so it sits in loading state.
      container.read(historySyncProvider);

      final live = container.read(liveTodayEarningProvider);
      expect(live, isNotNull);
      expect(live!.live, isTrue);
      expect(live.profit, closeTo(200.0, 1e-6));
    },
  );

  test(
    'liveTodayEarningProvider uses yesterday baseline before today snapshot exists, but refuses multi-day gaps',
    () async {
      final now = DateTime.now();
      final yesterdayStr = todayKey(
        chinaMarketTime(now).subtract(const Duration(days: 1)),
      );
      final staleStr = todayKey(
        chinaMarketTime(now).subtract(const Duration(days: 3)),
      );

      final liveHolding = HoldingRow(
        id: 1,
        accountId: 1,
        name: '沪深300ETF',
        assetType: 'etf',
        marketSource: 'sina',
        symbol: 'sh510300',
        quantity: 1000,
        costPrice: 4.0,
        latestPrice: 4.25,
        currency: 'CNY',
        archived: false,
        costRecorded: true,
        createdAt: now,
        updatedAt: now,
      );

      // Case A: Yesterday snapshot exists -> immediate live P&L = 4250 - 4000 = +250.
      final yesterdaySnap = SnapshotRow(
        date: yesterdayStr,
        currency: 'CNY',
        totalValue: 4000,
        totalCost: 4000,
        liabilities: 0,
        createdAt: now.subtract(const Duration(days: 1)),
      );
      final c1 = ProviderContainer(
        overrides: [
          snapshotsProvider.overrideWith((ref) => Stream.value([yesterdaySnap])),
          holdingsProvider.overrideWith((ref) => Stream.value([liveHolding])),
          transactionsProvider.overrideWith((ref) => Stream.value(const [])),
          historyDirtyFlagProvider.overrideWith((ref) => Stream.value(null)),
          cnyRatesProvider.overrideWith((ref) async => const {}),
          priceCacheProvider.overrideWith((ref) async => const {}),
        ],
      );
      addTearDown(c1.dispose);
      await c1.read(snapshotsProvider.future);
      await c1.read(holdingsProvider.future);
      await c1.read(transactionsProvider.future);
      await c1.read(historyDirtyFlagProvider.future);

      final live = c1.read(liveTodayEarningProvider);
      expect(live, isNotNull);
      expect(live!.live, isTrue);
      expect(live.profit, closeTo(250.0, 1e-6));

      // Case B: Snapshot is 3 days old (gap) -> returns null rather than fabricating 1-day P&L.
      final staleSnap = SnapshotRow(
        date: staleStr,
        currency: 'CNY',
        totalValue: 4000,
        totalCost: 4000,
        liabilities: 0,
        createdAt: now.subtract(const Duration(days: 3)),
      );
      final c2 = ProviderContainer(
        overrides: [
          snapshotsProvider.overrideWith((ref) => Stream.value([staleSnap])),
          holdingsProvider.overrideWith((ref) => Stream.value([liveHolding])),
          transactionsProvider.overrideWith((ref) => Stream.value(const [])),
          historyDirtyFlagProvider.overrideWith((ref) => Stream.value(null)),
          cnyRatesProvider.overrideWith((ref) async => const {}),
          priceCacheProvider.overrideWith((ref) async => const {}),
        ],
      );
      addTearDown(c2.dispose);
      await c2.read(snapshotsProvider.future);
      await c2.read(holdingsProvider.future);
      await c2.read(transactionsProvider.future);
      await c2.read(historyDirtyFlagProvider.future);

      expect(c2.read(liveTodayEarningProvider), isNull);
    },
  );

  test(
    'liveTodayEarningProvider treats historyDirtyClear ("0") as clean and suppresses live delta only when historyDirtySet ("1")',
    () async {
      final now = DateTime.now();
      final yesterdayStr = todayKey(
        chinaMarketTime(now).subtract(const Duration(days: 1)),
      );
      final yesterdaySnap = SnapshotRow(
        date: yesterdayStr,
        currency: 'CNY',
        totalValue: 4000,
        totalCost: 4000,
        liabilities: 0,
        createdAt: now.subtract(const Duration(days: 1)),
      );
      final liveHolding = HoldingRow(
        id: 1,
        accountId: 1,
        name: '沪深300ETF',
        assetType: 'etf',
        marketSource: 'sina',
        symbol: 'sh510300',
        quantity: 1000,
        costPrice: 4.0,
        latestPrice: 4.25,
        currency: 'CNY',
        archived: false,
        costRecorded: true,
        createdAt: now,
        updatedAt: now,
      );

      final cleanContainer = ProviderContainer(
        overrides: [
          snapshotsProvider.overrideWith((ref) => Stream.value([yesterdaySnap])),
          holdingsProvider.overrideWith((ref) => Stream.value([liveHolding])),
          transactionsProvider.overrideWith((ref) => Stream.value(const [])),
          historyDirtyFlagProvider.overrideWith(
            (ref) => Stream.value(historyDirtyClear),
          ),
          cnyRatesProvider.overrideWith((ref) async => const {}),
          priceCacheProvider.overrideWith((ref) async => const {}),
        ],
      );
      addTearDown(cleanContainer.dispose);
      await cleanContainer.read(snapshotsProvider.future);
      await cleanContainer.read(holdingsProvider.future);
      await cleanContainer.read(transactionsProvider.future);
      await cleanContainer.read(historyDirtyFlagProvider.future);

      final cleanLive = cleanContainer.read(liveTodayEarningProvider);
      expect(cleanLive, isNotNull);
      expect(cleanLive!.live, isTrue);
      expect(cleanLive.profit, closeTo(250.0, 1e-6));

      final dirtyContainer = ProviderContainer(
        overrides: [
          snapshotsProvider.overrideWith((ref) => Stream.value([yesterdaySnap])),
          holdingsProvider.overrideWith((ref) => Stream.value([liveHolding])),
          transactionsProvider.overrideWith((ref) => Stream.value(const [])),
          historyDirtyFlagProvider.overrideWith(
            (ref) => Stream.value(historyDirtySet),
          ),
          cnyRatesProvider.overrideWith((ref) async => const {}),
          priceCacheProvider.overrideWith((ref) async => const {}),
        ],
      );
      addTearDown(dirtyContainer.dispose);
      await dirtyContainer.read(snapshotsProvider.future);
      await dirtyContainer.read(holdingsProvider.future);
      await dirtyContainer.read(transactionsProvider.future);
      await dirtyContainer.read(historyDirtyFlagProvider.future);

      expect(dirtyContainer.read(liveTodayEarningProvider), isNull);
    },
  );
}
