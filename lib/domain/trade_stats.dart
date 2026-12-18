import '../core/enums.dart';
import '../core/symbols.dart';
import '../data/database.dart';

/// Aggregate trade statistics over all transactions.
class TradeStats {
  const TradeStats({
    required this.boughtTotal,
    required this.soldTotal,
    required this.incomeTotal,
    required this.expenseTotal,
    required this.dividendTotal,
    required this.realizedProfit,
    required this.monthlyCashflow,
    this.count = 0,
    this.missingCurrencies = const {},
  });

  final double boughtTotal;
  final double soldTotal;
  final double incomeTotal;
  final double expenseTotal;
  final double dividendTotal;

  /// Realized gains from sells (estimated with current unit cost).
  final double realizedProfit;

  /// 'yyyy-MM' -> net cash flow for that month.
  final Map<String, double> monthlyCashflow;

  /// Count of transactions included in this summary.
  final int count;

  /// Currencies omitted from strict CNY totals because no valid rate exists.
  final Set<String> missingCurrencies;

  /// Net cash flow: money in minus money out. Only rows that actually move
  /// cash are counted (sells credited to a cash holding, buys funded from a
  /// cash holding, income, expense, dividends). Internal movements —
  /// redemptions whose proceeds fund another holding, transfers — do not
  /// change the cash balance and are excluded.
  double get cashflow =>
      incomeTotal + dividendTotal + soldTotal - expenseTotal - boughtTotal;
}

/// Pure trade statistics math, unit-testable.
class TradeStatsCalculator {
  const TradeStatsCalculator();

  /// [cnyRates] converts each transaction's amount into CNY.
  /// With [requireFxRates], unconvertible amounts are excluded and reported
  /// in [TradeStats.missingCurrencies].
  TradeStats compute(
    List<TransactionRow> txns,
    List<HoldingRow> holdings, {
    Map<String, double> cnyRates = const {},
    bool requireFxRates = false,
  }) {
    double rateOf(String currency) {
      if (requireFxRates && currency.toUpperCase() == 'CNY') return 1;
      final rate = cnyRates[currency.toUpperCase()];
      return (rate == null || rate <= 0) ? 1 : rate;
    }

    var bought = 0.0;
    var sold = 0.0;
    var income = 0.0;
    var expense = 0.0;
    var dividend = 0.0;
    final monthly = <String, double>{};
    final missingCurrencies = <String>{};

    final costByHolding = <int, double>{
      for (final h in holdings) h.id: h.costPrice,
    };
    final holdingById = {for (final h in holdings) h.id: h};
    final typeByHolding = <int, AssetType>{
      for (final h in holdings) h.id: AssetType.fromStorage(h.assetType),
    };
    final fxLinkedByHolding = <int, bool>{
      for (final h in holdings) h.id: isFxLinked(h),
    };
    var realized = 0.0;

    for (final t in txns) {
      final type = TransactionType.fromStorage(t.type);
      if (requireFxRates) {
        final holdingType =
            t.holdingId == null ? null : typeByHolding[t.holdingId];
        final contributes = switch (type) {
          TransactionType.buy => t.cashSourceId != null,
          TransactionType.sell =>
            t.cashTargetId != null ||
                (!t.internalMove &&
                    holdingType != null &&
                    !holdingType.isAmountBased),
          TransactionType.income ||
          TransactionType.expense ||
          TransactionType.dividend => true,
          _ => false,
        };
        if (!contributes) continue;
        final currency = t.currency.toUpperCase();
        final rate = cnyRates[currency];
        if (currency != 'CNY' &&
            (rate == null || !rate.isFinite || rate <= 0)) {
          missingCurrencies.add(currency);
          continue;
        }
      }
      final month = '${t.occurredAt.year}-${t.occurredAt.month.toString().padLeft(2, '0')}';
      final flow = monthly[month] ?? 0.0;
      final amount = t.amount * rateOf(t.currency);

      switch (type) {
        case TransactionType.buy:
          // A buy without a cash source is funded by another holding
          // (e.g. "由 天天宝 出资"): an internal movement, no cash effect.
          if (t.cashSourceId != null) {
            bought += amount;
            monthly[month] = flow - amount;
          }
        case TransactionType.sell:
          // A sell without a cash target is a redemption whose proceeds
          // fund another holding: an internal movement, no cash effect.
          if (t.cashTargetId != null) {
            sold += amount;
            monthly[month] = flow + amount;
          }
          // Realized profit (price - unit cost) x quantity is only valid
          // for share-based holdings, where costPrice is a unit cost.
          // Amount-based holdings store the cumulative invested amount in
          // costPrice (unit price and unit cost are both 1.0), so their
          // realized profit is exactly 0 by construction. Internal
          // redemptions (proceeds fund another holding) never realize:
          // their cost basis travels with the units into the new position.
          if (t.internalMove) break;
          if (t.cashTargetId != null &&
              t.externalSellPrincipal == null &&
              t.costMoved &&
              t.costMovedAmount != null &&
              (t.amount - t.costMovedAmount!).abs() > 1e-6) {
            break;
          }
          final holdingType =
              t.holdingId == null ? null : typeByHolding[t.holdingId];
          if (holdingType != null && !holdingType.isAmountBased) {
            final holding = holdingById[t.holdingId]!;
            final unitCost = costByHolding[t.holdingId] ?? 0;
            final qty = t.quantity ?? 0;
            final price = t.price ?? 0;
            final principal = t.externalSellPrincipal;
            final proceedsRate = (fxLinkedByHolding[holding.id] ?? false)
                ? 1.0
                : rateOf(t.currency);
            if (principal == null) {
              final legacyProceeds = t.amount > 0 ? t.amount : price * qty;
              realized += (legacyProceeds - unitCost * qty) * proceedsRate;
            } else {
              final costRate =
                  costRateOfOrNull(holding, cnyRates) ?? proceedsRate;
              realized += t.amount * proceedsRate - principal * costRate;
            }
          }
        case TransactionType.income:
          income += amount;
          monthly[month] = flow + amount;
        case TransactionType.expense:
          expense += amount;
          monthly[month] = flow - amount;
        case TransactionType.dividend:
          dividend += amount;
          monthly[month] = flow + amount;
        case TransactionType.transferIn || TransactionType.transferOut:
          break; // internal movement, no net-worth effect
        case TransactionType.consume:
          break; // liability change, not a cash flow
        case TransactionType.split:
          break; // share adjustment, not a cash flow
        case TransactionType.calibration:
          break; // balance calibration, not an investment trade flow
      }
    }

    return TradeStats(
      boughtTotal: bought,
      soldTotal: sold,
      incomeTotal: income,
      expenseTotal: expense,
      dividendTotal: dividend,
      realizedProfit: realized,
      monthlyCashflow: monthly,
      count: txns.length,
      missingCurrencies: missingCurrencies,
    );
  }

  /// Per-holding realized profit from sell transactions, using the same
  /// formula as [compute]: (sell.price - unit cost at the time of the sell)
  /// x sell.quantity, converted to CNY via [cnyRates].
  ///
  /// [costByHolding] maps holding id to the unit cost that applied when the
  /// shares were sold (a fully sold-out holding keeps its last costPrice).
  /// [amountBasedHoldingIds] must list the amount-based holdings (cash /
  /// deposits / liquid wealth): their costPrice is the cumulative invested
  /// amount, not a unit cost, and their realized profit is exactly 0.
  /// Returns only holdings that have at least one sell.
  static Map<int, double> realizedProfitByHolding(
    List<TransactionRow> txns,
    Map<int, double> costByHolding, {
    Set<int> amountBasedHoldingIds = const {},
    Map<String, double> cnyRates = const {},
  }) {
    double rateOf(String currency) {
      final rate = cnyRates[currency.toUpperCase()];
      return (rate == null || rate <= 0) ? 1 : rate;
    }

    final result = <int, double>{};
    for (final t in txns) {
      if (TransactionType.fromStorage(t.type) != TransactionType.sell) continue;
      final holdingId = t.holdingId;
      if (holdingId == null) continue;
      // Internal redemption rows (proceeds fund another holding) carry the
      // cost into the new position instead of realizing it.
      if (t.internalMove) continue;
      if (t.cashTargetId != null &&
          t.externalSellPrincipal == null &&
          t.costMoved &&
          t.costMovedAmount != null &&
          (t.amount - t.costMovedAmount!).abs() > 1e-6) {
        continue;
      }
      if (amountBasedHoldingIds.contains(holdingId)) continue;
      final unitCost = costByHolding[holdingId] ?? 0;
      final qty = t.quantity ?? 0;
      final price = t.price ?? 0;
      final principal = t.externalSellPrincipal;
      final legacyProceeds = t.amount > 0 ? t.amount : price * qty;
      final profit = principal == null
          ? legacyProceeds - unitCost * qty
          : t.amount - principal;
      result[holdingId] = (result[holdingId] ?? 0) + profit * rateOf(t.currency);
    }
    return result;
  }

  /// Date of the most recent sell transaction, optionally filtered to a
  /// single holding. Null when no matching sell exists.
  static DateTime? lastSellDate(List<TransactionRow> txns, {int? holdingId}) {
    DateTime? latest;
    for (final t in txns) {
      if (TransactionType.fromStorage(t.type) != TransactionType.sell) continue;
      if (holdingId != null && t.holdingId != holdingId) continue;
      if (latest == null || t.occurredAt.isAfter(latest)) latest = t.occurredAt;
    }
    return latest;
  }
}
