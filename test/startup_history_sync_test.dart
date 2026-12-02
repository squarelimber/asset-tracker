import 'dart:async';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/services/history_backfill_service.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/market_data_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Request<T> {
  final started = Completer<void>();
  final response = Completer<T>();

  Future<T> waitForResponse() {
    started.complete();
    return response.future;
  }
}

class _Quotes extends MarketDataSource {
  _Quotes() : super(MarketSource.eastmoney);

  final requests = List.generate(2, (_) => _Request<double>());
  var count = 0;

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) async {
    final price = await requests[count++].waitForResponse();
    return [
      for (final symbol in symbols)
        MarketQuote(
          symbol: symbol,
          source: source,
          name: 'Fund',
          price: price,
          fetchedAt: DateTime.now(),
        ),
    ];
  }
}

class _History extends HistoryDataSource {
  _History() : super(MarketSource.eastmoney);

  final requests = List.generate(2, (_) => _Request<void>());
  var count = 0;

  @override
  Future<DailyPriceHistory> fetch(
    String symbol,
    DateTime from,
    DateTime to,
  ) async {
    await requests[count++].waitForResponse();
    return {
      for (
        var day = from;
        !day.isAfter(to);
        day = day.add(const Duration(days: 1))
      )
        todayKey(day): 1.0,
    };
  }
}

void main() {
  late AssetDao dao;
  late int holding;
  late _Quotes quotes;
  late _History history;
  late MarketService market;
  late Completer<void> calendar;
  late ProviderContainer container;

  setUp(() async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    dao = AssetDao(db);
    final account = await dao.createAccount(
      AccountsCompanion.insert(name: 'Account', type: 'general'),
    );
    holding = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: account,
        name: 'Fund',
        assetType: AssetType.mutualFund.storageName,
        marketSource: const Value('eastmoney'),
        symbol: const Value('110022'),
        quantity: const Value(100),
        costPrice: const Value(1),
        latestPrice: const Value(1),
        purchaseDate: Value(DateTime.now().subtract(const Duration(days: 3))),
      ),
    );
    quotes = _Quotes();
    history = _History();
    market = MarketService(dao, sources: {MarketSource.eastmoney: quotes});
    calendar = Completer<void>();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        tradingCalendarProvider.overrideWith((ref) => calendar.future),
        marketServiceProvider.overrideWithValue(market),
        historyBackfillServiceProvider.overrideWithValue(
          HistoryBackfillService(
            dao,
            market: market,
            sources: {MarketSource.eastmoney: history},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen(historySyncProvider, (_, _) {});
    addTearDown(listener.close);
  });

  test(
    'calendar completion and overview quote refresh share one startup run',
    () async {
      final overviewRefresh = market.refreshAll();
      await quotes.requests[0].started.future;
      calendar.complete();
      await container.pump();
      expect(quotes.count, 1);

      quotes.requests[0].response.complete(1.01);
      expect((await overviewRefresh).updated, 1);
      await history.requests[0].started.future;
      history.requests[0].response.complete();

      final result = (await container.read(historySyncProvider.future))!;
      expect(result.ok, isTrue, reason: result.message);
      expect(result.wroteToday, isTrue);
      expect(quotes.count, 1);
      expect(history.count, 1);
    },
  );

  test('a ledger change queues a new run behind the active rebuild', () async {
    calendar.complete();
    await quotes.requests[0].started.future;
    quotes.requests[0].response.complete(1.01);
    await history.requests[0].started.future;

    final dirty = Completer<void>();
    final listener = container.listen(historyDirtyFlagProvider, (_, next) {
      if (next.asData?.value == historyDirtySet) dirty.complete();
    });
    addTearDown(listener.close);
    await dao.transaction(() async {
      await dao.updateHoldingPrice(holding, 1.02);
      await dao.setSetting(historySyncDirtyKey, historyDirtySet);
    });
    await dirty.future;
    await container.pump();
    expect(quotes.count, 1);

    history.requests[0].response.complete();
    await quotes.requests[1].started.future;
    quotes.requests[1].response.complete(1.02);
    await history.requests[1].started.future;
    history.requests[1].response.complete();

    final result = (await container.read(historySyncProvider.future))!;
    expect(result.ok, isTrue, reason: result.message);
    expect(await dao.getSetting(historySyncDirtyKey), historyDirtyClear);
    expect(
      (await dao.getLatestSnapshot('CNY'))!.totalValue,
      closeTo(102, 1e-6),
    );
    await container.pump();
    expect(quotes.count, 2);
    expect(history.count, 2);
  });
}
