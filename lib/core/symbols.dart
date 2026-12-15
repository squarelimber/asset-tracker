/// Market symbol normalization helpers.
library;

import '../data/database.dart';
import 'enums.dart';

final _pureSixDigit = RegExp(r'^\d{6}$');

/// Normalizes a bare 6-digit A-share/ETF code to the Sina format:
/// - 92xxxx -> bjxxxxxx (Beijing Stock Exchange)
/// - 5xxxxx / 6xxxxx -> shxxxxxx (Shanghai)
/// - 0xxxxx / 1xxxxx / 3xxxxx -> szxxxxxx (Shenzhen)
/// Prefixed mainland codes (`sh`/`sz`/`bj` + 6 digits) are lowercased;
/// other codes (hk/us...) pass through unchanged.
String normalizeSinaSymbol(String symbol) {
  final s = symbol.trim();
  if (RegExp(r'^(sh|sz|bj)\d{6}$', caseSensitive: false).hasMatch(s)) {
    return s.toLowerCase();
  }
  if (!_pureSixDigit.hasMatch(s)) return s;
  if (s.startsWith('92')) return 'bj$s';
  return switch (s[0]) {
    '5' || '6' => 'sh$s',
    _ => 'sz$s',
  };
}

/// Canonical mainland stock symbol used by both entry and name lookup.
String stockSymbolForEntry(String input) => normalizeSinaSymbol(input);

/// The add form offers a single fund type. Exchange-traded funds use
/// a prefixed quote symbol. Shanghai 519xxx and 6xxxxx funds use the fund NAV feed.
String? exchangeFundSymbol(String code) {
  final symbol = normalizeSinaSymbol(code.trim().toLowerCase());
  if (RegExp(r'^sh5(?!19)\d{5}$').hasMatch(symbol)) return symbol;
  return RegExp(r'^sz(?:159\d{3}|1[68]\d{4})$').hasMatch(symbol) ? symbol : null;
}

/// The symbol key under which this holding's quote is cached in
/// `price_cache`, matching the normalization used by `MarketService`
/// (bare 6-digit Sina codes get an exchange prefix, gold defaults to
/// AU99.99). Manual/amount-based holdings return null (no quote).
String? cacheSymbolFor(HoldingRow holding) {
  final type = AssetType.fromStorage(holding.assetType);
  if (type.isAmountBased) return null;
  final raw = (holding.symbol != null && holding.symbol!.isNotEmpty)
      ? holding.symbol!
      : type.defaultSymbol;
  if (raw == null) return null;
  final source = MarketSource.fromStorage(holding.marketSource);
  return source == MarketSource.sina ? normalizeSinaSymbol(raw) : raw;
}

/// Namespace quote keys by source while retaining the existing SQLite schema.
String quoteCacheKey(MarketSource source, String symbol) =>
    'quote:${source.storageName}:$symbol';

String? holdingQuoteCacheKey(HoldingRow holding) {
  final symbol = cacheSymbolFor(holding);
  return symbol == null
      ? null
      : quoteCacheKey(MarketSource.fromStorage(holding.marketSource), symbol);
}

/// Include old keys for safe source-checked fallback during upgrades.
List<String> holdingQuoteCacheKeys(Iterable<HoldingRow> holdings) => [
  for (final h in holdings) ...[
    if (holdingQuoteCacheKey(h) != null) holdingQuoteCacheKey(h)!,
    if (cacheSymbolFor(h) != null) cacheSymbolFor(h)!,
  ],
];

PriceCacheRow? cachedQuoteForHolding(
    Map<String, PriceCacheRow> cache, HoldingRow holding) {
  final symbol = cacheSymbolFor(holding);
  if (symbol == null) return null;
  final source = MarketSource.fromStorage(holding.marketSource);
  final current = cache[quoteCacheKey(source, symbol)];
  if (current != null) return current;
  final legacy = cache[symbol];
  // Native gold quotes were historically labelled forex by GoldFxSource.
  final legacySource = source == MarketSource.sge ? MarketSource.forex : source;
  return legacy?.source == legacySource.storageName ? legacy : null;
}

/// Currency codes with a live FX quote (Sina `fx_s{ccy}cny`, see
/// `GoldFxSource`). A holding whose *code* is one of these has an exchange
/// rate as its symbol — the only case where a unit price can legitimately
/// BE the rate. Single source of truth: the market source reuses this map.
const fxCurrencySymbols = <String, String>{
  'USD': 'fx_susdcny',
  'EUR': 'fx_seurcny',
  'HKD': 'fx_shkdcny',
  'GBP': 'fx_sgbpcny',
  'AUD': 'fx_saudcny',
  'CAD': 'fx_scadcny',
  'JPY': 'fx_sjpycny',
  'CHF': 'fx_schfcny',
};

/// Whether [symbol] is a supported FX currency code (e.g. `USD`), as opposed
/// to a product code (e.g. `Y05A9W10006A`, `JY040214`).
bool isFxCurrencyCode(String? symbol) =>
    symbol != null && fxCurrencySymbols.containsKey(symbol.trim().toUpperCase());

/// Whether the holding is *rate-linked*: a 银行理财 whose code is a currency
/// (e.g. `USD`) is priced by the live exchange rate, so the CNY conversion
/// is already embedded in `latestPrice` (市值 = 数量 × 汇率) and no second
/// factor may be applied — its currency is a free label.
///
/// Bank-wealth products quoted by their *product* code are NOT rate-linked
/// even though they carry `forex` as their market source (that source is
/// just the "no live NAV feed, priced manually" marker for 银行理财): the
/// unit price is a foreign-currency NAV (e.g. 1.118 USD), so both the market
/// value and the cost convert by FX like any other foreign holding.
bool isFxLinked(HoldingRow h) {
  if (MarketSource.fromStorage(h.marketSource) != MarketSource.forex) {
    return false;
  }
  return isFxCurrencyCode(h.symbol);
}

bool hasManualNav(HoldingRow holding) =>
    holding.assetType == AssetType.bankWealth.storageName &&
    !isFxLinked(holding);

/// Whether a holding relies on manual NAV or manual unit-price updates
/// (net-value bank wealth or any non-amount, non-debt holding using the
/// `manual` market source).
bool supportsManualPriceUpdate(HoldingRow holding) {
  if (holding.archived) return false;
  final type = AssetType.fromStorage(holding.assetType);
  if (type.isAmountBased || type == AssetType.liability) return false;
  if (hasManualNav(holding)) return true;
  return MarketSource.fromStorage(holding.marketSource) == MarketSource.manual;
}

/// Currency codes in [currencies] that [cnyRates] cannot convert to CNY.
///
/// [valueRateOf] returns 1 for a code it does not know, which keeps the UI
/// working for a genuinely rate-less holding but makes a **partial** rate
/// table dangerous: the whole FX leg silently disappears and the result
/// still looks like a plausible number. Callers that persist the figure
/// (daily snapshots, history rebuilds) must refuse to write while this list
/// is non-empty, rather than record a value they know is wrong.
List<String> missingCnyRates(
  Iterable<String> currencies,
  Map<String, double> cnyRates,
) {
  final missing = <String>[];
  for (final raw in currencies) {
    final code = raw.toUpperCase();
    if (cnyRateOf(code, cnyRates) == null) missing.add(code);
  }
  return missing;
}

double? cnyRateOf(String currency, Map<String, double> rates) {
  final code = currency.toUpperCase();
  if (code == 'CNY') return 1;
  final rate = rates[code];
  return rate != null && rate.isFinite && rate > 0 ? rate : null;
}

double? valueRateOfOrNull(HoldingRow h, Map<String, double> rates) =>
    isFxLinked(h) ? 1 : cnyRateOf(h.currency, rates);

double? costRateOfOrNull(HoldingRow h, Map<String, double> rates) {
  if (h.currency.toUpperCase() == 'CNY' || isFxLinked(h)) return 1;
  final fx = h.costFxRate;
  if (fx != null && fx.isFinite && fx > 0) return fx;
  return cnyRateOf(h.currency, rates);
}

/// CNY conversion rate for a holding's market value: the current FX rate
/// (1 for CNY holdings and rate-linked holdings, see [isFxLinked]).
double valueRateOf(HoldingRow h, Map<String, double> cnyRates) =>
    valueRateOfOrNull(h, cnyRates) ?? 1;

/// CNY conversion rate for a holding's cost basis: the exchange rate
/// recorded at purchase time (costFxRate), falling back to the current
/// rate. 1 for CNY holdings and rate-linked holdings (see [isFxLinked]).
double costRateOf(HoldingRow h, Map<String, double> cnyRates) =>
    costRateOfOrNull(h, cnyRates) ?? 1;

/// Whether the holding has no usable price HISTORY source and its history
/// should be smoothed by interpolation: manual-NAV assets (bank wealth,
/// cash-management types, manually priced bonds/futures/property) and
/// FX-linked bank wealth (a live rate exists but no historical series).
/// Liabilities are excluded — they roll up separately in the net worth.
bool isSmoothedHolding(HoldingRow h) {
  final type = AssetType.fromStorage(h.assetType);
  if (type == AssetType.liability) return false;
  final source = MarketSource.fromStorage(h.marketSource);
  if (type == AssetType.bankWealth) {
    return source == MarketSource.manual || source == MarketSource.forex;
  }
  return source == MarketSource.manual;
}
