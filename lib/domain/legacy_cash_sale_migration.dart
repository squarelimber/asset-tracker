import 'dart:collection';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;

import '../core/enums.dart';
import '../core/history_sync.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import 'holding_cost.dart';
import 'legacy_transfer_principal.dart';
import 'product_monthly_earnings.dart';
import 'transaction_identity.dart';

/// Preview of a one-time Scheme-A migration for legacy carried-cost cash flows.
class LegacyCashMigrationPlan {
  const LegacyCashMigrationPlan({
    required this.updatedTransactions,
    required this.updatedHoldings,
    required this.migratedSellCount,
    required this.normalizedBuyCount,
    required this.normalizedOutflowCount,
    required this.affectedCashNames,
    this.appliedAt,
  });

  final List<TransactionRow> updatedTransactions;
  final List<HoldingRow> updatedHoldings;
  final int migratedSellCount;
  final int normalizedBuyCount;
  final int normalizedOutflowCount;
  final List<String> affectedCashNames;
  final DateTime? appliedAt;

  bool get hasChanges =>
      updatedTransactions.isNotEmpty || updatedHoldings.isNotEmpty;

  int get totalFlowCount =>
      migratedSellCount + normalizedBuyCount + normalizedOutflowCount;

  LegacyCashMigrationPlan withAppliedAt(DateTime timestamp) =>
      LegacyCashMigrationPlan(
        updatedTransactions: updatedTransactions,
        updatedHoldings: updatedHoldings,
        migratedSellCount: migratedSellCount,
        normalizedBuyCount: normalizedBuyCount,
        normalizedOutflowCount: normalizedOutflowCount,
        affectedCashNames: affectedCashNames,
        appliedAt: timestamp,
      );
}

/// Migrates pre-v0.14.6 carried-cost cash-credited sells (and downstream
/// pure-cash outflows) to Scheme A:
///
/// 1. Legacy share-holding `sell` rows with `cashTargetId != null` and
///    `externalSellPrincipal == null` are converted to Scheme A
///    (`externalSellPrincipal = soldPrincipal`, `costMovedAmount = amount`,
///    `internalMove = false`), returning realized gain/loss to the sold
///    holding while keeping cash credits 1:1.
/// 2. Downstream outflows from pure cash (`AssetType.cash`) holdings that
///    received a migrated legacy sell — funded buys, redemption-funded buys,
///    expenses, cash withdrawals, and outgoing transfers — whose
///    `costMovedAmount != amount` are normalized to `costMovedAmount = amount`.
///    For funded / redemption buys, the cost delta is propagated forward
///    through the bought share holding's splits, remaining shares, closed-out
///    unit cost, realized sells, and transitive internal redemptions so no
///    profit is double-counted.
/// 3. Transfers FROM yield-bearing cash (`bankDeposit`/`liquidWealth`) INTO
///    pure cash are intentionally left proportional so they stay 100%
///    consistent with [TransactionService._applyTransfer] and
///    [TransactionCorrection].
/// 4. Cash holding `costPrice` is reconciled symmetrically. When a pure cash
///    holding was previously manually aligned (`quantity == costPrice`) while
///    still holding un-migrated incoming transfer gains (e.g. from 余额宝),
///    its reconciled cost preserves those remaining incoming gains so
///    `SmoothHistoryCalculator` reports exact `0.00` monthly P&L.
class LegacyCashSaleMigration {
  const LegacyCashSaleMigration(this._dao);

  final AssetDao _dao;

  Future<LegacyCashMigrationPlan> plan() async {
    final holdings = await _dao.getHoldings();
    final transactions = await _dao.getTransactions();
    final snapshots = await _dao.getSnapshots();
    return computePlan(
      holdings: holdings,
      transactions: transactions,
      snapshots: snapshots,
    );
  }

  /// Pure computation of the migration plan, testable without a database.
  static LegacyCashMigrationPlan computePlan({
    required List<HoldingRow> holdings,
    required List<TransactionRow> transactions,
    List<SnapshotRow> snapshots = const [],
  }) {
    if (holdings.isEmpty || transactions.isEmpty) {
      return const LegacyCashMigrationPlan(
        updatedTransactions: [],
        updatedHoldings: [],
        migratedSellCount: 0,
        normalizedBuyCount: 0,
        normalizedOutflowCount: 0,
        affectedCashNames: [],
      );
    }

    final holdingById = {for (final h in holdings) h.id: h};
    bool isShareHolding(int? id) {
      final h = holdingById[id];
      if (h == null) return false;
      final type = AssetType.fromStorage(h.assetType);
      return !type.isAmountBased && type != AssetType.liability;
    }

    bool isAmountCash(int? id) {
      final h = holdingById[id];
      if (h == null) return false;
      return AssetType.fromStorage(h.assetType).isAmountBased;
    }

    bool isPureCash(int? id) {
      final h = holdingById[id];
      if (h == null) return false;
      return AssetType.fromStorage(h.assetType) == AssetType.cash;
    }

    // Resolve any legacy null costMovedAmount via snapshot solver + replay.
    final resolvedTxns = resolveLegacyTransferPrincipal(snapshots, transactions);
    final resolvedById = {for (final t in resolvedTxns) t.id: t};

    final replayedPrincipalById = <int, double>{};
    final flowsByHoldingId = <int, List<TransactionRow>>{};
    for (final t in resolvedTxns) {
      if (t.holdingId != null) {
        (flowsByHoldingId[t.holdingId!] ??= []).add(t);
      }
    }
    for (final entry in flowsByHoldingId.entries) {
      final h = holdingById[entry.key];
      if (h == null || !isShareHolding(h.id)) continue;
      final events = [...entry.value]..sort(_compareChronological);
      final end = events.last.occurredAt.toLocal();
      const HoldingReplay().replay(
        h,
        events,
        from: end,
        to: end,
        capturedSellPrincipal: replayedPrincipalById,
      );
    }

    final sorted = [...transactions]..sort(_compareChronological);
    final updatedTxns = <int, TransactionRow>{};
    final affectedCashIds = <int>{};
    final migratedPureCashIds = <int>{};

    // Per-cash-holding cost adjustments needed to reflect the migrated rows.
    final sellGainIntoCash = <int, double>{};
    final outflowDiffOutOfCash = <int, double>{};
    final transferDiffIntoCash = <int, double>{};

    // Per-share-holding buy cost deltas to propagate forward.
    final buyExtraByTxnId = <int, double>{};
    final touchedShareHoldings = <int>{};

    var migratedSellCount = 0;
    var normalizedBuyCount = 0;
    var normalizedOutflowCount = 0;

    // 1. Legacy carried-cost cash-credited sells.
    // Pre-check net sell gain for drained non-pure-cash holdings so we never
    // invent positive cost on an already-emptied yield-bearing cash holding.
    final candidateSellsByCash = <int, List<(TransactionRow, double)>>{};
    for (final t in sorted) {
      if (t.type != TransactionType.sell.storageName) continue;
      if (!isShareHolding(t.holdingId) || !isAmountCash(t.cashTargetId)) {
        continue;
      }
      if (t.externalSellPrincipal != null) continue;
      if (!t.costMoved) continue;
      if (!t.amount.isFinite || t.amount < 0) continue;

      final oldPrincipal =
          resolvedById[t.id]?.costMovedAmount ?? replayedPrincipalById[t.id];
      if (oldPrincipal == null ||
          !oldPrincipal.isFinite ||
          oldPrincipal < 0) {
        continue;
      }
      (candidateSellsByCash[t.cashTargetId!] ??= []).add((t, oldPrincipal));
    }

    for (final entry in candidateSellsByCash.entries) {
      final cashId = entry.key;
      final cashHolding = holdingById[cashId]!;
      final totalSellGain = entry.value.fold(
        0.0,
        (sum, pair) => sum + (pair.$1.amount - pair.$2),
      );
      if (!isPureCash(cashId) &&
          cashHolding.quantity <= 1e-6 &&
          effectiveCostOf(cashHolding) + totalSellGain > 1e-6) {
        // Yield-bearing holding was drained (e.g. its carried gain moved into
        // a later buy). Skip rather than creating phantom cost on a zero balance.
        continue;
      }
      for (final (t, oldPrincipal) in entry.value) {
        updatedTxns[t.id] = t.copyWith(
          externalSellPrincipal: Value(oldPrincipal),
          costMovedAmount: Value(t.amount),
          internalMove: false,
          costMoved: true,
        );
        migratedSellCount++;
        affectedCashIds.add(cashId);
        if (isPureCash(cashId)) migratedPureCashIds.add(cashId);
        sellGainIntoCash.update(
          cashId,
          (v) => v + (t.amount - oldPrincipal),
          ifAbsent: () => t.amount - oldPrincipal,
        );
      }
    }

    // 2. Downstream outflows from pure-cash holdings that received migrated
    //    legacy sells (buys, redemptions, expenses, withdrawals, transfers out).
    //    Only pure cash holdings that carried legacy sell gains are normalized,
    //    preserving proportional cost rules on untouched accounts.
    double? effectiveOldMoved(TransactionRow t) =>
        resolvedById[t.id]?.costMovedAmount ?? t.costMovedAmount;

    // 2a. Pure-cash-funded buys.
    for (final t in sorted) {
      if (t.type != TransactionType.buy.storageName) continue;
      if (!isShareHolding(t.holdingId) ||
          !migratedPureCashIds.contains(t.cashSourceId)) {
        continue;
      }
      final oldMoved = effectiveOldMoved(t);
      if (!t.costMoved ||
          oldMoved == null ||
          !oldMoved.isFinite ||
          !t.amount.isFinite ||
          (t.amount - oldMoved).abs() <= 1e-6) {
        continue;
      }

      final diff = t.amount - oldMoved;
      updatedTxns[t.id] = t.copyWith(costMovedAmount: Value(t.amount));
      normalizedBuyCount++;
      final cashId = t.cashSourceId!;
      affectedCashIds.add(cashId);
      outflowDiffOutOfCash.update(
        cashId,
        (v) => v + diff,
        ifAbsent: () => diff,
      );
      buyExtraByTxnId.update(t.id, (v) => v + diff, ifAbsent: () => diff);
      touchedShareHoldings.add(t.holdingId!);
    }

    // 2b. Pure-cash redemption-funded buys.
    final handledRedemptionIds = <int>{};
    for (final t in sorted) {
      if (handledRedemptionIds.contains(t.id)) continue;
      if (!isRedemptionLeg(t) || t.type != TransactionType.sell.storageName) {
        continue;
      }
      if (!migratedPureCashIds.contains(t.holdingId)) continue;
      final oldMoved = effectiveOldMoved(t);
      if (!t.costMoved ||
          oldMoved == null ||
          !oldMoved.isFinite ||
          !t.amount.isFinite ||
          (t.amount - oldMoved).abs() <= 1e-6) {
        continue;
      }
      TransactionRow? buyLeg;
      try {
        buyLeg = redemptionPartner(t, sorted);
      } catch (_) {
        buyLeg = null;
      }
      if (buyLeg == null || !isShareHolding(buyLeg.holdingId)) continue;
      final oldBuyMoved = effectiveOldMoved(buyLeg);
      if (oldBuyMoved == null || (buyLeg.amount - oldBuyMoved).abs() <= 1e-6) {
        continue;
      }

      final diff = t.amount - oldMoved;
      updatedTxns[t.id] = t.copyWith(costMovedAmount: Value(t.amount));
      updatedTxns[buyLeg.id] = buyLeg.copyWith(
        costMovedAmount: Value(buyLeg.amount),
      );
      handledRedemptionIds
        ..add(t.id)
        ..add(buyLeg.id);
      normalizedBuyCount++;
      final cashId = t.holdingId!;
      affectedCashIds.add(cashId);
      outflowDiffOutOfCash.update(
        cashId,
        (v) => v + diff,
        ifAbsent: () => diff,
      );
      buyExtraByTxnId.update(
        buyLeg.id,
        (v) => v + diff,
        ifAbsent: () => diff,
      );
      touchedShareHoldings.add(buyLeg.holdingId!);
    }

    // 2c. Pure-cash expenses, external cash withdrawals, and outgoing transfers
    //     (including liability repayments and transfers to other cash accounts)
    //     whose moved cost diverged from amount due to carried sell gains.
    for (final t in sorted) {
      final type = TransactionType.fromStorage(t.type);
      final isExpense =
          type == TransactionType.expense &&
          migratedPureCashIds.contains(t.cashTargetId);
      final isWithdrawal =
          type == TransactionType.sell &&
          !t.internalMove &&
          t.cashTargetId == null &&
          migratedPureCashIds.contains(t.holdingId);
      final isTransferOut =
          (type == TransactionType.transferIn ||
              type == TransactionType.transferOut) &&
          migratedPureCashIds.contains(t.cashSourceId) &&
          t.cashSourceId != t.cashTargetId;
      if (!isExpense && !isWithdrawal && !isTransferOut) continue;

      final oldMoved = effectiveOldMoved(t);
      if (!t.costMoved ||
          oldMoved == null ||
          !oldMoved.isFinite ||
          !t.amount.isFinite ||
          (t.amount - oldMoved).abs() <= 1e-6) {
        continue;
      }

      final diff = t.amount - oldMoved;
      updatedTxns[t.id] = t.copyWith(costMovedAmount: Value(t.amount));
      normalizedOutflowCount++;
      final sourceId = isExpense
          ? t.cashTargetId!
          : isWithdrawal
          ? t.holdingId!
          : t.cashSourceId!;
      affectedCashIds.add(sourceId);
      outflowDiffOutOfCash.update(
        sourceId,
        (v) => v + diff,
        ifAbsent: () => diff,
      );
      if (isTransferOut && isAmountCash(t.cashTargetId)) {
        final targetId = t.cashTargetId!;
        affectedCashIds.add(targetId);
        transferDiffIntoCash.update(
          targetId,
          (v) => v + diff,
          ifAbsent: () => diff,
        );
      }
    }

    if (updatedTxns.isEmpty) {
      return const LegacyCashMigrationPlan(
        updatedTransactions: [],
        updatedHoldings: [],
        migratedSellCount: 0,
        normalizedBuyCount: 0,
        normalizedOutflowCount: 0,
        affectedCashNames: [],
      );
    }

    // 3. Propagate pure-cash buy cost deltas forward through each affected
    //    share holding's timeline (splits use `ev.amount`, remaining shares'
    //    costPrice, closed-out unit cost, subsequent realized sells'
    //    externalSellPrincipal, and transitive internal redemptions).
    final updatedHoldingsMap = <int, HoldingRow>{};
    final queue = Queue<int>()..addAll(touchedShareHoldings);
    final queued = <int>{...touchedShareHoldings};
    final pendingExtraByHolding = <int, double>{};
    final lastSoldUnitCostByHolding = <int, double>{};
    var guard = 0;
    final maxPasses = math.max(16, holdings.length * 4);

    while (queue.isNotEmpty && guard < maxPasses) {
      guard++;
      final holdingId = queue.removeFirst();
      queued.remove(holdingId);
      final h = holdingById[holdingId];
      if (h == null || !isShareHolding(holdingId)) continue;

      final events = [
        for (final t in sorted)
          if (t.holdingId == holdingId) t,
      ];
      var openingQty = h.quantity;
      for (var i = events.length - 1; i >= 0; i--) {
        final ev = events[i];
        switch (TransactionType.fromStorage(ev.type)) {
          case TransactionType.buy:
            final q = ev.quantity;
            if (q != null && q > 0) openingQty -= q;
          case TransactionType.sell:
            final q = ev.quantity;
            if (q != null && q > 0) openingQty += q;
          case TransactionType.split:
            // Splits store the multiplier ratio in `ev.amount` (quantity is null).
            final r = ev.amount;
            if (r.isFinite && r > 0) openingQty /= r;
          default:
            break;
        }
      }
      var runningQty = math.max(0.0, openingQty);
      var extraCost = 0.0;
      for (final ev in events) {
        switch (TransactionType.fromStorage(ev.type)) {
          case TransactionType.buy:
            final q = ev.quantity;
            if (q != null && q > 0) runningQty += q;
            final extra = buyExtraByTxnId.remove(ev.id);
            if (extra != null) extraCost += extra;
          case TransactionType.split:
            final r = ev.amount;
            if (r.isFinite && r > 0) runningQty *= r;
          case TransactionType.sell:
            final q = ev.quantity;
            if (q != null && q > 0) {
              final frac = runningQty > 1e-9
                  ? (q / runningQty).clamp(0.0, 1.0)
                  : 0.0;
              final soldExtra = extraCost * frac;
              extraCost -= soldExtra;
              runningQty = math.max(0.0, runningQty - q);
              if (soldExtra.abs() > 1e-9) {
                final cur = updatedTxns[ev.id] ?? ev;
                if (isRedemptionLeg(cur)) {
                  // Cascade soldExtra through internal redemption into target holding.
                  TransactionRow? buyLeg;
                  try {
                    buyLeg = redemptionPartner(ev, sorted);
                  } catch (_) {
                    buyLeg = null;
                  }
                  if (buyLeg != null && isShareHolding(buyLeg.holdingId)) {
                    final curBuy = updatedTxns[buyLeg.id] ?? buyLeg;
                    final baseSellMoved =
                        cur.costMovedAmount ??
                        effectiveOldMoved(ev) ??
                        (q * h.costPrice);
                    final nextMoved = math.max(0.0, baseSellMoved + soldExtra);
                    updatedTxns[ev.id] = cur.copyWith(
                      costMovedAmount: Value(nextMoved),
                    );
                    updatedTxns[buyLeg.id] = curBuy.copyWith(
                      costMovedAmount: Value(nextMoved),
                    );
                    lastSoldUnitCostByHolding[holdingId] = nextMoved / q;
                    buyExtraByTxnId.update(
                      buyLeg.id,
                      (v) => v + soldExtra,
                      ifAbsent: () => soldExtra,
                    );
                    final nextHoldingId = buyLeg.holdingId!;
                    if (queued.add(nextHoldingId)) {
                      queue.add(nextHoldingId);
                    }
                  }
                } else if (cur.externalSellPrincipal != null) {
                  final nextPrincipal = math.max(
                    0.0,
                    cur.externalSellPrincipal! + soldExtra,
                  );
                  updatedTxns[ev.id] = cur.copyWith(
                    externalSellPrincipal: Value(nextPrincipal),
                  );
                  lastSoldUnitCostByHolding[holdingId] = nextPrincipal / q;
                }
              }
            }
          default:
            break;
        }
      }
      if (extraCost.abs() > 1e-9) {
        pendingExtraByHolding.update(
          holdingId,
          (v) => v + extraCost,
          ifAbsent: () => extraCost,
        );
      }
    }

    for (final holdingId in {
      ...pendingExtraByHolding.keys,
      ...lastSoldUnitCostByHolding.keys,
    }) {
      final h = holdingById[holdingId]!;
      final extraCost = pendingExtraByHolding[holdingId] ?? 0.0;
      if (h.quantity > 1e-9 && extraCost.abs() > 1e-9) {
        final nextCostPrice = math.max(
          0.0,
          (h.quantity * h.costPrice + extraCost) / h.quantity,
        );
        if ((nextCostPrice - h.costPrice).abs() > 1e-9) {
          updatedHoldingsMap[h.id] = h.copyWith(costPrice: nextCostPrice);
        }
      } else if (h.quantity <= 1e-9) {
        final closedUnitCost = lastSoldUnitCostByHolding[holdingId];
        if (closedUnitCost != null &&
            closedUnitCost.isFinite &&
            (closedUnitCost - h.costPrice).abs() > 1e-9) {
          updatedHoldingsMap[h.id] = h.copyWith(costPrice: closedUnitCost);
        }
      }
    }

    // Build post-migration transaction view to compute remaining un-migrated
    // moved gains (e.g. proportional transfers from 余额宝 into pure cash).
    final postTxns = [for (final t in sorted) updatedTxns[t.id] ?? t];

    // 4. Reconcile cash holdings' costPrice.
    for (final cashId in affectedCashIds) {
      final h = holdingById[cashId];
      if (h == null || !isAmountCash(cashId)) continue;
      final deltaCost =
          (sellGainIntoCash[cashId] ?? 0) +
          (transferDiffIntoCash[cashId] ?? 0) -
          (outflowDiffOutOfCash[cashId] ?? 0);
      if (deltaCost.abs() <= 1e-6) continue;

      final currentCost = effectiveCostOf(h);
      if (isPureCash(cashId) &&
          h.quantity > 0.01 &&
          (h.quantity - currentCost).abs() < 0.01) {
        // Pure cash whose costPrice was already manually aligned to quantity:
        // preserve any remaining un-migrated incoming transfer gains (e.g. from
        // 余额宝/天天宝) so SmoothHistoryCalculator computes exact 0.00 monthly P&L,
        // without re-adding the erased carried sell profit.
        final remainingMovedGain = _remainingMovedGain(h, postTxns);
        final nextCost = math.max(0.0, h.quantity - remainingMovedGain);
        if ((nextCost - h.costPrice).abs() > 1e-6 || !h.costRecorded) {
          updatedHoldingsMap[h.id] = h.copyWith(
            costPrice: nextCost,
            costRecorded: true,
          );
        }
        continue;
      }

      final nextCost = math.max(0.0, currentCost + deltaCost);
      if ((nextCost - h.costPrice).abs() > 1e-6 || !h.costRecorded) {
        updatedHoldingsMap[h.id] = h.copyWith(
          costPrice: nextCost,
          costRecorded: true,
        );
      }
    }

    final affectedCashNames = [
      for (final id in affectedCashIds)
        if (holdingById[id] case final h?) h.name,
    ]..sort();

    return LegacyCashMigrationPlan(
      updatedTransactions: updatedTxns.values.toList()
        ..sort(_compareChronological),
      updatedHoldings: updatedHoldingsMap.values.toList()
        ..sort((a, b) => a.id.compareTo(b.id)),
      migratedSellCount: migratedSellCount,
      normalizedBuyCount: normalizedBuyCount,
      normalizedOutflowCount: normalizedOutflowCount,
      affectedCashNames: affectedCashNames,
    );
  }

  /// Applies the migration atomically inside one SQLite transaction and marks
  /// history for full rebuild. Advances timestamps strictly past any existing
  /// whole-second `updatedAt` so LWW sync never reverts the migration.
  /// Idempotent: a second call is a no-op.
  Future<LegacyCashMigrationPlan> apply({DateTime? now}) async {
    return _dao.transaction(() async {
      final migration = await plan();
      if (!migration.hasChanges) return migration;

      var maxMs = 0;
      for (final row in migration.updatedTransactions) {
        maxMs = math.max(maxMs, row.updatedAt.millisecondsSinceEpoch);
        if (row.ledgerUpdatedAt != null) {
          maxMs = math.max(maxMs, row.ledgerUpdatedAt!.millisecondsSinceEpoch);
        }
      }
      for (final h in migration.updatedHoldings) {
        maxMs = math.max(maxMs, h.updatedAt.millisecondsSinceEpoch);
      }
      final base = now ?? DateTime.now();
      final minNextSecMs = ((maxMs ~/ 1000) + 1) * 1000;
      final rawMs = math.max(base.millisecondsSinceEpoch, minNextSecMs);
      // Truncate to whole seconds matching Drift's SQLite DateTime storage.
      final stamp = DateTime.fromMillisecondsSinceEpoch((rawMs ~/ 1000) * 1000);

      for (final row in migration.updatedTransactions) {
        final stamped = row.copyWith(
          legacySyncKey: Value(row.syncKeyBeforeLedgerEdit),
          ledgerUpdatedAt: Value(stamp),
          updatedAt: stamp,
        );
        await _dao.updateTransaction(stamped, now: stamp);
      }
      for (final h in migration.updatedHoldings) {
        await _dao.updateHolding(h, now: stamp);
      }
      await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
      await _dao.setSetting(historyFullRebuildKey, '1');
      return migration.withAppliedAt(stamp);
    });
  }

  /// Sums remaining carried-in/out gains on [h] after migration (mirrors
  /// `SmoothHistoryCalculator._movedGainOf`).
  static double _remainingMovedGain(
    HoldingRow h,
    List<TransactionRow> postTxns,
  ) {
    var total = 0.0;
    for (final t in postTxns) {
      final type = TransactionType.fromStorage(t.type);
      if (type == TransactionType.dividend && t.cashTargetId == h.id) {
        total += t.amount;
        continue;
      }
      final principal = t.costMovedAmount;
      if (principal == null) continue;
      final gain = t.amount - principal;
      switch (type) {
        case TransactionType.transferIn || TransactionType.transferOut:
          if (!t.costMoved) break;
          if (t.cashSourceId == h.id) total -= gain;
          if (t.cashTargetId == h.id) total += gain;
        case TransactionType.buy:
          if (t.cashSourceId == h.id) total -= gain;
          if (t.internalMove && t.holdingId == h.id) total += gain;
        case TransactionType.sell:
          if (t.cashTargetId == h.id) total += gain;
          if (t.holdingId == h.id) total -= gain;
        case TransactionType.income:
          if (t.cashTargetId == h.id) total += gain;
        case TransactionType.expense:
          if (t.cashTargetId == h.id) total -= gain;
        case TransactionType.calibration:
          if (!t.costMoved) break;
          if (t.cashTargetId == h.id || t.holdingId == h.id) {
            total += (t.quantity ?? 0) - principal;
          }
        default:
          break;
      }
    }
    return total;
  }

  static int _compareChronological(TransactionRow a, TransactionRow b) {
    final byTime = a.occurredAt.compareTo(b.occurredAt);
    return byTime == 0 ? compareTransactionEntryOrder(a, b) : byTime;
  }
}
