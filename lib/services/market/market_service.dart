import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../core/symbols.dart';
import '../../data/asset_dao.dart';
import '../../data/database.dart';
import 'coingecko_source.dart';
import 'eastmoney_fund_quote_source.dart';
import 'eastmoney_source.dart';
import 'fallback_source.dart';
import 'gold_fx_source.dart';
import 'market_data_source.dart';
import 'price_sanity.dart';
import 'server_market_proxy.dart';
import 'sina_source.dart';
import 'tencent_quote_source.dart';

/// Result of a full refresh cycle.
class MarketRefreshResult {
  const MarketRefreshResult({
    required this.updated,
    required this.failed,
    required this.fetchedAt,
  });

  final int updated;
  final int failed;
  final DateTime fetchedAt;

  bool get allOk => failed == 0;
}

/// Cache row for [quote], built as a [PriceCacheCompanion] so its explicit
/// nulls land on conflict and fully replace the previous row (see
/// [AssetDao.upsertPriceCache]).
PriceCacheCompanion _priceCacheCompanion(String symbol, MarketQuote quote) {
  return PriceCacheCompanion(
    symbol: Value(symbol),
    source: Value(quote.source.storageName),
    name: Value(quote.name),
    price: Value(quote.price),
    currency: Value(quote.currency),
    prevClose: Value(quote.prevClose),
    change: Value(quote.change),
    changePct: Value(quote.changePct),
    fetchedAt: Value(quote.fetchedAt),
    quoteDate: Value(quote.quoteDate),
  );
}

/// Orchestrates market data fetching for all holdings:
/// groups symbols by source, fetches in parallel, writes quotes back to
/// holdings and the price cache. Failures degrade gracefully to the
/// previously cached price.
class MarketService {
  MarketService(
    this._dao, {
    Map<MarketSource, MarketDataSource>? sources,
    this.proxy,
  }) : _overrides = sources ?? const {};

  final AssetDao _dao;
  final ServerMarketProxyClient? proxy;
  Future<MarketRefreshResult>? _refreshInFlight;

  /// Source overrides merged over the platform defaults. Used by tests to
  /// feed deterministic quotes through the real write-back path.
  final Map<MarketSource, MarketDataSource> _overrides;

  // The Sina/Eastmoney endpoints used on native platforms have no CORS
  // headers and require a Referer header, so the web build uses the
  // CORS-friendly Tencent quote endpoint and the fund-only Eastmoney mobile
  // fund API instead. When a self-hosted server proxy is configured, all
  // sources try `/api/market/quotes` first and transparently fall back.
  late final Map<MarketSource, MarketDataSource> _sources = _withOverrides(
    _wrapWithProxy(
      kIsWeb
          ? {
              MarketSource.sina: TencentQuoteSource(source: MarketSource.sina),
              MarketSource.eastmoney: EastmoneyFundQuoteSource(),
              // Gold (sge) holdings are served by the combined gold/fx adapter.
              MarketSource.sge: TencentGoldFxAdapter(),
              MarketSource.forex: TencentGoldFxAdapter(),
              MarketSource.coingecko: CoinGeckoSource(),
            }
          : {
              // Native: highest-fidelity endpoints first, with the CORS-friendly
              // web endpoints as fallback so a single endpoint outage degrades
              // to a slower source instead of stale cached prices.
              MarketSource.sina: FallbackSource(
                SinaSource(),
                TencentQuoteSource(source: MarketSource.sina),
              ),
              MarketSource.eastmoney: FallbackSource(
                EastmoneySource(),
                EastmoneyFundQuoteSource(),
              ),
              // Gold (sge) holdings are served by the combined gold/fx source.
              MarketSource.sge: FallbackSource(
                GoldFxSource(),
                TencentGoldFxAdapter(),
              ),
              MarketSource.forex: FallbackSource(
                GoldFxSource(),
                TencentGoldFxAdapter(),
              ),
              MarketSource.coingecko: CoinGeckoSource(),
            },
    ),
  );

  Map<MarketSource, MarketDataSource> _wrapWithProxy(
    Map<MarketSource, MarketDataSource> base,
  ) {
    final p = proxy;
    if (p == null) return base;
    return {
      for (final entry in base.entries)
        entry.key: ProxyMarketDataSource(
          source: entry.key,
          proxy: p,
          directFallback: entry.value,
        ),
    };
  }

  Map<MarketSource, MarketDataSource> _withOverrides(
    Map<MarketSource, MarketDataSource> base,
  ) => _overrides.isEmpty ? base : {...base, ..._overrides};

  /// Refresh prices for all market-linked holdings. Fully exited positions
  /// (quantity <= 0) are skipped: they have no live position to price.
  /// Concurrent callers share the ongoing refresh.
  Future<MarketRefreshResult> refreshAll() =>
      _refreshInFlight ??= _refreshAll().whenComplete(() {
        _refreshInFlight = null;
      });

  Future<MarketRefreshResult> _refreshAll() async {
    final allHoldings = await _dao.getHoldings();
    final holdings = allHoldings
        .where((h) =>
            AssetType.fromStorage(h.assetType).isMarketLinked && h.quantity > 0)
        .toList();
    final fxCurrencies = allHoldings
        .where((h) => h.quantity != 0 && h.currency.toUpperCase() != 'CNY')
        .map((h) => h.currency)
        .toSet()
        .toList();

    if (holdings.isEmpty) {
      if (fxCurrencies.isNotEmpty) await loadCnyRates(fxCurrencies);
      return MarketRefreshResult(updated: 0, failed: 0, fetchedAt: DateTime.now());
    }

    // Group symbols by source. Holdings without a code use the type's
    // default symbol (e.g. gold -> AU99.99) so they stay auto-synced.
    final bySource = <MarketSource, List<String>>{};
    final symbolOf = <int, String>{};
    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      var symbol = (h.symbol != null && h.symbol!.isNotEmpty)
          ? h.symbol!
          : type.defaultSymbol;
      if (symbol == null) continue;
      final source = MarketSource.fromStorage(h.marketSource);
      // Bare 6-digit A-share/ETF codes need the exchange prefix for Sina.
      if (source == MarketSource.sina) {
        symbol = normalizeSinaSymbol(symbol);
      }
      bySource.putIfAbsent(source, () => []).add(symbol);
      symbolOf[h.id] = symbol;
    }

    final quoteMap = <MarketSource, Map<String, MarketQuote>>{};
    final futures = <Future<List<MarketQuote>>>[];
    for (final entry in bySource.entries) {
      futures.add(_fetchFromSource(entry.key, entry.value));
    }
    final batches = await Future.wait(futures);
    for (var i = 0; i < batches.length; i++) {
      final source = bySource.keys.elementAt(i);
      final sourceQuotes = quoteMap.putIfAbsent(source, () => {});
      for (final q in batches[i]) {
        sourceQuotes[_quoteKey(source, q.symbol)] = q;
      }
    }

    // Write quotes back.
    var updated = 0;
    var failed = 0;
    await _dao.transaction(() async {
      final cached = await _dao.getCachedPrices(
        holdingQuoteCacheKeys(holdings).toSet().toList(),
      );
      for (final h in holdings) {
        final symbol = symbolOf[h.id];
        if (symbol == null) continue;
        final source = MarketSource.fromStorage(h.marketSource);
        final quote = quoteMap[source]?[_quoteKey(source, symbol)];
        if (quote == null || !quote.isSuccess) {
          failed++;
          continue;
        }
        if (!await _writeQuote(h, source, symbol, quote, cachedQuoteForHolding(cached, h))) {
          failed++;
          continue;
        }
        updated++;
      }
    });

    // Refresh FX rates for any non-CNY currency in use, including
    // non-market-linked holdings such as foreign-currency cash or deposits.
    await loadCnyRates(fxCurrencies);

    return MarketRefreshResult(updated: updated, failed: failed, fetchedAt: DateTime.now());
  }

  Future<List<MarketQuote>> _fetchFromSource(MarketSource source, List<String> symbols) {
    final adapter = _sources[source];
    if (adapter == null) {
      return Future.value(
        symbols.map((s) => MarketQuote.failure(s, source, '无数据源')).toList(),
      );
    }
    return adapter.fetch(symbols);
  }

  // Gold and FX adapters normalize aliases to upper case, while the stored
  // holding symbol can retain the user's original case.
  static String _quoteKey(MarketSource source, String symbol) =>
      source == MarketSource.sge || source == MarketSource.forex
          ? symbol.toUpperCase()
          : symbol;

  /// Fetch quotes for symbols of a specific source without touching the DB.
  Future<List<MarketQuote>> fetchQuotes(MarketSource source, List<String> symbols) {
    return _fetchFromSource(source, symbols);
  }

  /// How long a cached FX rate is trusted before a live re-fetch.
  static const _fxTtl = Duration(hours: 24);

  /// CNY per unit for the given currency codes, combining the cached rates
  /// with a live fetch for missing or stale ones. A stale cache value is
  /// used as a last resort when the live fetch fails, so conversions keep
  /// working offline; unknown codes are omitted.
  Future<Map<String, double>> loadCnyRates(List<String> currencies) async {
    final unique = currencies.map((c) => c.toUpperCase()).toSet().toList();
    if (unique.isEmpty) return const {};
    final rates = <String, double>{};
    final stale = <String, double>{};

    final cached = await _dao.getCachedPrices([
      for (final c in unique) ...[quoteCacheKey(MarketSource.forex, c), c],
    ]);
    final now = DateTime.now();
    for (final c in unique) {
      final legacy = cached[c];
      final row = cached[quoteCacheKey(MarketSource.forex, c)] ??
          (legacy?.source == MarketSource.forex.storageName ? legacy : null);
      if (row == null || row.price <= 0) continue;
      if (now.difference(row.fetchedAt) <= _fxTtl) {
        rates[c] = row.price;
      } else {
        stale[c] = row.price;
      }
    }

    final missing = unique.where((c) => !rates.containsKey(c)).toList();
    if (missing.isNotEmpty) {
      try {
        final quotes = await fetchQuotes(MarketSource.forex, missing);
        for (final q in quotes) {
          if (q.isSuccess && q.price > 0) {
            rates[q.symbol] = q.price;
            await _dao.upsertPriceCache(_priceCacheCompanion(
                quoteCacheKey(MarketSource.forex, q.symbol), q));
            await _dao.upsertFxRate(
              q.symbol,
              q.quoteDate ?? todayKey(now),
              q.price,
              fetchedAt: q.fetchedAt,
            );
          }
        }
      } catch (_) {
        // Offline: fall back to the stale cache values below.
      }
    }
    for (final c in unique) {
      if (!rates.containsKey(c) && stale.containsKey(c)) rates[c] = stale[c]!;
    }
    return rates;
  }

  /// Fetches the latest price for a single holding and writes it back
  /// (holding row + price cache). Returns the fetched quote, or null.
  Future<MarketQuote?> refreshHolding(HoldingRow holding) async {
    final type = AssetType.fromStorage(holding.assetType);
    var rawSymbol = (holding.symbol != null && holding.symbol!.isNotEmpty)
        ? holding.symbol!
        : type.defaultSymbol;
    if (rawSymbol == null) return null;
    final source = MarketSource.fromStorage(holding.marketSource);
    if (source == MarketSource.sina) {
      rawSymbol = normalizeSinaSymbol(rawSymbol);
    }
    final symbol = rawSymbol;
    final quotes = await _fetchFromSource(source, [symbol]);
    if (quotes.isEmpty) return null;
    final matching = quotes.where(
      (q) => _quoteKey(source, q.symbol) == _quoteKey(source, symbol),
    );
    if (matching.isEmpty) return null;
    final quote = matching.first;
    if (!quote.isSuccess) return null;
    final written = await _dao.transaction(() async {
      final cached = await _dao.getCachedPrices(holdingQuoteCacheKeys([holding]));
      return _writeQuote(
        holding, source, symbol, quote, cachedQuoteForHolding(cached, holding),
      );
    });
    return written ? quote : null;
  }

  /// Called inside the write transaction after the network request finished.
  Future<bool> _writeQuote(
    HoldingRow requested,
    MarketSource source,
    String symbol,
    MarketQuote quote,
    PriceCacheRow? cached,
  ) async {
    final current = await _dao.getHolding(requested.id);
    if (current == null ||
        current.createdAt != requested.createdAt ||
        current.assetType != requested.assetType ||
        current.marketSource != requested.marketSource ||
        current.symbol != requested.symbol ||
        current.currency != requested.currency) {
      return false;
    }
    if (!isPlausiblePriceRefresh(
      source: quote.source,
      previousPrice: current.latestPrice,
      newPrice: quote.price,
    )) {
      return false;
    }
    if (cached != null) {
      final previousDate = cached.quoteDate;
      final incomingDate = quote.quoteDate;
      // Keep a dated observation until the feed can establish an equally
      // recent market day. Undated feeds use their observation timestamp.
      if (previousDate != null &&
          (incomingDate == null || incomingDate.compareTo(previousDate) < 0)) {
        return false;
      }
      if (incomingDate == previousDate && quote.fetchedAt.isBefore(cached.fetchedAt)) {
        return false;
      }
    }
    await _dao.updateHoldingPrice(current.id, quote.price);
    await _dao.upsertPriceCache(
      _priceCacheCompanion(quoteCacheKey(source, symbol), quote),
    );
    return true;
  }
}
