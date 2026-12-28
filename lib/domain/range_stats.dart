import 'dart:math';

import '../data/database.dart';

/// Selectable trend ranges for the net worth chart.
enum RangeOption {
  month1('近1月'),
  month3('近3月'),
  ytd('今年以来'),
  year1('近1年'),
  year3('近3年'),
  all('全部'),
  custom('自定义');

  const RangeOption(this.label);

  final String label;

  /// Computes the inclusive start date for a preset option, or null for all.
  DateTime? startDate(DateTime now) => switch (this) {
    month1 => _monthsBefore(now, 1),
    month3 => _monthsBefore(now, 3),
    ytd => DateTime(now.year, 1, 1),
    year1 => _monthsBefore(now, 12),
    year3 => _monthsBefore(now, 36),
    all || custom => null,
  };

  static DateTime _monthsBefore(DateTime now, int months) {
    final month = now.month - months;
    final lastDay = DateTime(now.year, month + 1, 0).day;
    return DateTime(now.year, month, min(now.day, lastDay));
  }
}

/// Stats for a selected snapshot range.
///
/// The range profit is measured as the change in `assets - cost` between the
/// first and last snapshot, where `assets = totalValue + liabilities` (net
/// worth with the debt added back). It is unaffected by new money flowing in
/// during the range (adding 1 yuan raises both value and cost) and by
/// liability changes (credit-card spending, borrowing, repayment), so it
/// reflects actual portfolio gains instead of net-worth movement.
class RangeStats {
  const RangeStats({
    required this.startValue,
    required this.endValue,
    required this.startCost,
    required this.endCost,
    required this.days,
    this.startRealized = 0,
    this.endRealized = 0,
    this.startAdjustment = 0,
    this.endAdjustment = 0,
  });

  final double startValue;
  final double endValue;
  final double startCost;
  final double endCost;
  final int days;
  final double startRealized;
  final double endRealized;
  final double startAdjustment;
  final double endAdjustment;

  /// Profit at range start (market value - cost).
  double get startProfit =>
      startValue - startCost + startRealized + startAdjustment;

  /// Profit at range end (market value - cost).
  double get endProfit => endValue - endCost + endRealized + endAdjustment;

  /// Gain realized over the range, independent of new investments.
  double get profit => endProfit - startProfit;

  /// Return relative to the capital at range start.
  double get profitPct => startCost == 0 ? 0 : profit / startCost;

  /// Annualized return over the range, null when not computable.
  double? get annualized {
    if (days <= 0 || profitPct <= -1) return null;
    final years = days / 365.0;
    final value = pow(1 + profitPct, 1 / years).toDouble() - 1;
    return value.isFinite ? value : null;
  }
}

/// Computes range stats from daily snapshots.
/// Snapshots must already be filtered to the requested window; returns null
/// when fewer than 2 points are available (nothing to compare).
class RangeStatsCalculator {
  const RangeStatsCalculator();

  RangeStats? compute(List<SnapshotRow> snapshots) {
    if (snapshots.length < 2) return null;
    final first = snapshots.first;
    final last = snapshots.last;
    final firstDate = DateTime.tryParse(first.date);
    final lastDate = DateTime.tryParse(last.date);
    final days = (firstDate != null && lastDate != null)
        ? DateTime.utc(lastDate.year, lastDate.month, lastDate.day)
            .difference(
              DateTime.utc(firstDate.year, firstDate.month, firstDate.day),
            )
            .inDays
        : snapshots.length;
    return RangeStats(
      startValue: first.totalValue + first.liabilities,
      endValue: last.totalValue + last.liabilities,
      startCost: first.totalCost,
      endCost: last.totalCost,
      startRealized: first.realizedProfit ?? 0,
      endRealized: last.realizedProfit ?? 0,
      startAdjustment: first.profitAdjustment ?? 0,
      endAdjustment: last.profitAdjustment ?? 0,
      days: days,
    );
  }

  /// Filters snapshots to [from]..[to] (dates are yyyy-MM-dd strings).
  List<SnapshotRow> filter(
    List<SnapshotRow> snapshots, {
    String? from,
    String? to,
  }) {
    return snapshots.where((s) {
      if (from != null && s.date.compareTo(from) < 0) return false;
      if (to != null && s.date.compareTo(to) > 0) return false;
      return true;
    }).toList();
  }

  /// Resolves the effective `[from, to]` window for [range] clamped by an
  /// optional persisted [effectiveStartDate] (yyyy-MM-dd), and filters
  /// [snapshots] accordingly.
  List<SnapshotRow> filterForRange(
    List<SnapshotRow> snapshots, {
    required RangeOption range,
    required DateTime now,
    DateTime? customFrom,
    DateTime? customTo,
    String? effectiveStartDate,
  }) {
    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final startDate = range == RangeOption.custom
        ? customFrom
        : range.startDate(now);
    final endDate = range == RangeOption.custom
        ? customTo
        : (range == RangeOption.all ? null : now);

    var from = startDate == null ? null : fmt(startDate);
    if (effectiveStartDate != null && effectiveStartDate.isNotEmpty) {
      if (from == null || effectiveStartDate.compareTo(from) > 0) {
        from = effectiveStartDate;
      }
    }
    final to = endDate == null ? null : fmt(endDate);
    return filter(snapshots, from: from, to: to);
  }

  /// Returns the [RangeOption] presets that remain meaningful under an
  /// optional [effectiveStartDate] (`yyyy-MM-dd`).
  ///
  /// Any preset whose natural start date is strictly earlier than
  /// [effectiveStartDate] would collapse to the exact same span as
  /// [RangeOption.all], so it is omitted to keep the range bar concise.
  /// [RangeOption.all] and [RangeOption.custom] are always kept; [RangeOption.ytd]
  /// is kept when its start date is on or after [effectiveStartDate].
  List<RangeOption> visibleRangeOptions({
    required DateTime now,
    String? effectiveStartDate,
  }) {
    if (effectiveStartDate == null || effectiveStartDate.isEmpty) {
      return RangeOption.values;
    }
    final eff = DateTime.tryParse(effectiveStartDate);
    if (eff == null) return RangeOption.values;
    final effDay = DateTime(eff.year, eff.month, eff.day);
    return [
      for (final option in RangeOption.values)
        if (option == RangeOption.all || option == RangeOption.custom)
          option
        else if (option.startDate(now) case final start?)
          if (option == RangeOption.ytd
              ? !start.isBefore(effDay)
              : start.isAfter(effDay))
            option,
    ];
  }
}
