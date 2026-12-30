import 'dart:math' as math;

import '../core/enums.dart';

class RebalanceCategoryAction {
  const RebalanceCategoryAction({
    required this.category,
    required this.currentValue,
    required this.currentPct,
    required this.targetPct,
    required this.suggestedDelta,
    required this.afterValue,
    required this.afterPct,
  });

  final AssetCategory category;
  final double currentValue;
  final double currentPct;
  final double targetPct;

  /// Positive = suggested buy amount; negative = suggested sell amount.
  final double suggestedDelta;
  final double afterValue;
  final double afterPct;
}

class RebalancePlan {
  const RebalancePlan({
    required this.currentTotal,
    required this.newContribution,
    required this.postTotal,
    required this.buyOnly,
    required this.actions,
  });

  final double currentTotal;
  final double newContribution;
  final double postTotal;
  final bool buyOnly;
  final List<RebalanceCategoryAction> actions;

  double get totalBuy => actions
      .where((a) => a.suggestedDelta > 0)
      .fold(0.0, (sum, a) => sum + a.suggestedDelta);

  double get totalSell => actions
      .where((a) => a.suggestedDelta < 0)
      .fold(0.0, (sum, a) => sum + a.suggestedDelta.abs());
}

/// Computes per-category buy/sell amounts to move a portfolio toward
/// [targetPctByCategory] (percentages summing to ~100).
///
/// - When [buyOnly] is `true` ("新增资金只买不卖"), allocates [newContribution]
///   proportionally to underweight category deficits (or by target weight if
///   no category is underweight), never recommending sells.
/// - When [buyOnly] is `false` ("存量再平衡"), recommends exact buys and sells
///   so every category hits its target weight on `currentTotal + newContribution`.
RebalancePlan computeRebalancePlan({
  required Map<AssetCategory, double> currentByCategory,
  required Map<AssetCategory, double> targetPctByCategory,
  double newContribution = 0.0,
  bool buyOnly = true,
}) {
  final contribution =
      (newContribution.isFinite && newContribution > 0) ? newContribution : 0.0;
  final categories = <AssetCategory>{
    for (final e in currentByCategory.entries)
      if (e.value > 0) e.key,
    for (final e in targetPctByCategory.entries)
      if (e.value > 0) e.key,
  };

  final currentTotal = currentByCategory.values
      .where((v) => v.isFinite && v > 0)
      .fold(0.0, (a, b) => a + b);
  final postTotal = currentTotal + contribution;

  final targetSum = targetPctByCategory.values
      .where((v) => v.isFinite && v > 0)
      .fold(0.0, (a, b) => a + b);

  double normTargetPct(AssetCategory c) {
    final raw = targetPctByCategory[c] ?? 0.0;
    if (!raw.isFinite || raw <= 0 || targetSum <= 0) return 0.0;
    return raw / targetSum * 100.0;
  }

  final rawDeficits = <AssetCategory, double>{};
  for (final c in categories) {
    final cur = math.max(0.0, currentByCategory[c] ?? 0.0);
    final targetVal = postTotal * (normTargetPct(c) / 100.0);
    rawDeficits[c] = targetVal - cur;
  }

  final deltas = <AssetCategory, double>{};
  if (!buyOnly) {
    for (final c in categories) {
      deltas[c] = rawDeficits[c] ?? 0.0;
    }
  } else {
    final positiveDeficits = <AssetCategory, double>{
      for (final c in categories)
        if ((rawDeficits[c] ?? 0.0) > 1e-6) c: rawDeficits[c]!,
    };
    final deficitSum = positiveDeficits.values.fold(0.0, (a, b) => a + b);
    if (contribution <= 0) {
      for (final c in categories) {
        deltas[c] = 0.0;
      }
    } else if (deficitSum > 1e-6) {
      for (final c in categories) {
        final d = positiveDeficits[c] ?? 0.0;
        deltas[c] = d > 0 ? contribution * (d / deficitSum) : 0.0;
      }
    } else {
      for (final c in categories) {
        deltas[c] = contribution * (normTargetPct(c) / 100.0);
      }
    }
  }

  final actions = <RebalanceCategoryAction>[
    for (final c in categories)
      () {
        final cur = math.max(0.0, currentByCategory[c] ?? 0.0);
        final delta = deltas[c] ?? 0.0;
        final after = math.max(0.0, cur + delta);
        return RebalanceCategoryAction(
          category: c,
          currentValue: cur,
          currentPct: currentTotal > 0 ? cur / currentTotal * 100.0 : 0.0,
          targetPct: normTargetPct(c),
          suggestedDelta: delta,
          afterValue: after,
          afterPct: postTotal > 0 ? after / postTotal * 100.0 : 0.0,
        );
      }(),
  ]..sort((a, b) => b.suggestedDelta.abs().compareTo(a.suggestedDelta.abs()));

  return RebalancePlan(
    currentTotal: currentTotal,
    newContribution: contribution,
    postTotal: postTotal,
    buyOnly: buyOnly,
    actions: actions,
  );
}
