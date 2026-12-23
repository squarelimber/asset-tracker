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

enum _OutflowKind { fundedBuy, redemptionBuy, expense, withdrawal, transferOut }

class _CandidateOutflow {
  const _CandidateOutflow({
    required this.kind,
    required this.sourceCashId,
    required this.txn,
    required this.oldMoved,
    required this.rawDiff,
    this.partnerBuyLeg,
    this.targetHoldingId,
  });

  final _OutflowKind kind;
  final int sourceCashId;
  final TransactionRow txn;
  final double oldMoved;
  final double rawDiff;
  final TransactionRow? partnerBuyLeg;
  final int? targetHoldingId;
}

/// Migrates pre-v0.14.6 carried-cost cash-credited sells (and downstream
/// pure-cash outflows) to Scheme A:
///
/// 1. Legacy share-holding `sell` rows with `cashTargetId != null` and
///    `externalSellPrincipal == null` are converted to Scheme A
///    (`externalSellPrincipal = soldPrincipal`, `costMovedAmount = amount`,
///    `internalMove = false`), returning realized gain/loss to the sold
///    holding while keeping cash credits 1:1. Yield-bearing cash holdings that
///    were drained or already propagated carried gain into later proportional
///    outflows are skipped safely to avoid double-counting.
/// 2. Downstream outflows from pure cash (`AssetType.cash`) holdings that
///    received a migrated legacy sell — occurring on/after the first migrated
///    sell — are normalized up to the carried sell-gain budget (preserving any
///    co-existing non-sell carried gains such as incoming 余额宝 transfers).
///    For funded / redemption buys, the cost delta is propagated forward
///    through the bought share holding's splits, remaining shares, final
///    closed-out unit cost, realized sells, and transitive internal redemptions.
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
    final resolvedSorted = [...resolvedTxns]..sort(_compareChronological);
    double? effectiveOldMoved(TransactionRow t) =>
        resolvedById[t.id]?.costMovedAmount ?? t.costMovedAmount;

    // 1. Collect candidate legacy carried-cost cash-credited sells per cash holding.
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

    // Helper: check if a non-pure-cash holding had any subsequent proportional
    // outflow (buy/redemption/expense/withdrawal/transferOut) after [since].
    bool hasSubsequentProportionalOutflow(int cashId, DateTime since) {
      for (final t in sorted) {
        if (t.occurredAt.isBefore(since)) continue;
        final type = TransactionType.fromStorage(t.type);
        final leavesCash =
            (type == TransactionType.buy && t.cashSourceId == cashId) ||
            (isRedemptionLeg(t) &&
                type == TransactionType.sell &&
                t.holdingId == cashId) ||
            (type == TransactionType.expense && t.cashTargetId == cashId) ||
            (type == TransactionType.sell &&
                !t.internalMove &&
                t.cashTargetId == null &&
                t.holdingId == cashId) ||
            ((type == TransactionType.transferIn ||
                    type == TransactionType.transferOut) &&
                t.cashSourceId == cashId &&
                t.cashTargetId != cashId);
        if (!leavesCash) continue;
        final oldMoved = effectiveOldMoved(t);
        if (t.costMoved &&
            oldMoved != null &&
            oldMoved.isFinite &&
            (t.amount - oldMoved).abs() > 1e-6) {
          return true;
        }
      }
      return false;
    }

    // Pre-compute which non-pure cash holdings will actually have their sells
    // migrated in Step 1, so Step 2 can check whether a downstream share
    // holding's legacy sells can cleanly absorb propagated cost deltas.
    final willMigrateCashIds = <int>{};
    for (final entry in candidateSellsByCash.entries) {
      final cid = entry.key;
      final ch = holdingById[cid]!;
      if (isPureCash(cid)) {
        willMigrateCashIds.add(cid);
        continue;
      }
      final firstAt = entry.value.first.$1.occurredAt;
      final gain = entry.value.fold(
        0.0,
        (sum, pair) => sum + (pair.$1.amount - pair.$2),
      );
      if (ch.quantity > 1e-6 &&
          !(gain.abs() > 1e-6 && hasSubsequentProportionalOutflow(cid, firstAt)) &&
          effectiveCostOf(ch) + gain >= -1e-6) {
        willMigrateCashIds.add(cid);
      }
    }

    bool canTargetCashReceiveDelta(int? targetId, DateTime at, double delta) {
      if (!isAmountCash(targetId)) return true;
      final th = holdingById[targetId!];
      if (th == null || th.quantity <= 1e-6) return false;
      if (hasSubsequentProportionalOutflow(targetId, at)) return false;
      if (effectiveCostOf(th) + delta < -1e-6) return false;
      return true;
    }

    bool hasUnpropagatableSell(
      int shareHoldingId,
      DateTime fromTime,
      double delta, [
      Set<int>? visited,
    ]) {
      final seen = visited ?? <int>{};
      if (!seen.add(shareHoldingId)) return false;
      for (final t in sorted) {
        if (t.holdingId != shareHoldingId) continue;
        if (t.occurredAt.isBefore(fromTime)) continue;
        if (TransactionType.fromStorage(t.type) != TransactionType.sell) {
          continue;
        }
        if ((t.quantity ?? 0) <= 0) continue;
        if (isRedemptionLeg(t)) {
          TransactionRow? buyLeg;
          try {
            buyLeg = redemptionPartner(t, sorted);
          } catch (_) {
            buyLeg = null;
          }
          if (buyLeg == null) return true;
          if (isShareHolding(buyLeg.holdingId)) {
            if (hasUnpropagatableSell(
              buyLeg.holdingId!,
              buyLeg.occurredAt,
              delta,
              seen,
            )) {
              return true;
            }
          } else if (isAmountCash(buyLeg.holdingId)) {
            if (!canTargetCashReceiveDelta(
              buyLeg.holdingId,
              buyLeg.occurredAt,
              delta,
            )) {
              return true;
            }
          } else {
            return true;
          }
        } else if (t.cashTargetId != null &&
            t.externalSellPrincipal == null &&
            t.costMoved &&
            !willMigrateCashIds.contains(t.cashTargetId)) {
          // Legacy carried-cost sell into a cash holding that Step 1 skipped:
          // only propagatable if that target cash can safely absorb the delta.
          if (!canTargetCashReceiveDelta(t.cashTargetId, t.occurredAt, delta)) {
            return true;
          }
        }
      }
      return false;
    }

    // Helper: collect candidate downstream outflows from pure cash [cashId]
    // occurring on/after [firstSellAt].
    List<_CandidateOutflow> collectPureCashOutflows(
      int cashId,
      DateTime firstSellAt,
    ) {
      final out = <_CandidateOutflow>[];
      final handledRedemptionIds = <int>{};
      for (final t in sorted) {
        if (t.occurredAt.isBefore(firstSellAt)) continue;
        final type = TransactionType.fromStorage(t.type);
        final oldMoved = effectiveOldMoved(t);
        if (!t.costMoved ||
            oldMoved == null ||
            !oldMoved.isFinite ||
            !t.amount.isFinite ||
            (t.amount - oldMoved).abs() <= 1e-6) {
          continue;
        }
        final diff = t.amount - oldMoved;

        if (type == TransactionType.buy &&
            isShareHolding(t.holdingId) &&
            t.cashSourceId == cashId) {
          if (hasUnpropagatableSell(t.holdingId!, t.occurredAt, diff)) continue;
          out.add(
            _CandidateOutflow(
              kind: _OutflowKind.fundedBuy,
              sourceCashId: cashId,
              txn: t,
              oldMoved: oldMoved,
              rawDiff: diff,
              targetHoldingId: t.holdingId,
            ),
          );
        } else if (!handledRedemptionIds.contains(t.id) &&
            isRedemptionLeg(t) &&
            type == TransactionType.sell &&
            t.holdingId == cashId) {
          TransactionRow? buyLeg;
          try {
            buyLeg = redemptionPartner(t, sorted);
          } catch (_) {
            buyLeg = null;
          }
          if (buyLeg == null || !isShareHolding(buyLeg.holdingId)) continue;
          final oldBuyMoved = effectiveOldMoved(buyLeg);
          if (oldBuyMoved == null ||
              (buyLeg.amount - oldBuyMoved).abs() <= 1e-6) {
            continue;
          }
          if (hasUnpropagatableSell(buyLeg.holdingId!, buyLeg.occurredAt, diff)) {
            continue;
          }
          handledRedemptionIds
            ..add(t.id)
            ..add(buyLeg.id);
          out.add(
            _CandidateOutflow(
              kind: _OutflowKind.redemptionBuy,
              sourceCashId: cashId,
              txn: t,
              oldMoved: oldMoved,
              rawDiff: diff,
              partnerBuyLeg: buyLeg,
              targetHoldingId: buyLeg.holdingId,
            ),
          );
        } else if (type == TransactionType.expense &&
            t.cashTargetId == cashId) {
          out.add(
            _CandidateOutflow(
              kind: _OutflowKind.expense,
              sourceCashId: cashId,
              txn: t,
              oldMoved: oldMoved,
              rawDiff: diff,
            ),
          );
        } else if (type == TransactionType.sell &&
            !t.internalMove &&
            t.cashTargetId == null &&
            t.holdingId == cashId) {
          out.add(
            _CandidateOutflow(
              kind: _OutflowKind.withdrawal,
              sourceCashId: cashId,
              txn: t,
              oldMoved: oldMoved,
              rawDiff: diff,
            ),
          );
        } else if ((type == TransactionType.transferIn ||
                type == TransactionType.transferOut) &&
            t.cashSourceId == cashId &&
            t.cashTargetId != cashId) {
          if (isAmountCash(t.cashTargetId) &&
              !canTargetCashReceiveDelta(t.cashTargetId, t.occurredAt, diff)) {
            continue;
          }
          out.add(
            _CandidateOutflow(
              kind: _OutflowKind.transferOut,
              sourceCashId: cashId,
              txn: t,
              oldMoved: oldMoved,
              rawDiff: diff,
              targetHoldingId: t.cashTargetId,
            ),
          );
        }
      }
      return out;
    }

    final updatedTxns = <int, TransactionRow>{};
    final affectedCashIds = <int>{};
    final sellGainIntoCash = <int, double>{};
    final outflowDiffOutOfCash = <int, double>{};
    final transferDiffIntoCash = <int, double>{};
    final buyExtraByTxnId = <int, double>{};
    final touchedShareHoldings = <int>{};

    var migratedSellCount = 0;
    var normalizedBuyCount = 0;
    var normalizedOutflowCount = 0;

    // Evaluate each cash holding cleanly before committing its sells & outflows.
    for (final entry in candidateSellsByCash.entries) {
      final cashId = entry.key;
      final cashHolding = holdingById[cashId]!;
      final sells = entry.value;
      final firstSellAt = sells.first.$1.occurredAt;
      final totalSellGain = sells.fold(
        0.0,
        (sum, pair) => sum + (pair.$1.amount - pair.$2),
      );

      if (!isPureCash(cashId)) {
        // Non-pure cash (余额宝/朝朝宝/天天宝): never migrate if drained (whether
        // profit or loss) or if later proportional outflows already carried
        // the sell gain/loss out into another holding.
        if (cashHolding.quantity <= 1e-6) continue;
        if (totalSellGain.abs() > 1e-6 &&
            hasSubsequentProportionalOutflow(cashId, firstSellAt)) {
          continue;
        }
        if (effectiveCostOf(cashHolding) + totalSellGain < -1e-6) continue;

        for (final (t, oldPrincipal) in sells) {
          updatedTxns[t.id] = t.copyWith(
            externalSellPrincipal: Value(oldPrincipal),
            costMovedAmount: Value(t.amount),
            internalMove: false,
            costMoved: true,
          );
          migratedSellCount++;
          affectedCashIds.add(cashId);
          sellGainIntoCash.update(
            cashId,
            (v) => v + (t.amount - oldPrincipal),
            ifAbsent: () => t.amount - oldPrincipal,
          );
        }
        continue;
      }

      // Pure cash (`AssetType.cash`): collect downstream outflows occurring
      // on/after the first legacy sell and budget-cap them to `totalSellGain`
      // so co-existing non-sell carried gains (e.g. incoming 余额宝 transfers)
      // are never destroyed.
      final outflows = collectPureCashOutflows(cashId, firstSellAt);
      final totalRawOutflowDiff = outflows.fold(
        0.0,
        (sum, o) => sum + o.rawDiff,
      );

      // Compute scaling factor for outflow normalization:
      // - If outflows match the sign of totalSellGain and exceed it in
      //   magnitude, cap total normalization to totalSellGain (leaving
      //   co-existing non-sell carried gain untouched on the outflows).
      // - If totalSellGain is ~0 or opposite sign to outflows, don't rewrite
      //   outflows (their divergence came from non-sell gains).
      var scale = 0.0;
      if (outflows.isNotEmpty &&
          totalRawOutflowDiff.abs() > 1e-6 &&
          totalSellGain.abs() > 1e-6 &&
          totalRawOutflowDiff.sign == totalSellGain.sign) {
        scale = totalRawOutflowDiff.abs() > totalSellGain.abs() + 1e-6
            ? (totalSellGain / totalRawOutflowDiff).clamp(0.0, 1.0)
            : 1.0;
      }
      final plannedOutflowDiff = totalRawOutflowDiff * scale;
      final netCashDelta = totalSellGain - plannedOutflowDiff;

      // Guard drained pure cash (e.g. drained via costMoved==false transfer or
      // calibration) against inventing positive cost on a zero balance.
      if (cashHolding.quantity <= 1e-6 &&
          (effectiveCostOf(cashHolding) + netCashDelta).abs() > 1e-6) {
        continue;
      }

      for (final (t, oldPrincipal) in sells) {
        updatedTxns[t.id] = t.copyWith(
          externalSellPrincipal: Value(oldPrincipal),
          costMovedAmount: Value(t.amount),
          internalMove: false,
          costMoved: true,
        );
        migratedSellCount++;
        affectedCashIds.add(cashId);
        sellGainIntoCash.update(
          cashId,
          (v) => v + (t.amount - oldPrincipal),
          ifAbsent: () => t.amount - oldPrincipal,
        );
      }

      if (scale > 1e-9) {
        for (final o in outflows) {
          final appliedDiff = o.rawDiff * scale;
          if (appliedDiff.abs() <= 1e-6) continue;
          final nextMoved = (scale >= 1.0 - 1e-9)
              ? o.txn.amount
              : math.max(0.0, o.oldMoved + appliedDiff);

          switch (o.kind) {
            case _OutflowKind.fundedBuy:
              updatedTxns[o.txn.id] = o.txn.copyWith(
                costMovedAmount: Value(nextMoved),
              );
              normalizedBuyCount++;
              affectedCashIds.add(cashId);
              outflowDiffOutOfCash.update(
                cashId,
                (v) => v + appliedDiff,
                ifAbsent: () => appliedDiff,
              );
              buyExtraByTxnId.update(
                o.txn.id,
                (v) => v + appliedDiff,
                ifAbsent: () => appliedDiff,
              );
              touchedShareHoldings.add(o.targetHoldingId!);
            case _OutflowKind.redemptionBuy:
              final buyLeg = o.partnerBuyLeg!;
              final buyNextMoved = (scale >= 1.0 - 1e-9)
                  ? buyLeg.amount
                  : math.max(
                      0.0,
                      (effectiveOldMoved(buyLeg) ?? buyLeg.amount) +
                          appliedDiff,
                    );
              updatedTxns[o.txn.id] = o.txn.copyWith(
                costMovedAmount: Value(nextMoved),
              );
              updatedTxns[buyLeg.id] = buyLeg.copyWith(
                costMovedAmount: Value(buyNextMoved),
              );
              normalizedBuyCount++;
              affectedCashIds.add(cashId);
              outflowDiffOutOfCash.update(
                cashId,
                (v) => v + appliedDiff,
                ifAbsent: () => appliedDiff,
              );
              buyExtraByTxnId.update(
                buyLeg.id,
                (v) => v + appliedDiff,
                ifAbsent: () => appliedDiff,
              );
              touchedShareHoldings.add(o.targetHoldingId!);
            case _OutflowKind.expense || _OutflowKind.withdrawal:
              updatedTxns[o.txn.id] = o.txn.copyWith(
                costMovedAmount: Value(nextMoved),
              );
              normalizedOutflowCount++;
              affectedCashIds.add(cashId);
              outflowDiffOutOfCash.update(
                cashId,
                (v) => v + appliedDiff,
                ifAbsent: () => appliedDiff,
              );
            case _OutflowKind.transferOut:
              updatedTxns[o.txn.id] = o.txn.copyWith(
                costMovedAmount: Value(nextMoved),
              );
              normalizedOutflowCount++;
              affectedCashIds.add(cashId);
              outflowDiffOutOfCash.update(
                cashId,
                (v) => v + appliedDiff,
                ifAbsent: () => appliedDiff,
              );
              if (isAmountCash(o.targetHoldingId)) {
                final targetId = o.targetHoldingId!;
                affectedCashIds.add(targetId);
                transferDiffIntoCash.update(
                  targetId,
                  (v) => v + appliedDiff,
                  ifAbsent: () => appliedDiff,
                );
              }
          }
        }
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
    //    costPrice, final closed-out unit cost, realized sells'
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
      int? lastSellEventId;
      for (final ev in events) {
        if (TransactionType.fromStorage(ev.type) == TransactionType.sell &&
            (ev.quantity ?? 0) > 0) {
          lastSellEventId = ev.id;
        }
      }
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
                        replayedPrincipalById[ev.id] ??
                        (q * h.costPrice);
                    final nextMoved = math.max(0.0, baseSellMoved + soldExtra);
                    updatedTxns[ev.id] = cur.copyWith(
                      costMovedAmount: Value(nextMoved),
                    );
                    updatedTxns[buyLeg.id] = curBuy.copyWith(
                      costMovedAmount: Value(nextMoved),
                    );
                    if (ev.id == lastSellEventId) {
                      lastSoldUnitCostByHolding[holdingId] = nextMoved / q;
                    }
                    buyExtraByTxnId.update(
                      buyLeg.id,
                      (v) => v + soldExtra,
                      ifAbsent: () => soldExtra,
                    );
                    final nextHoldingId = buyLeg.holdingId!;
                    if (queued.add(nextHoldingId)) {
                      queue.add(nextHoldingId);
                    }
                  } else if (buyLeg != null && isAmountCash(buyLeg.holdingId)) {
                    final curBuy = updatedTxns[buyLeg.id] ?? buyLeg;
                    final baseSellMoved =
                        cur.costMovedAmount ??
                        effectiveOldMoved(ev) ??
                        replayedPrincipalById[ev.id] ??
                        (q * h.costPrice);
                    final nextMoved = math.max(0.0, baseSellMoved + soldExtra);
                    updatedTxns[ev.id] = cur.copyWith(
                      costMovedAmount: Value(nextMoved),
                    );
                    updatedTxns[buyLeg.id] = curBuy.copyWith(
                      costMovedAmount: Value(nextMoved),
                    );
                    if (ev.id == lastSellEventId) {
                      lastSoldUnitCostByHolding[holdingId] = nextMoved / q;
                    }
                    final targetCashId = buyLeg.holdingId!;
                    affectedCashIds.add(targetCashId);
                    transferDiffIntoCash.update(
                      targetCashId,
                      (v) => v + soldExtra,
                      ifAbsent: () => soldExtra,
                    );
                  }
                } else if (cur.externalSellPrincipal != null ||
                    isExternalSale(cur)) {
                  final basePrincipal =
                      cur.externalSellPrincipal ??
                      replayedPrincipalById[ev.id] ??
                      (q * h.costPrice);
                  final nextPrincipal = math.max(0.0, basePrincipal + soldExtra);
                  updatedTxns[ev.id] = cur.copyWith(
                    externalSellPrincipal: Value(nextPrincipal),
                  );
                  if (ev.id == lastSellEventId) {
                    lastSoldUnitCostByHolding[holdingId] = nextPrincipal / q;
                  }
                } else if (cur.cashTargetId != null &&
                    cur.costMoved &&
                    isAmountCash(cur.cashTargetId)) {
                  final baseMoved =
                      cur.costMovedAmount ??
                      effectiveOldMoved(ev) ??
                      replayedPrincipalById[ev.id] ??
                      (q * h.costPrice);
                  final nextMoved = math.max(0.0, baseMoved + soldExtra);
                  updatedTxns[ev.id] = cur.copyWith(
                    costMovedAmount: Value(nextMoved),
                  );
                  if (ev.id == lastSellEventId) {
                    lastSoldUnitCostByHolding[holdingId] = nextMoved / q;
                  }
                  final targetCashId = cur.cashTargetId!;
                  affectedCashIds.add(targetCashId);
                  transferDiffIntoCash.update(
                    targetCashId,
                    (v) => v + soldExtra,
                    ifAbsent: () => soldExtra,
                  );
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

    // Build post-migration transaction view from `resolvedSorted` so
    // `_remainingMovedGain` sees snapshot-recovered legacy costMovedAmount,
    // matching `SmoothHistoryCalculator._movedGainOf`.
    final postTxns = [for (final t in resolvedSorted) updatedTxns[t.id] ?? t];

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
        // 余额宝/天天宝) so SmoothHistoryCalculator computes exact 0.00 monthly P&L.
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

      // Never write positive cost onto a drained cash holding.
      if (h.quantity <= 1e-6 && deltaCost > 1e-6) continue;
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
