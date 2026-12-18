import '../core/enums.dart';
import '../core/symbols.dart';
import '../data/database.dart';
import 'holding_category.dart';
import 'holding_cost.dart';

/// Per-asset-type breakdown entry (CNY-converted values).
class TypeBreakdown {
  const TypeBreakdown({required this.type, required this.marketValue, required this.cost});

  final AssetType type;
  final double marketValue;
  final double cost;

  double get profit => marketValue - cost;
  double get profitPct => cost == 0 ? 0 : profit / cost;
}

/// Per-allocation-category breakdown entry (CNY-converted values).
///
/// Grouped by [effectiveCategoryOf], i.e. the holding's manual category
/// override when set, so a 黄金ETF counts towards 黄金 rather than 权益.
class CategoryBreakdown {
  const CategoryBreakdown({
    required this.category,
    required this.marketValue,
    required this.cost,
  });

  final AssetCategory category;
  final double marketValue;
  final double cost;
}

/// Per-risk-tier breakdown entry.
class RiskBreakdown {
  const RiskBreakdown({required this.risk, required this.marketValue, required this.cost});

  final RiskLevel risk;
  final double marketValue;
  final double cost;
}

/// Aggregated portfolio figures computed from holdings.
/// All amounts are in CNY (per-holding currency converted via [cnyRates]).
class PortfolioSummary {
  const PortfolioSummary({
    required this.totalAssets,
    required this.totalLiabilities,
    required this.totalCost,
    required this.todayChange,
    required this.todayChangePct,
    required this.breakdown,
    this.categoryBreakdown = const [],
    this.riskBreakdown = const [],
    this.realizedProfit = 0,
    this.missingCurrencies = const {},
  });

  final double totalAssets;
  final double totalLiabilities;
  final double totalCost;
  final double todayChange;
  final double? todayChangePct;
  final List<TypeBreakdown> breakdown;

  /// Market value per high-level allocation category. Unlike [breakdown]
  /// (which groups by asset type), this honours each holding's manual
  /// category override, so it is the correct source for the allocation view
  /// and the target-allocation comparison.
  final List<CategoryBreakdown> categoryBreakdown;

  /// Market value per risk tier.
  final List<RiskBreakdown> riskBreakdown;

  /// Sum of realized gains from sell transactions (approximate: computed
  /// with the current unit cost when the average cost may have changed).
  final double realizedProfit;

  /// Foreign amounts omitted because they cannot be valued in CNY.
  final Set<String> missingCurrencies;

  double get netWorth => totalAssets - totalLiabilities;

  /// Market value minus cost basis; equals the current unrealized profit
  /// (realized gains never enter this difference, see [unrealizedProfit]).
  double get profit => totalAssets - totalCost;
  double get profitPct => totalCost == 0 ? 0 : profit / totalCost;

  /// Current unrealized (floating) profit.
  ///
  /// Bookkeeping identity: buy/sell proceeds move cash value and cost
  /// together, and a sell shrinks the holding's cost at cost basis, so
  /// `totalAssets - totalCost` already excludes realized gains.
  double get unrealizedProfit => profit;

  /// Total return = unrealized + realized.
  double get totalProfit => profit + realizedProfit;
  double get totalProfitPct => totalCost == 0 ? 0 : totalProfit / totalCost;
}

/// Pure portfolio math, unit-testable without widgets or DB.
class PortfolioCalculator {
  const PortfolioCalculator();

  /// Computes the summary from holdings and cached previous prices.
  ///
  /// [prevPriceBySymbol] maps symbol -> previous close price (same currency
  /// as the holding) used to compute today's change.
  /// [prevPriceByHoldingId] takes precedence and distinguishes sources that
  /// share a symbol.
  /// [cnyRates] maps ISO currency code -> CNY per unit. Holdings without a
  /// valid rate are excluded from both market value and cost totals.
  /// [sellTransactions] (optional) feeds the realized-profit estimate.
  PortfolioSummary compute(
    List<HoldingRow> holdings, {
    Map<String, double> prevPriceBySymbol = const {},
    Map<int, double> prevPriceByHoldingId = const {},
    Map<String, double> cnyRates = const {},
    List<TransactionRow> sellTransactions = const [],
  }) {
    var assets = 0.0;
    var liabilities = 0.0;
    var cost = 0.0;
    var todayChange = 0.0;
    var prevTotal = 0.0;
    final missingCurrencies = <String>{};

    final byType = <AssetType, double>{};
    final costByType = <AssetType, double>{};
    final byCategory = <AssetCategory, double>{};
    final costByCategory = <AssetCategory, double>{};
    final byRisk = <RiskLevel, double>{};
    final costByRisk = <RiskLevel, double>{};

    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      final risk = RiskLevel.fromStorage(h.riskLevel) ?? RiskLevel.autoOf(type);
      // Amount-based assets and liabilities store the balance directly in
      // quantity (price fixed at 1); costPrice stores the cumulative invested
      // amount for amount-based assets and is 0 for liabilities.
      final rawValue = nativeHoldingValueOf(h);
      final rawCost = type == AssetType.liability
          ? 0.0
          : (type.isAmountBased
                ? effectiveCostOf(h)
                : h.quantity * h.costPrice);
      final rate = valueRateOfOrNull(h, cnyRates);
      if (rate == null) {
        if (h.quantity != 0 || rawCost != 0) {
          missingCurrencies.add(h.currency.toUpperCase());
        }
        continue;
      }
      final marketValue = rawValue * rate;
      final holdingCost = rawCost * costRateOfOrNull(h, cnyRates)!;
      if (type == AssetType.liability) {
        liabilities += marketValue;
        continue;
      }
      assets += marketValue;
      cost += holdingCost;
      byType[type] = (byType[type] ?? 0) + marketValue;
      costByType[type] = (costByType[type] ?? 0) + holdingCost;
      final category = effectiveCategoryOf(h);
      byCategory[category] = (byCategory[category] ?? 0) + marketValue;
      costByCategory[category] = (costByCategory[category] ?? 0) + holdingCost;
      byRisk[risk] = (byRisk[risk] ?? 0) + marketValue;
      costByRisk[risk] = (costByRisk[risk] ?? 0) + holdingCost;

      final symbol = h.symbol;
      final prev = prevPriceByHoldingId[h.id] ?? ((symbol != null && prevPriceBySymbol.containsKey(symbol))
          ? prevPriceBySymbol[symbol]
          : null);
      if (prev != null && prev > 0) {
        todayChange += (h.latestPrice - prev) * h.quantity * rate;
        prevTotal += prev * h.quantity * rate;
      }
    }

    final breakdown = [
      for (final entry in byType.entries)
        TypeBreakdown(
          type: entry.key,
          marketValue: entry.value,
          cost: costByType[entry.key] ?? 0,
        ),
    ]..sort((a, b) => b.marketValue.compareTo(a.marketValue));

    final categoryBreakdown = [
      for (final entry in byCategory.entries)
        CategoryBreakdown(
          category: entry.key,
          marketValue: entry.value,
          cost: costByCategory[entry.key] ?? 0,
        ),
    ]..sort((a, b) => b.marketValue.compareTo(a.marketValue));

    final riskBreakdown = [
      for (final entry in byRisk.entries)
        RiskBreakdown(
          risk: entry.key,
          marketValue: entry.value,
          cost: costByRisk[entry.key] ?? 0,
        ),
    ]..sort((a, b) => b.marketValue.compareTo(a.marketValue));

    final realized = _realizedProfit(
      holdings,
      sellTransactions,
      cnyRates,
      missingCurrencies,
    );

    return PortfolioSummary(
      totalAssets: assets,
      totalLiabilities: liabilities,
      totalCost: cost,
      todayChange: todayChange,
      todayChangePct: prevTotal == 0 ? null : todayChange / prevTotal,
      breakdown: breakdown,
      categoryBreakdown: categoryBreakdown,
      riskBreakdown: riskBreakdown,
      realizedProfit: realized,
      missingCurrencies: Set.unmodifiable(missingCurrencies),
    );
  }

  /// Sum of realized gains over all sell transactions, converted into CNY.
  /// Legacy entries without a recorded principal use the current unit cost.
  double _realizedProfit(
    List<HoldingRow> holdings,
    List<TransactionRow> sells,
    Map<String, double> cnyRates,
    Set<String> missingCurrencies,
  ) {
    if (sells.isEmpty) return 0;
    final costByHolding = <int, double>{
      for (final h in holdings) h.id: h.costPrice,
    };
    final holdingById = {for (final h in holdings) h.id: h};
    final typeByHolding = <int, AssetType>{
      for (final h in holdings) h.id: AssetType.fromStorage(h.assetType),
    };
    // Rate-linked holdings (symbol is the currency code) are already priced
    // in CNY — their unit price embeds the FX leg — so their realized profit
    // must NOT be multiplied by a rate again. Mirror valueRateOf/costRateOf,
    // which apply the same carve-out to market value and cost; skipping it
    // here double-converts a foreign-listed bank-wealth sell.
    final fxLinkedByHolding = <int, bool>{
      for (final h in holdings) h.id: isFxLinked(h),
    };
    var total = 0.0;
    for (final t in sells) {
      if (TransactionType.fromStorage(t.type) != TransactionType.sell) continue;
      final holdingId = t.holdingId;
      if (holdingId == null) continue;
      // Skip internal redemptions and legacy carried-cost cash sells whose
      // gain/loss was already folded into the receiving cash holding's
      // unrealized profit, so the same gain is never double-counted.
      if (t.internalMove) continue;
      if (t.cashTargetId != null &&
          t.externalSellPrincipal == null &&
          t.costMoved &&
          t.costMovedAmount != null &&
          (t.amount - t.costMovedAmount!).abs() > 1e-6) {
        continue;
      }
      // Realized profit is only valid for share-based holdings, where
      // costPrice is a unit cost. Amount-based holdings store the cumulative
      // invested amount in costPrice (unit price and unit cost are both 1.0),
      // so their realized profit is exactly 0 by construction.
      final holdingType = typeByHolding[holdingId];
      if (holdingType == null || holdingType.isAmountBased) continue;
      final unitCost = costByHolding[holdingId] ?? 0;
      final qty = t.quantity ?? 0;
      final price = t.price ?? 0;
      final rate = (fxLinkedByHolding[holdingId] ?? false)
          ? 1.0
          : cnyRateOf(t.currency, cnyRates);
      final principal = t.externalSellPrincipal;
      final legacyProceeds = t.amount > 0 ? t.amount : price * qty;
      final legacyProfit = legacyProceeds - unitCost * qty;
      if (principal == null && legacyProfit == 0) continue;
      if (rate == null) {
        missingCurrencies.add(t.currency.toUpperCase());
        continue;
      }
      if (principal == null) {
        total += legacyProfit * rate;
      } else {
        final holding = holdingById[holdingId]!;
        final costRate = costRateOfOrNull(holding, cnyRates);
        if (costRate == null) {
          missingCurrencies.add(holding.currency.toUpperCase());
          continue;
        }
        total += t.amount * rate - principal * costRate;
      }
    }
    return total;
  }
}
