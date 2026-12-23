import '../core/enums.dart';
import '../core/market_session.dart';
import '../core/symbols.dart';
import '../data/database.dart';
import 'holding_cost.dart';

/// Today's profit in the quote currency, adjusted for intraday trades.
///
/// Returns null when the quote is missing, when the cache was not written
/// today, or when the quote's `change` still describes an earlier session
/// for [source] (see `quoteChangeIsToday`) — a quote fetched on a weekend
/// or before the open carries the previous session's move, and showing it
/// as today's double-counts that session.
double? todayProfitOf(
  PriceCacheRow? row,
  double quantity, {
  DateTime? now,
  MarketSource? source,
  Iterable<TransactionRow>? transactions,
  int? holdingId,
}) {
  if (row == null || row.change == null) return null;
  final n = now ?? DateTime.now();
  if (!quoteObservationIsToday(
    n,
    fetchedAt: row.fetchedAt,
    quoteDate: row.quoteDate,
    source: source,
    symbol: row.symbol,
    currency: row.currency,
  )) {
    return null;
  }
  if (transactions == null) return row.change! * quantity;
  if (!quantity.isFinite ||
      quantity < 0 ||
      !row.price.isFinite ||
      row.price <= 0) {
    return null;
  }
  final previousClose = row.prevClose ?? row.price - row.change!;
  if (!previousClose.isFinite || previousClose <= 0) return null;
  final trades = <TransactionRow>[];
  var openingQuantity = quantity;
  for (final transaction in transactions) {
    if (holdingId != null && transaction.holdingId != holdingId) continue;
    if (!_isSameDay(transaction.occurredAt.toLocal(), n)) continue;
    final type = TransactionType.fromStorage(transaction.type);
    if (type == TransactionType.split ||
        type == TransactionType.transferIn ||
        type == TransactionType.transferOut) {
      return null;
    }
    if (type != TransactionType.buy && type != TransactionType.sell) continue;
    final tradedQuantity = transaction.quantity;
    final tradedPrice = transaction.price;
    if (tradedQuantity == null ||
        !tradedQuantity.isFinite ||
        tradedQuantity <= 0 ||
        tradedPrice == null ||
        !tradedPrice.isFinite ||
        tradedPrice <= 0 ||
        transaction.currency.toUpperCase() != row.currency.toUpperCase() ||
        transaction.occurredAt.isAfter(row.fetchedAt)) {
      return null;
    }
    openingQuantity += type == TransactionType.buy
        ? -tradedQuantity
        : tradedQuantity;
    trades.add(transaction);
  }
  const epsilon = 0.00000001;
  if (openingQuantity < -epsilon) return null;
  trades.sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
  var runningQuantity = openingQuantity;
  var result = quantity * row.change!;
  for (final transaction in trades) {
    final tradedQuantity = transaction.quantity!;
    final tradedPrice = transaction.price!;
    if (transaction.type == TransactionType.buy.storageName) {
      runningQuantity += tradedQuantity;
      result += tradedQuantity * (previousClose - tradedPrice);
    } else {
      runningQuantity -= tradedQuantity;
      if (runningQuantity < -epsilon) return null;
      result += tradedQuantity * (tradedPrice - previousClose);
    }
  }
  return result;
}

/// Today's change percentage (fraction) from the cached quote, or null.
double? todayChangePctOf(
  PriceCacheRow? row, {
  DateTime? now,
  MarketSource? source,
}) {
  if (row == null || row.changePct == null) return null;
  final n = now ?? DateTime.now();
  if (!quoteObservationIsToday(
    n,
    fetchedAt: row.fetchedAt,
    quoteDate: row.quoteDate,
    source: source,
    symbol: row.symbol,
    currency: row.currency,
  )) {
    return null;
  }
  return row.changePct;
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// CNY-converted market value of non-liability holdings.
double assetTotalOf(List<HoldingRow> holdings, Map<String, double> rates) {
  return holdings.fold(0.0, (sum, h) {
    final type = AssetType.fromStorage(h.assetType);
    if (type == AssetType.liability) return sum;
    final rate = valueRateOfOrNull(h, rates);
    if (rate == null) return sum;
    return sum + nativeHoldingValueOf(h) * rate;
  });
}

/// CNY-converted total outstanding balance of liability holdings.
double liabilityTotalOf(List<HoldingRow> holdings, Map<String, double> rates) {
  return holdings.fold(0.0, (sum, h) {
    if (AssetType.fromStorage(h.assetType) != AssetType.liability) return sum;
    final rate = valueRateOfOrNull(h, rates);
    if (rate == null) return sum;
    return sum + nativeHoldingValueOf(h) * rate;
  });
}
