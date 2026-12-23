import '../data/database.dart';
import 'daily_earnings.dart' show snapshotCalendarDate;
import 'earnings_breakdown.dart';
import 'holding_valuation.dart';
import 'legacy_transfer_principal.dart';

/// Time-range presets for instrument & account tracking curves.
enum TrackingRange {
  m1('近1月', 31),
  m3('近3月', 93),
  m6('近6月', 185),
  y1('近1年', 366),
  all('全部', null);

  const TrackingRange(this.label, this.days);
  final String label;
  final int? days;
}

/// One daily observation along a holding-group (instrument) or account series.
class TrackingPoint {
  const TrackingPoint({
    required this.date,
    required this.marketValue,
    required this.costBasis,
    required this.liabilities,
    required this.dailyProfit,
    required this.cumulativeProfit,
  });

  /// Calendar date (`yyyy-MM-dd`).
  final String date;

  /// Non-liability asset market value in CNY.
  final double marketValue;

  /// Non-liability cost basis in CNY.
  final double costBasis;

  /// Liability balance in CNY (positive number).
  final double liabilities;

  /// Net worth = `marketValue - liabilities`.
  double get netWorth => marketValue - liabilities;

  /// Flow-adjusted daily profit in CNY (buys/sells/transfers excluded).
  final double dailyProfit;

  /// Cumulative flow-adjusted profit from the start of the displayed window.
  final double cumulativeProfit;

  TrackingPoint withCumulativeProfit(double nextCumulative) => TrackingPoint(
    date: date,
    marketValue: marketValue,
    costBasis: costBasis,
    liabilities: liabilities,
    dailyProfit: dailyProfit,
    cumulativeProfit: nextCumulative,
  );
}

/// One calendar month's profit summary for the 12-month bar chart.
class MonthlyBarPoint {
  const MonthlyBarPoint({
    required this.year,
    required this.month,
    required this.profit,
    required this.rate,
    required this.days,
  });

  final int year;
  final int month;

  /// Sum of daily flow-adjusted profits in CNY.
  final double profit;

  /// Monthly return rate (`profit / monthStartMarketValue`), or null if no
  /// positive opening/first-day base exists.
  final double? rate;

  /// Number of snapshot observations in this month (0 = no data).
  final int days;
}

/// Builds a daily tracking series (CNY) for any set of [holdingIds] — used both
/// for a cross-account merged Instrument and for all holdings of an Account.
///
/// Daily profit follows the exact same convention as the earnings calendar and
/// product monthly earnings (`Δ(value - cost) + transferAdjustments`), so buys,
/// sells, deposits, and inter-account transfers never masquerade as profit.
List<TrackingPoint> buildHoldingSetTrackingSeries({
  required List<SnapshotRow> snapshots,
  required Set<int> holdingIds,
  List<TransactionRow> transactions = const [],
}) {
  if (snapshots.isEmpty || holdingIds.isEmpty) return const [];

  final resolvedTxns = resolveLegacyTransferPrincipal(snapshots, transactions);
  final ordered =
      snapshots
          .where((s) => s.currency == 'CNY' && snapshotCalendarDate(s.date) != null)
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));

  final points = <TrackingPoint>[];
  Map<int, DayHoldingValue>? prevAssets;
  Set<int>? allPrevAssetIds;
  String? prevDate;
  var cumulative = 0.0;

  for (final snap in ordered) {
    final values = snapshotHoldingValues(snap);
    if (values == null) continue;

    final curAssets = <int, DayHoldingValue>{};
    final allCurAssetIds = <int>{};
    var assets = 0.0;
    var cost = 0.0;
    var liabilities = 0.0;
    var hasAnyRow = false;

    for (final row in values) {
      if (!row.liability && (row.value != 0 || row.cost != 0)) {
        allCurAssetIds.add(row.holdingId);
      }
      if (!holdingIds.contains(row.holdingId)) continue;
      hasAnyRow = true;
      if (row.liability) {
        liabilities += row.value;
      } else {
        curAssets[row.holdingId] = row;
        assets += row.value;
        cost += row.cost;
      }
    }

    final hadPrevAsset = prevAssets != null &&
        prevAssets.values.any((v) => v.value.abs() > 1e-9 || v.cost.abs() > 1e-9);
    final hasCurPosition =
        assets.abs() > 1e-9 || cost.abs() > 1e-9 || liabilities.abs() > 1e-9;
    // Skip leading empty snapshots before any holding in the set existed.
    if (points.isEmpty && !hasCurPosition && !hasAnyRow) {
      prevAssets = curAssets;
      allPrevAssetIds = allCurAssetIds;
      prevDate = snap.date;
      continue;
    }

    var dailyProfit = 0.0;
    if (prevAssets != null && prevDate != null) {
      final observedIds = <int>{...prevAssets.keys, ...curAssets.keys};
      // Pass ALL portfolio non-liability holding IDs from both snapshots so
      // cross-holding / cross-account funded buys, sells, and transfers apply
      // their carried-gain adjustment to the selected subset accurately.
      final allObservedIds = <int>{
        ...?allPrevAssetIds,
        ...allCurAssetIds,
        ...observedIds,
      };
      final adjustments = internalTransferProfitAdjustments(
        resolvedTxns,
        prevDate,
        snap.date,
        allObservedIds,
        snapshotCreatedAt: snap.createdAt,
      );
      for (final id in observedIds) {
        final before = prevAssets[id];
        final after = curAssets[id];
        final beforeUnrealized = before == null ? 0.0 : before.value - before.cost;
        final afterUnrealized = after == null ? 0.0 : after.value - after.cost;
        final deltaRealized =
            (after?.realizedProfit ?? 0) - (before?.realizedProfit ?? 0);
        final deltaAdj =
            (after?.profitAdjustment ?? 0) - (before?.profitAdjustment ?? 0);
        dailyProfit +=
            (afterUnrealized - beforeUnrealized) +
            deltaRealized +
            deltaAdj +
            (adjustments[id] ?? 0);
      }
    }

    // Only emit a point if there is a position now or this is the closing day
    // right after a non-zero position exited (or a non-zero profit adjustment).
    final isObserved =
        hasCurPosition ||
        (hadPrevAsset && points.isNotEmpty) ||
        dailyProfit.abs() >= 1e-6;
    if (isObserved) {
      cumulative += dailyProfit;
      points.add(
        TrackingPoint(
          date: snap.date,
          marketValue: assets,
          costBasis: cost,
          liabilities: liabilities,
          dailyProfit: dailyProfit,
          cumulativeProfit: cumulative,
        ),
      );
    }

    prevAssets = curAssets;
    allPrevAssetIds = allCurAssetIds;
    prevDate = snap.date;
  }

  return points;
}

/// Slices [series] to [range] relative to the last observation date, and
/// re-bases `cumulativeProfit` to `0.0` at the start of the window.
List<TrackingPoint> sliceTrackingSeries(
  List<TrackingPoint> series,
  TrackingRange range,
) {
  if (series.isEmpty) return const [];
  // Full-history view keeps the true cumulative profit (including any
  // opening-day profit/loss on the holding's purchase date).
  if (range.days == null || series.length <= 1) {
    return series;
  }
  final lastDate = DateTime.tryParse('${series.last.date}T00:00:00Z');
  if (lastDate == null) return _rebaseCumulative(series);
  final cutoffDate = lastDate.subtract(Duration(days: range.days!));
  final cutoffKey =
      '${cutoffDate.year.toString().padLeft(4, '0')}-'
      '${cutoffDate.month.toString().padLeft(2, '0')}-'
      '${cutoffDate.day.toString().padLeft(2, '0')}';

  final startIdx = series.indexWhere((p) => p.date.compareTo(cutoffKey) >= 0);
  // When the entire holding history fits inside the selected window, preserve
  // its opening-day cumulative profit just like TrackingRange.all.
  if (startIdx <= 0) return series;
  // Keep one anchor point immediately before the cutoff when available so the
  // window starts smoothly from the prior baseline.
  final sliced = series.sublist(startIdx);
  return _rebaseCumulative(sliced);
}

List<TrackingPoint> _rebaseCumulative(List<TrackingPoint> points) {
  if (points.isEmpty) return const [];
  final base = points.first.cumulativeProfit;
  return [
    for (final p in points) p.withCumulativeProfit(p.cumulativeProfit - base),
  ];
}

/// Computes all 12 monthly profit bars (Jan..Dec) for [year] from [series].
List<MonthlyBarPoint> buildMonthlyProfitBars(
  List<TrackingPoint> series,
  int year,
) {
  final result = <MonthlyBarPoint>[];
  for (var m = 1; m <= 12; m++) {
    final prefix = '$year-${m.toString().padLeft(2, '0')}-';
    var profit = 0.0;
    var days = 0;
    double? base;
    for (var i = 0; i < series.length; i++) {
      final p = series[i];
      if (!p.date.startsWith(prefix)) continue;
      if (base == null || base <= 0) {
        final prevValue = i > 0 ? series[i - 1].marketValue : 0.0;
        final candidate = prevValue > 0 ? prevValue : p.marketValue;
        if (candidate > 0) base = candidate;
      }
      profit += p.dailyProfit;
      days++;
    }
    result.add(
      MonthlyBarPoint(
        year: year,
        month: m,
        profit: profit,
        rate: (days == 0 || base == null || base <= 0) ? null : profit / base,
        days: days,
      ),
    );
  }
  return result;
}

/// Sorted ascending list of years present in [series].
List<int> trackingAvailableYears(List<TrackingPoint> series) {
  final years = <int>{};
  for (final p in series) {
    if (p.date.length >= 4) {
      final y = int.tryParse(p.date.substring(0, 4));
      if (y != null) years.add(y);
    }
  }
  final sorted = years.toList()..sort();
  return sorted;
}
