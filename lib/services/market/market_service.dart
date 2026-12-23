import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../core/market_session.dart';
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
  Future<MarketRefreshResult>? _fullRefreshInFlight;
  Future<MarketRefreshResult>? _liveRefreshInFlight;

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

  /// Refresh prices for all market-linked and FX-linked holdings. Fully exited
  /// positions (quantity <= 0) are skipped: they have no live position to price.
  /// Concurrent full refreshes share one request; if a narrower [refreshLive]
  /// is in flight, [refreshAll] waits for it and then runs a full pass so
  /// mutual funds and closed markets are never silently skipped.
  Future<MarketRefreshResult> refreshAll() {
    final existing = _fullRefreshInFlight;
    if (existing != null) return existing;
    late final Future<MarketRefreshResult> future;
    future = () async {
      final live = _liveRefreshInFlight;
      if (live != null) {
        try {
          await live;
        } catch (_) {}
      }
      return _refreshAll(liveOnly: false);
    }().whenComplete(() {
      if (identical(_fullRefreshInFlight, future)) {
        _fullRefreshInFlight = null;
      }
    });
    _fullRefreshInFlight = future;
    return future;
  }

  /// Fast intraday refresh that fetches only markets currently trading at [now]
  /// (skipping off-market mutual funds whose official NAV publishes once after
  /// close and exchanges currently closed). Subclasses overriding [refreshAll]
  /// in tests delegate through [refreshAll].
  Future<MarketRefreshResult> refreshLive({DateTime? now}) {
    if (runtimeType != MarketService) return refreshAll();
    if (_fullRefreshInFlight != null) return _fullRefreshInFlight!;
    final existing = _liveRefreshInFlight;
    if (existing != null) return existing;
    late final Future<MarketRefreshResult> future;
    future = _refreshAll(
      liveOnly: true,
      now: now ?? DateTime.now(),
    ).whenComplete(() {
      if (identical(_liveRefreshInFlight, future)) {
        _liveRefreshInFlight = null;
      }
    });
    _liveRefreshInFlight = future;
    return future;
  }

  Future<MarketRefreshResult> _refreshAll({
    required bool liveOnly,
    DateTime? now,
  }) async {
    final clock = now ?? DateTime.now();
    final allHoldings = await _dao.getHoldings();
    final holdings = allHoldings.where((h) {
      if (h.archived ||
          !(AssetType.fromStorage(h.assetType).isMarketLinked ||
              isFxLinked(h)) ||
          h.quantity <= 0) {
        return false;
      }
      if (!liveOnly) return true;
      return isHoldingMarketActive(
        clock,
        source: MarketSource.fromStorage(h.marketSource),
        symbol: h.symbol,
        currency: h.currency,
      );
    }).toList();
    final fxCurrencies = allHoldings
        .where(
          (h) =>
              !h.archived &&
              h.quantity != 0 &&
              !isFxLinked(h) &&
              h.currency.toUpperCase() != 'CNY',
        )
        .map((h) => h.currency.toUpperCase())
        .toSet()
        .toList();

    if (holdings.isEmpty) {
      if (!liveOnly && fxCurrencies.isNotEmpty) {
        await loadCnyRates(fxCurrencies, force: true);
      }
      return MarketRefreshResult(
        updated: 0,
        failed: 0,
        fetchedAt: DateTime.now(),
      );
    }

    // Group symbols and holdings by source. Holdings without a code use the
    // type's default symbol (e.g. gold -> AU99.99) so they stay auto-synced.
    final symbolsBySource = <MarketSource, List<String>>{};
    final holdingsBySource = <MarketSource, List<HoldingRow>>{};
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
      symbolsBySource.putIfAbsent(source, () => []).add(symbol);
      holdingsBySource.putIfAbsent(source, () => []).add(h);
      symbolOf[h.id] = symbol;
    }

    // Refresh FX rates up front when any non-CNY CoinGecko holding needs CNY->holding
    // conversion, or refresh FX rates after quote batches for all other currencies.
    final cryptoFxCurrencies = <String>{
      for (final h in holdingsBySource[MarketSource.coingecko] ?? const <HoldingRow>[])
        if (h.currency.toUpperCase() != 'CNY') h.currency.toUpperCase(),
    };
    final preloadedRates = cryptoFxCurrencies.isEmpty
        ? const <String, double>{}
        : await loadCnyRates(cryptoFxCurrencies.toList(), force: !liveOnly);

    // Fetch every source in parallel and persist each source's batch as soon as
    // it arrives so fast live sources (e.g. Sina A-shares/ETFs in ~300ms) update
    // the Overview P&L immediately instead of blocking on slower fallback sources.
    var updated = 0;
    var failed = 0;
    await Future.wait([
      for (final entry in symbolsBySource.entries)
        () async {
          final source = entry.key;
          final quotes = await _fetchFromSource(source, entry.value);
          final sourceQuotes = <String, MarketQuote>{
            for (final q in quotes) _quoteKey(source, q.symbol): q,
          };
          final sourceHoldings = holdingsBySource[source] ?? const [];
          if (sourceHoldings.isEmpty) return;
          var batchUpdated = 0;
          var batchFailed = 0;
          await _dao.transaction(() async {
            final cached = await _dao.getCachedPrices(
              holdingQuoteCacheKeys(sourceHoldings).toSet().toList(),
            );
            for (final h in sourceHoldings) {
              final symbol = symbolOf[h.id];
              if (symbol == null) continue;
              final quote = sourceQuotes[_quoteKey(source, symbol)];
              if (quote == null || !quote.isSuccess) {
                batchFailed++;
                continue;
              }
              if (!await _writeQuote(
                h,
                source,
                symbol,
                quote,
                cachedQuoteForHolding(cached, h),
                cnyRates: preloadedRates,
              )) {
                batchFailed++;
                continue;
              }
              batchUpdated++;
            }
          });
          updated += batchUpdated;
          failed += batchFailed;
        }(),
    ]);

    // Refresh FX rates for any non-CNY currency in use, including
    // non-market-linked holdings such as foreign-currency cash or deposits.
    final remainingFx = fxCurrencies
        .where((c) => !cryptoFxCurrencies.contains(c))
        .toList();
    if (remainingFx.isNotEmpty) {
      await loadCnyRates(remainingFx, force: !liveOnly);
    }

    return MarketRefreshResult(
      updated: updated,
      failed: failed,
      fetchedAt: DateTime.now(),
    );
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
  Future<Map<String, double>> loadCnyRates(
    List<String> currencies, {
    bool force = false,
  }) async {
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
      if (!force && now.difference(row.fetchedAt) <= _fxTtl) {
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
    final holdingCurr = holding.currency.toUpperCase();
    final rates =
        source == MarketSource.coingecko &&
            quote.currency.toUpperCase() == 'CNY' &&
            holdingCurr != 'CNY'
        ? await loadCnyRates([holdingCurr])
        : const <String, double>{};
    final written = await _dao.transaction(() async {
      final cached = await _dao.getCachedPrices(holdingQuoteCacheKeys([holding]));
      return _writeQuote(
        holding,
        source,
        symbol,
        quote,
        cachedQuoteForHolding(cached, holding),
        cnyRates: rates,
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
    PriceCacheRow? cached, {
    Map<String, double> cnyRates = const {},
  }) async {
    final current = await _dao.getHolding(requested.id);
    if (current == null ||
        current.createdAt != requested.createdAt ||
        current.assetType != requested.assetType ||
        current.marketSource != requested.marketSource ||
        current.symbol != requested.symbol ||
        current.currency != requested.currency) {
      return false;
    }
    // CoinGecko always quotes in CNY; convert into the holding's currency
    // (e.g. USD) before persisting so downstream CNY multiplication never
    // double-applies the FX rate (~7.2x inflation).
    var effectiveQuote = quote;
    final holdingCurr = current.currency.toUpperCase();
    if (source == MarketSource.coingecko &&
        quote.currency.toUpperCase() == 'CNY' &&
        holdingCurr != 'CNY') {
      final fx = cnyRates[holdingCurr];
      if (fx == null || !fx.isFinite || fx <= 0) return false;
      effectiveQuote = MarketQuote(
        symbol: quote.symbol,
        source: quote.source,
        name: quote.name,
        price: quote.price / fx,
        currency: holdingCurr,
        prevClose: quote.prevClose == null ? null : quote.prevClose! / fx,
        change: quote.change == null ? null : quote.change! / fx,
        changePct: quote.changePct,
        quoteDate: quote.quoteDate,
        fetchedAt: quote.fetchedAt,
      );
    }
    if (!isPlausiblePriceRefresh(
      source: effectiveQuote.source,
      previousPrice: current.latestPrice,
      newPrice: effectiveQuote.price,
    )) {
      return false;
    }
    if (cached != null) {
      final previousDate = cached.quoteDate;
      final incomingDate = effectiveQuote.quoteDate;
      // Keep a dated observation until the feed can establish an equally
      // recent market day. Undated feeds use their observation timestamp.
      if (previousDate != null &&
          (incomingDate == null || incomingDate.compareTo(previousDate) < 0)) {
        return false;
      }
      if (incomingDate == previousDate &&
          effectiveQuote.fetchedAt.isBefore(cached.fetchedAt)) {
        return false;
      }
    }
    await _dao.updateHoldingPrice(current.id, effectiveQuote.price);
    await _dao.upsertPriceCache(
      _priceCacheCompanion(quoteCacheKey(source, symbol), effectiveQuote),
    );
    // Off-exchange mutual fund NAVs are immutable once published for quoteDate;
    // persisting them to local PriceHistory keeps history backfill and K-line
    // lookups aligned even before Eastmoney's pingzhongdata CDN catches up.
    if (source == MarketSource.eastmoney &&
        effectiveQuote.quoteDate != null &&
        effectiveQuote.price > 0) {
      await _dao.upsertPriceHistory(source.storageName, symbol, {
        effectiveQuote.quoteDate!: effectiveQuote.price,
      });
    }
    return true;
  }
}
