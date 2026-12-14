import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/core/market_session.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/portfolio_intraday.dart';
import 'package:asset_tracker/services/history_backfill_service.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_intraday.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_page.dart';

/// Flat history source (no price moves).
class _FlatHistorySource extends HistoryDataSource {
  _FlatHistorySource(this.price) : super(MarketSource.eastmoney);

  final double price;

  @override
  Future<DailyPriceHistory> fetch(String symbol, DateTime from, DateTime to) async {
    final out = <String, double>{};
    for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1))) {
      out['${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'] = price;
    }
    return out;
  }
}

/// Fake market: a refresh "fetches" a new price (1.5) for the single holding.
class _FakeMarket extends MarketService {
  _FakeMarket(super.dao, this._dao);

  final AssetDao _dao;
  int refreshes = 0;
  bool get refreshed => refreshes > 0;
  double price = 1.5;

  @override
  Future<MarketRefreshResult> refreshAll() async {
    refreshes++;
    final h = (await _dao.getHoldings()).single;
    await _dao.updateHolding(h.copyWith(latestPrice: price));
    return MarketRefreshResult(
      updated: 1,
      failed: 0,
      fetchedAt: DateTime.now(),
    );
  }
}

class _RetryHistory extends _FlatHistorySource {
  _RetryHistory() : super(1);
  bool online = false;

  @override
  Future<DailyPriceHistory> fetch(String symbol, DateTime from, DateTime to) async {
    if (!online) throw StateError('offline');
    return super.fetch(symbol, from, to);
  }
}

void main() {
  testWidgets('quote refresh updates today without a second snackbar', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    final account = await dao.createAccount(
      AccountsCompanion.insert(name: '账户', type: 'general'),
    );
    final today = DateUtils.dateOnly(DateTime.now());
    await dao.createHolding(HoldingsCompanion.insert(
      accountId: account,
      name: '测试基金',
      assetType: AssetType.mutualFund.storageName,
      marketSource: const Value('eastmoney'),
      symbol: const Value('110022'),
      quantity: const Value(100),
      costPrice: const Value(1),
      purchaseDate: Value(today),
    ));
    final market = _FakeMarket(dao, dao);
    final backfill = HistoryBackfillService(
      dao, sources: {MarketSource.eastmoney: _FlatHistorySource(1)},
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        tradingCalendarProvider.overrideWith((ref) async {}),
        historyDirtyFlagProvider.overrideWith((ref) => Stream.value(null)),
        marketServiceProvider.overrideWithValue(market),
        historyBackfillServiceProvider.overrideWithValue(backfill),
        portfolioIntradayProvider.overrideWith((ref, day) => Stream.value([])),
        portfolioIntradayHistoryProvider.overrideWith(
          (ref, day) async => (points: <PortfolioSample>[], covered: 0, eligible: 0),
        ),
      ],
      child: MaterialApp(
        home: PortfolioPage(clock: () => DateTime.utc(2026, 11, 20, 8)),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    market.price = 1.6;
    expect(find.byTooltip('刷新行情'), findsNothing);
    final scroll = find.byType(RefreshIndicator);
    await tester.dragFrom(tester.getTopLeft(scroll) + const Offset(24, 24), const Offset(0, 440));
    await tester.pumpAndSettle();
    expect(find.text('行情已更新 (1 项)'), findsOneWidget);
    expect((await dao.getSnapshot(todayKey(today), 'CNY'))!.totalValue, 160);
    // A queued second snackbar would appear after the quote message expires.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('overview enters trading across opening and on resume', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    setLiveTradingDays({'2026-11-19'});
    addTearDown(() => setLiveTradingDays(null));
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    final account = await dao.createAccount(
      AccountsCompanion.insert(name: '账户', type: 'general'),
    );
    await dao.createHolding(HoldingsCompanion.insert(
      accountId: account, name: '测试基金', assetType: 'etf',
      quantity: const Value(100), latestPrice: const Value(1),
    ));
    final market = _FakeMarket(dao, dao);
    var now = DateTime.utc(2026, 11, 19, 8);
    final requestedDays = <String>{};
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        historySyncProvider.overrideWith((ref) async => null),
        marketServiceProvider.overrideWithValue(market),
        portfolioIntradayProvider.overrideWith((ref, day) => Stream.value([])),
        portfolioIntradayHistoryProvider.overrideWith((ref, day) async {
          requestedDays.add(day);
          return (points: <PortfolioSample>[], covered: 0, eligible: 0);
        }),
      ],
      child: MaterialApp(home: PortfolioPage(clock: () => now)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('已收盘'), findsOneWidget);
    expect(market.refreshes, 1);

    now = DateTime.utc(2026, 11, 20, 1, 29, 55);
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('未开盘'), findsOneWidget);
    expect(market.refreshes, 1);

    now = DateTime.utc(2026, 11, 20, 1, 30, 10);
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('交易中'), findsOneWidget);
    expect(find.text('今日盈亏走势'), findsOneWidget);
    expect(requestedDays, {'2026-11-20'});
    expect(market.refreshes, 2);

    now = DateTime.utc(2026, 11, 20, 3, 30);
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('午休'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = DateTime.utc(2026, 11, 20, 5);
    await tester.pump(const Duration(seconds: 15));
    expect(market.refreshes, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('交易中'), findsOneWidget);
    expect(market.refreshes, 3);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  test('an interrupted backfill remains queued until a successful retry', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    final id = await dao.createAccount(AccountsCompanion.insert(name: 'a', type: 'general'));
    await dao.createHolding(HoldingsCompanion.insert(
      accountId: id, name: 'fund', assetType: 'mutual_fund',
      symbol: const Value('110022'), marketSource: const Value('eastmoney'),
      quantity: const Value(100), costPrice: const Value(1),
      purchaseDate: Value(DateTime.now().subtract(const Duration(days: 15))),
    ));
    await dao.setSetting(historySyncDirtyKey, historyDirtySet);
    final source = _RetryHistory();
    final backfill = HistoryBackfillService(
      dao, sources: {MarketSource.eastmoney: source},
    );
    final container = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      tradingCalendarProvider.overrideWith((ref) async {}),
      historyDirtyFlagProvider.overrideWith((ref) => Stream.value(historyDirtySet)),
      historyBackfillServiceProvider.overrideWithValue(backfill),
      marketServiceProvider.overrideWithValue(_FakeMarket(dao, dao)),
    ]);
    addTearDown(container.dispose);
    final subscription = container.listen(historySyncProvider, (_, _) {});
    addTearDown(subscription.close);

    expect((await container.read(historySyncProvider.future))!.historyUnavailable, isTrue);
    expect(await dao.getSetting(historySyncDirtyKey), historyDirtySet);
    source.online = true;
    expect((await container.refresh(historySyncProvider.future))!.ok, isTrue);
    expect(await dao.getSetting(historySyncDirtyKey), historyDirtyClear);
  });

  testWidgets('冷启动时首页刷新一次行情写今天快照，缺口回填补齐昨日且不重复拉行情',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    final acc = await dao.createAccount(
        AccountsCompanion.insert(name: 'a', type: 'general'));
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));
    await dao.createHolding(HoldingsCompanion.insert(
      accountId: acc,
      name: '基金',
      assetType: AssetType.mutualFund.storageName,
      marketSource: const Value('eastmoney'),
      symbol: const Value('110022'),
      quantity: const Value(100),
      costPrice: const Value(2.5),
      latestPrice: const Value(1.0), // 缓存旧价
      purchaseDate: Value(now.subtract(const Duration(days: 5))),
    ));

    final fakeMarket = _FakeMarket(dao, dao);
    final backfill = HistoryBackfillService(
      dao,
      sources: {MarketSource.eastmoney: _FlatHistorySource(1.0)},
    );

    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        tradingCalendarProvider.overrideWith((ref) async {}),
        historyBackfillServiceProvider.overrideWithValue(backfill),
        marketServiceProvider.overrideWithValue(fakeMarket),
        portfolioIntradayProvider.overrideWith((ref, day) => Stream.value([])),
        portfolioIntradayHistoryProvider.overrideWith(
          (ref, day) async => (points: <PortfolioSample>[], covered: 0, eligible: 0),
        ),
      ],
      child: MaterialApp(
        home: PortfolioPage(clock: () => DateTime.utc(2026, 11, 20, 8)),
      ),
    ));
    await tester.pumpAndSettle();

    // 首页启动只刷新一次行情，historySyncProvider 不再重复调用 market.refreshAll()。
    expect(fakeMarket.refreshes, 1,
        reason: '首页与缺口回填解耦后，冷启动只应触发一次全量行情刷新');
    final today = await dao.getSnapshot(todayKey(now), 'CNY');
    final yest = await dao.getSnapshot(todayKey(yesterday), 'CNY');
    expect(yest, isNotNull, reason: '缺少昨日快照时冷启动应静默补齐缺口');
    expect(today!.totalValue, closeTo(150, 1e-6),
        reason: '刷新后新价 1.5 × 100 份 = 150');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
