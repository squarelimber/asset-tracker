import '../core/enums.dart';
import '../core/formats.dart';
import '../core/symbols.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import '../domain/product_monthly_earnings.dart';
import '../domain/smooth_history.dart';
import 'market/caching_history_source.dart';
import 'market/history_lookup.dart';
import 'market/history_source.dart';
import 'market/market_service.dart';
import 'market/server_market_proxy.dart';
import 'market/tencent_history_source.dart';

/// Computes per-product monthly earnings for the product earnings calendar.
///
/// Unlike the portfolio snapshot backfill (which prices every historical day
/// with the *current* quantity and therefore drops sold-out products), this
/// service replays each holding's quantity and cost from its transaction
/// flows, so sold-out products keep their full history and the realized
/// gain/loss of the final sell lands in the sell month.
///
/// Conventions (same cost-basis view as the earnings calendar):
/// - daily profit = Δ(value - cost), so buys/sells are principal flows
/// - on a sell day the position is marked at the recorded sell price, so the
///   realized gain shows up as that day's profit instead of a value collapse
class ProductEarningsService {
  ProductEarningsService(
    this._dao, {
    Map<MarketSource, HistoryDataSource>? sources,
    MarketService? market,
    ServerMarketProxyClient? proxy,
    bool enableLocalCache = true,
  }) : _sources =
           sources ??
           _buildDefaultSources(_dao, proxy: proxy, enableLocalCache: enableLocalCache) {
    _market = market;
  }

  static Map<MarketSource, HistoryDataSource> _buildDefaultSources(
    AssetDao dao, {
    ServerMarketProxyClient? proxy,
    required bool enableLocalCache,
  }) {
    final direct = <MarketSource, HistoryDataSource>{
      MarketSource.eastmoney: EastmoneyHistorySource(),
      MarketSource.sina: TencentHistorySource(),
      MarketSource.sge: XauGoldHistorySource(),
    };
    final out = <MarketSource, HistoryDataSource>{};
    for (final entry in direct.entries) {
      HistoryDataSource adapter = entry.value;
      if (proxy != null) {
        adapter = ProxyHistoryDataSource(
          source: entry.key,
          proxy: proxy,
          directFallback: adapter,
        );
      }
      if (enableLocalCache) {
        adapter = CachingHistoryDataSource(dao: dao, upstream: adapter);
      }
      out[entry.key] = adapter;
    }
    return out;
  }

  final AssetDao _dao;
  final Map<MarketSource, HistoryDataSource> _sources;
  MarketService? _market;

  /// Per-product earnings over [from]..[to] (both inclusive). Products are
  /// merged by name across accounts and sorted by yearly profit descending.
  Future<List<ProductEarnings>> compute({
    required DateTime from,
    DateTime? to,
  }) async {
    final current = to ?? DateTime.now();
    final holdings = await _dao.getHoldings();
    if (holdings.isEmpty) return const [];

    final currencies = holdings
        .map((h) => h.currency)
        .where((c) => c != 'CNY')
        .toSet()
        .toList();
    final market = _market;
    final cnyRates = market == null
        ? const <String, double>{}
        : await market.loadCnyRates(currencies);
    // A currency we cannot convert would be valued at parity by
    // `valueRateOf`, mixing a wrong figure into an otherwise correct CNY
    // total. This rollup is read-only, so unlike the snapshot writer (which
    // persists and therefore refuses outright) it can simply omit the
    // affected holdings instead of showing a wrong number beside right ones.
    final missingFx = missingCnyRates(currencies, cnyRates).toSet();
    final skippedFx = holdings
        .where(
          (h) =>
              h.currency != 'CNY' &&
              !isFxLinked(h) &&
              missingFx.contains(h.currency.toUpperCase()),
        )
        .map((h) => h.id)
        .toSet();

    final smoothCalc = const SmoothHistoryCalculator();
    final replay = const HoldingReplay();
    final fillers = <int, HistoryPriceLookup>{};
    final smoothValues = <int, Map<String, double>>{};
    final smoothPrincipals = <int, Map<String, double>>{};
    final replays = <int, Map<String, (double, double)>>{};
    final soldPrincipalById = <int, double>{};
    final sellMarks = <int, Map<String, double>>{};
    final futures = <Future<void>>[];

    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) continue;
      if (skippedFx.contains(h.id)) continue;
      if (isSmoothedHolding(h)) {
        if (!type.isAmountBased) {
          final flows = await _dao.getTransactionsForHolding(h.id);
          // Share-based smoothed holdings (manual-NAV / FX-linked bank
          // wealth) replay their flows too, so a partial redemption does not
          // collapse the pre-redemption days (2026-09-24 月月宝 report).
          replays[h.id] = replay.replay(
            h,
            flows,
            from: from,
            to: current,
            capturedSellPrincipal: soldPrincipalById,
          );
        }
        continue;
      }
      final source = MarketSource.fromStorage(h.marketSource);
      final adapter = _sources[source];
      if (adapter == null) continue;
      var rawSymbol = (h.symbol != null && h.symbol!.isNotEmpty)
          ? h.symbol!
          : type.defaultSymbol;
      if (rawSymbol == null) continue;
      if (source == MarketSource.sina) {
        rawSymbol = normalizeSinaSymbol(rawSymbol);
      }
      final symbol = rawSymbol;
      futures.add(() async {
        try {
          final history = await adapter.fetch(symbol, from, current);
          if (history.isNotEmpty) fillers[h.id] = HistoryPriceLookup(history);
        } catch (_) {
          // A single source failure must not abort the whole computation.
        }
      }());
      final flows = await _dao.getTransactionsForHolding(h.id);
      replays[h.id] = replay.replay(
        h,
        flows,
        from: from,
        to: current,
        capturedSellPrincipal: soldPrincipalById,
      );
      sellMarks[h.id] = _sellMarks(flows);
    }
    await Future.wait(futures);

    final fromDay = DateTime(from.year, from.month, from.day);
    final fromKey = todayKey(fromDay);
    final currentDay = DateTime(current.year, current.month, current.day);
    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability || skippedFx.contains(h.id)) continue;
      if (!isSmoothedHolding(h) || !type.isAmountBased) continue;
      final flows = await _dao.getTransactionsForHolding(h.id);
      final rawBuy = h.purchaseDate ?? h.createdAt;
      var buyDay = DateTime(rawBuy.year, rawBuy.month, rawBuy.day);
      for (final flow in flows) {
        final local = flow.occurredAt.toLocal();
        final flowDay = DateTime(local.year, local.month, local.day);
        if (flowDay.isBefore(buyDay)) buyDay = flowDay;
      }
      if (buyDay.isAfter(currentDay)) continue;
      // Smooth from the holding's own inception date (never compressing prior
      // years' gains into [fromDay, current] when buyDay < fromDay, and never
      // accumulating pre-inception gains when buyDay > fromDay).
      smoothValues[h.id] = smoothCalc.amountHistory(
        h,
        flows,
        from: buyDay,
        to: current,
        today: current,
        soldPrincipalById: soldPrincipalById,
      );
      smoothPrincipals[h.id] = smoothCalc.amountPrincipal(
        h,
        flows,
        from: buyDay,
        to: current,
        today: current,
        soldPrincipalById: soldPrincipalById,
      );
    }

    final calc = const ProductEarningsCalculator();
    final seriesList = <HoldingSeries>[];
    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) continue;
      if (skippedFx.contains(h.id)) continue;
      final valueRate = valueRateOf(h, cnyRates);
      final costRate = costRateOf(h, cnyRates);
      final closed = h.quantity <= 0;
      final days = <HoldingDay>[];

      if (isSmoothedHolding(h)) {
        if (type.isAmountBased) {
          final values = smoothValues[h.id] ?? const <String, double>{};
          final principals = smoothPrincipals[h.id] ?? const <String, double>{};
          final dates = values.keys.where((k) => k.compareTo(fromKey) >= 0).toList()
            ..sort();
          for (final key in dates) {
            days.add(
              HoldingDay(
                date: key,
                value: values[key]! * valueRate,
                cost: (principals[key] ?? h.quantity) * costRate,
              ),
            );
          }
        } else {
          final replayMap = replays[h.id] ?? const <String, (double, double)>{};
          final priceOn = smoothCalc.sharePriceSeries(h, from, current);
          for (
            var day = DateTime(from.year, from.month, from.day);
            !day.isAfter(current);
            day = DateTime(day.year, day.month, day.day + 1)
          ) {
            final key = todayKey(day);
            final price = priceOn(day);
            // The replayed quantity/cost, so pre-redemption days keep the
            // pre-redemption position.
            final rc = replayMap[key];
            final qty = rc?.$1 ?? h.quantity;
            days.add(
              HoldingDay(
                date: key,
                value: qty * price * valueRate,
                cost: (rc?.$2 ?? qty * h.costPrice) * costRate,
              ),
            );
          }
        }
      } else {
        final filler = fillers[h.id];
        if (filler == null) continue;
        final replayMap = replays[h.id] ?? const <String, (double, double)>{};
        final marks = sellMarks[h.id] ?? const <String, double>{};
        final keys = replayMap.keys.toList()..sort();
        for (var i = 0; i < keys.length; i++) {
          final key = keys[i];
          final rc = replayMap[key]!;
          final mark = marks[key];
          if (mark != null) {
            // Sell day: record the post-sell position plus the realized gain on
            // the sold shares via profitAdjustment so neither a later re-entry
            // nor a partial sell creates a phantom offsetting loss on the next day.
            final pre = i > 0 ? replayMap[keys[i - 1]]! : rc;
            final soldQty = (pre.$1 - rc.$1).clamp(0.0, pre.$1);
            final soldCost = (pre.$2 - rc.$2).clamp(0.0, pre.$2);
            final soldGain = soldQty * mark * valueRate - soldCost * costRate;
            if (rc.$1 <= 0) {
              days.add(
                HoldingDay(
                  date: key,
                  value: 0,
                  cost: 0,
                  profitAdjustment: soldGain,
                ),
              );
            } else {
              final isToday = _isSameDay(DateTime.now(), DateTime.parse(key));
              final price = isToday
                  ? (h.latestPrice > 0
                        ? h.latestPrice
                        : (filler.priceOnOrBefore(key) ?? mark))
                  : (filler.priceOnOrBefore(key) ?? mark);
              days.add(
                HoldingDay(
                  date: key,
                  value: rc.$1 * price * valueRate,
                  cost: rc.$2 * costRate,
                  profitAdjustment: soldGain,
                ),
              );
            }
            continue;
          }
          if (rc.$1 <= 0) continue;
          // Prefer the live latest price for TODAY when the history feed
          // lags behind (e.g. NAV published after the kline updated, or a
          // market holiday where gold/FX still trade): the day detail then
          // matches the snapshot/calendar total. Historical days keep the
          // forward-fill semantics.
          final isToday = _isSameDay(DateTime.now(), DateTime.parse(key));
          final price = isToday
              ? (h.latestPrice > 0
                    ? h.latestPrice
                    : filler.priceOnOrBefore(key))
              : filler.priceOnOrBefore(key);
          if (price == null || price <= 0) continue;
          days.add(
            HoldingDay(
              date: key,
              value: rc.$1 * price * valueRate,
              cost: rc.$2 * costRate,
            ),
          );
        }
      }
      if (days.isEmpty) continue;
      seriesList.add(
        HoldingSeries(
          holdingId: h.id,
          name: h.name,
          type: type,
          closed: closed,
          days: days,
        ),
      );
    }

    final products = calc.compute(seriesList);
    products.sort((a, b) {
      final pa = calc.yearlyProfit(calc.yearOf(a, current.year));
      final pb = calc.yearlyProfit(calc.yearOf(b, current.year));
      return pb.compareTo(pa);
    });
    return products;
  }

  /// Sell days -> per-unit sale price (amount / quantity), used to mark the
  /// position at the sell price on the sell day.
  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Sell days -> per-unit sale price (amount / quantity), used to mark the
  /// position at the sell price on the sell day.
  static Map<String, double> _sellMarks(List<TransactionRow> flows) {
    final marks = <String, double>{};
    for (final t in flows) {
      if (TransactionType.fromStorage(t.type) != TransactionType.sell) continue;
      if (t.internalMove) continue;
      final q = t.quantity;
      if (q == null || q <= 0) continue;
      marks[todayKey(t.occurredAt)] = t.amount / q;
    }
    return marks;
  }
}
