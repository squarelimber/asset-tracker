import 'dart:math';

import '../data/database.dart';
import 'daily_earnings.dart';

/// Standard portfolio performance metrics computed from daily snapshots:
/// - Time-Weighted Return (TWR): chain-linked sub-period returns immune to
///   external deposits, withdrawals, and operating-cash calibrations.
/// - Money-Weighted Annualized Return (XIRR): investor return accounting for
///   cash-flow timing and sizing.
/// - Risk metrics derived from the TWR curve: max drawdown, recovery days,
///   annualized volatility, and Sharpe ratio.
class PerformanceSummary {
  const PerformanceSummary({
    required this.days,
    this.spanDays = 0,
    required this.twr,
    required this.xirr,
    required this.maxDrawdown,
    required this.maxDrawdownStart,
    required this.maxDrawdownEnd,
    required this.recoveryDays,
    required this.annualizedVolatility,
    required this.sharpeRatio,
    required this.twrSeries,
  });

  final int days;

  /// Calendar days between the first and last snapshot in the evaluated window.
  final int spanDays;
  final double? twr;
  final double? xirr;
  final double? maxDrawdown;
  final String? maxDrawdownStart;
  final String? maxDrawdownEnd;
  final int? recoveryDays;
  final double? annualizedVolatility;
  final double? sharpeRatio;

  /// Cumulative TWR fraction by date (e.g. `0.12` = +12%).
  final List<({String date, double cumulativeTwr})> twrSeries;
}

/// Exact algebraic decomposition of a foreign-currency holding's CNY gain into
/// underlying asset price return vs. exchange-rate (FX) return:
///
/// ```
/// assetGainCny = (marketNative - costNative) * costFxRate
/// fxGainCny    = marketNative * (currentFxRate - costFxRate)
/// assetGainCny + fxGainCny == marketNative * currentFxRate - costNative * costFxRate
///                          == totalGainCny
/// ```
class CurrencyAttribution {
  const CurrencyAttribution({
    required this.totalGainCny,
    required this.assetGainCny,
    required this.fxGainCny,
    required this.assetReturnPct,
    required this.fxReturnPct,
  });

  final double totalGainCny;
  final double assetGainCny;
  final double fxGainCny;
  final double? assetReturnPct;
  final double? fxReturnPct;
}

CurrencyAttribution attributeCurrencyReturn({
  required double marketNative,
  required double costNative,
  required double costFxRate,
  required double currentFxRate,
}) {
  final totalCny = marketNative * currentFxRate - costNative * costFxRate;
  final assetGainCny = (marketNative - costNative) * costFxRate;
  final fxGainCny = marketNative * (currentFxRate - costFxRate);
  final assetPct = costNative > 0 ? (marketNative - costNative) / costNative : null;
  final fxPct = costFxRate > 0 ? (currentFxRate - costFxRate) / costFxRate : null;
  return CurrencyAttribution(
    totalGainCny: totalCny,
    assetGainCny: assetGainCny,
    fxGainCny: fxGainCny,
    assetReturnPct: assetPct,
    fxReturnPct: fxPct,
  );
}

class PerformanceCalculator {
  const PerformanceCalculator();

  /// Minimum calendar day span required before annualizing XIRR / Sharpe.
  static const defaultMinAnnualizeDays = 30;

  static DateTime? _parseCalendarDate(String raw) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
    if (m == null) return null;
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final dt = DateTime.utc(y, mo, d);
    if (dt.year != y || dt.month != mo || dt.day != d) return null;
    return dt;
  }

  static int _calendarDaysBetween(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day)
          .difference(DateTime.utc(a.year, a.month, a.day))
          .inDays;

  /// Computes TWR, XIRR, drawdown, volatility, and Sharpe ratio from CNY
  /// daily snapshots using gross asset value ([snapshotAssets]) so liabilities
  /// never distort asset returns or exclude negative-net-worth portfolios.
  PerformanceSummary compute(
    List<SnapshotRow> snapshots, {
    double riskFreeRate = 0.02,
    int minAnnualizeDays = defaultMinAnnualizeDays,
  }) {
    final parsed = <({SnapshotRow row, DateTime date, double assets})>[];
    for (final s in snapshots) {
      if (s.currency.toUpperCase() != 'CNY') continue;
      final dt = _parseCalendarDate(s.date);
      if (dt == null) continue;
      final assets = snapshotAssets(s);
      if (!assets.isFinite || assets <= 0) continue;
      parsed.add((row: s, date: dt, assets: assets));
    }
    parsed.sort((a, b) => a.row.date.compareTo(b.row.date));
    if (parsed.length < 2) {
      return PerformanceSummary(
        days: parsed.length,
        spanDays: 0,
        twr: null,
        xirr: null,
        maxDrawdown: null,
        maxDrawdownStart: null,
        maxDrawdownEnd: null,
        recoveryDays: null,
        annualizedVolatility: null,
        sharpeRatio: null,
        twrSeries: [
          for (final item in parsed) (date: item.row.date, cumulativeTwr: 0.0),
        ],
      );
    }

    var nav = 1.0;
    final twrSeries = <({String date, double cumulativeTwr})>[
      (date: parsed.first.row.date, cumulativeTwr: 0.0),
    ];
    final dailyReturns = <double>[];

    // External cash flows for XIRR: initial capital outflow = -A_0,
    // subsequent implied net asset inflows = -(ΔA - ΔassetProfit), terminal = +A_last.
    final xirrFlows = <({DateTime date, double cashFlow})>[
      (date: parsed.first.date, cashFlow: -parsed.first.assets),
    ];

    var peakNav = 1.0;
    var peakDate = parsed.first.row.date;
    var maxDd = 0.0;
    String? ddStart;
    String? ddEnd;
    int? ddEndIndex;

    for (var i = 1; i < parsed.length; i++) {
      final prev = parsed[i - 1];
      final cur = parsed[i];
      final profitDelta =
          snapshotAssetProfit(cur.row) - snapshotAssetProfit(prev.row);
      final netExternalInflow = (cur.assets - prev.assets) - profitDelta;
      // Modified-Dietz-style opening base: opening assets + half of same-day
      // positive inflow, preventing >100% distortion on large deposits while
      // staying consistent with asset-level return attribution.
      final base =
          prev.assets + (netExternalInflow > 0 ? netExternalInflow * 0.5 : 0);
      final r = (base > 0 && profitDelta.isFinite) ? profitDelta / base : 0.0;
      if (r.isFinite && r > -1) {
        nav *= (1 + r);
        dailyReturns.add(r);
      }
      twrSeries.add((date: cur.row.date, cumulativeTwr: nav - 1));

      if (netExternalInflow.abs() > 0.01) {
        xirrFlows.add((
          date: cur.date,
          cashFlow: -netExternalInflow,
        ));
      }

      if (nav > peakNav) {
        peakNav = nav;
        peakDate = cur.row.date;
      } else if (peakNav > 0) {
        final dd = (nav - peakNav) / peakNav; // negative or 0
        if (dd < maxDd) {
          maxDd = dd;
          ddStart = peakDate;
          ddEnd = cur.row.date;
          ddEndIndex = i;
        }
      }
    }

    xirrFlows.add((
      date: parsed.last.date,
      cashFlow: parsed.last.assets,
    ));

    // Compute recovery days after the maximum drawdown trough if recovered.
    int? recoveryDays;
    if (ddEndIndex != null && ddStart != null) {
      final startIdx = parsed.indexWhere((s) => s.row.date == ddStart);
      if (startIdx >= 0) {
        final targetNav = 1.0 + twrSeries[startIdx].cumulativeTwr;
        for (var j = ddEndIndex + 1; j < twrSeries.length; j++) {
          if (1.0 + twrSeries[j].cumulativeTwr >= targetNav - 1e-9) {
            recoveryDays = _calendarDaysBetween(
              parsed[ddEndIndex].date,
              parsed[j].date,
            );
            break;
          }
        }
      }
    }

    final spanDays = _calendarDaysBetween(parsed.first.date, parsed.last.date);
    final canAnnualize = spanDays >= minAnnualizeDays;

    double? annVol;
    double? sharpe;
    if (dailyReturns.length >= 2) {
      final mean =
          dailyReturns.reduce((a, b) => a + b) / dailyReturns.length;
      final variance = dailyReturns
              .map((r) => (r - mean) * (r - mean))
              .reduce((a, b) => a + b) /
          (dailyReturns.length - 1);
      final std = sqrt(variance);
      // Calendar-day annualization (matching RiskMetricsCalculator): uses
      // 365 / avgStepDays so daily snapshots scale by sqrt(365) and sparse
      // snapshots with multi-day gaps do not overstate volatility.
      final avgStepDays =
          spanDays > 0 ? spanDays / dailyReturns.length : 1.0;
      final periodsPerYear = 365.0 / avgStepDays.clamp(1.0, 365.0);
      annVol = std * sqrt(periodsPerYear);
      if (canAnnualize && annVol > 1e-9) {
        final annReturn = spanDays > 0 && nav > 0
            ? pow(nav, 365.0 / spanDays).toDouble() - 1
            : mean * periodsPerYear;
        if (annReturn.isFinite) {
          sharpe = (annReturn - riskFreeRate) / annVol;
        }
      }
    }

    return PerformanceSummary(
      days: parsed.length,
      spanDays: spanDays,
      twr: nav - 1,
      xirr: canAnnualize ? computeXirr(xirrFlows) : null,
      maxDrawdown: maxDd,
      maxDrawdownStart: ddStart,
      maxDrawdownEnd: ddEnd,
      recoveryDays: recoveryDays,
      annualizedVolatility: annVol,
      sharpeRatio: sharpe,
      twrSeries: twrSeries,
    );
  }

  /// Solves annualized money-weighted return (XIRR) for dated cash flows
  /// (negative = deposit/investment, positive = withdrawal/terminal value).
  /// Returns null when flows lack both signs, span 0 days, or do not converge.
  double? computeXirr(List<({DateTime date, double cashFlow})> flows) {
    if (flows.length < 2) return null;
    final hasPos = flows.any((f) => f.cashFlow > 0);
    final hasNeg = flows.any((f) => f.cashFlow < 0);
    if (!hasPos || !hasNeg) return null;

    final sorted = [...flows]..sort((a, b) => a.date.compareTo(b.date));
    final t0 = sorted.first.date;
    final totalDays = _calendarDaysBetween(t0, sorted.last.date);
    if (totalDays <= 0) return null;

    final years = [
      for (final f in sorted) _calendarDaysBetween(t0, f.date) / 365.0,
    ];

    double npv(double rate) {
      var sum = 0.0;
      for (var i = 0; i < sorted.length; i++) {
        sum += sorted[i].cashFlow / pow(1 + rate, years[i]);
      }
      return sum;
    }

    double dNpv(double rate) {
      var sum = 0.0;
      for (var i = 0; i < sorted.length; i++) {
        if (years[i] == 0) continue;
        sum -= years[i] * sorted[i].cashFlow / pow(1 + rate, years[i] + 1);
      }
      return sum;
    }

    // Try Newton-Raphson first.
    var guess = 0.1;
    for (var iter = 0; iter < 60; iter++) {
      if (guess <= -0.9999 || !guess.isFinite) break;
      final f = npv(guess);
      if (f.abs() < 1e-7) return guess;
      final df = dNpv(guess);
      if (!df.isFinite || df.abs() < 1e-12) break;
      final next = guess - f / df;
      if (!next.isFinite) break;
      if ((next - guess).abs() < 1e-9) return next;
      guess = next;
    }

    // Fallback: bracketed bisection on [-0.99, 10.0].
    var lo = -0.99;
    var hi = 10.0;
    var fLo = npv(lo);
    var fHi = npv(hi);
    if (!fLo.isFinite || !fHi.isFinite || fLo * fHi > 0) return null;
    for (var i = 0; i < 100; i++) {
      final mid = (lo + hi) / 2;
      final fMid = npv(mid);
      if (!fMid.isFinite) return null;
      if (fMid.abs() < 1e-7 || (hi - lo) < 1e-9) return mid;
      if (fLo * fMid <= 0) {
        hi = mid;
        fHi = fMid;
      } else {
        lo = mid;
        fLo = fMid;
      }
    }
    return (lo + hi) / 2;
  }
}
