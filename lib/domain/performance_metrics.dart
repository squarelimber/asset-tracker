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

  /// Computes TWR, XIRR, drawdown, volatility, and Sharpe ratio from CNY
  /// daily snapshots.
  PerformanceSummary compute(
    List<SnapshotRow> snapshots, {
    double riskFreeRate = 0.02,
    int minAnnualizeDays = defaultMinAnnualizeDays,
  }) {
    final ordered = snapshots
        .where((s) => s.currency.toUpperCase() == 'CNY' && s.totalValue > 0)
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    if (ordered.length < 2) {
      return PerformanceSummary(
        days: ordered.length,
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
          for (final s in ordered) (date: s.date, cumulativeTwr: 0.0),
        ],
      );
    }

    var nav = 1.0;
    final twrSeries = <({String date, double cumulativeTwr})>[
      (date: ordered.first.date, cumulativeTwr: 0.0),
    ];
    final dailyReturns = <double>[];

    // External cash flows for XIRR: initial capital outflow = -V_0,
    // subsequent implied net inflows = -(Δcost), terminal value = +V_last.
    final xirrFlows = <({DateTime date, double cashFlow})>[
      (date: DateTime.parse(ordered.first.date), cashFlow: -ordered.first.totalValue),
    ];

    var peakNav = 1.0;
    var peakDate = ordered.first.date;
    var maxDd = 0.0;
    String? ddStart;
    String? ddEnd;
    int? ddEndIndex;

    for (var i = 1; i < ordered.length; i++) {
      final prev = ordered[i - 1];
      final cur = ordered[i];
      final profitDelta = snapshotAssetProfit(cur) - snapshotAssetProfit(prev);
      final netExternalInflow =
          (cur.totalValue - prev.totalValue) - profitDelta;
      // Modified-Dietz-style opening base: opening value + half of same-day flow
      // when opening value is positive, preventing >100% distortion on large
      // same-day deposits.
      final base = prev.totalValue + (netExternalInflow > 0 ? netExternalInflow : 0);
      final r = (base > 0 && profitDelta.isFinite) ? profitDelta / base : 0.0;
      if (r.isFinite && r > -1) {
        nav *= (1 + r);
        dailyReturns.add(r);
      }
      twrSeries.add((date: cur.date, cumulativeTwr: nav - 1));

      if (netExternalInflow.abs() > 0.01) {
        xirrFlows.add((
          date: DateTime.parse(cur.date),
          cashFlow: -netExternalInflow,
        ));
      }

      if (nav > peakNav) {
        peakNav = nav;
        peakDate = cur.date;
      } else if (peakNav > 0) {
        final dd = (nav - peakNav) / peakNav; // negative or 0
        if (dd < maxDd) {
          maxDd = dd;
          ddStart = peakDate;
          ddEnd = cur.date;
          ddEndIndex = i;
        }
      }
    }

    xirrFlows.add((
      date: DateTime.parse(ordered.last.date),
      cashFlow: ordered.last.totalValue,
    ));

    // Compute recovery days after the maximum drawdown trough if recovered.
    int? recoveryDays;
    if (ddEndIndex != null && ddStart != null) {
      final startIdx = ordered.indexWhere((s) => s.date == ddStart);
      if (startIdx >= 0) {
        final targetNav = 1.0 + twrSeries[startIdx].cumulativeTwr;
        for (var j = ddEndIndex + 1; j < twrSeries.length; j++) {
          if (1.0 + twrSeries[j].cumulativeTwr >= targetNav - 1e-9) {
            recoveryDays = DateTime.parse(twrSeries[j].date)
                .difference(DateTime.parse(ddEnd!))
                .inDays;
            break;
          }
        }
      }
    }

    final spanDays = DateTime.parse(ordered.last.date)
        .difference(DateTime.parse(ordered.first.date))
        .inDays;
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
      annVol = std * sqrt(252);
      if (canAnnualize && annVol > 1e-9) {
        final annReturn = spanDays > 0 && nav > 0
            ? pow(nav, 365.0 / spanDays).toDouble() - 1
            : mean * 252;
        if (annReturn.isFinite) {
          sharpe = (annReturn - riskFreeRate) / annVol;
        }
      }
    }

    return PerformanceSummary(
      days: ordered.length,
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
    final totalDays = sorted.last.date.difference(t0).inDays;
    if (totalDays <= 0) return null;

    final years = [
      for (final f in sorted) f.date.difference(t0).inDays / 365.0,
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
