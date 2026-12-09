import '../core/enums.dart';
import '../data/database.dart';
import 'transaction_identity.dart';

const _qtyEps = 1e-6;
const _costEps = 1e-6;

/// Amount the ledger actually added to [HoldingRow.costPrice] for a buy row.
///
/// Internally funded buys (from a tracked cash holding or a redemption) carry
/// the funding source's proportional principal (`costMovedAmount`) to keep
/// portfolio-wide cost basis conserved.
double _ledgerBuyCost(TransactionRow t) {
  final fundedInternally = t.cashSourceId != null || t.internalMove;
  if (fundedInternally && t.costMovedAmount != null) {
    return t.costMovedAmount!;
  }
  return t.amount;
}

bool _hasTransferredCost(TransactionRow t) =>
    t.type == TransactionType.buy.storageName &&
    (_ledgerBuyCost(t) - t.amount).abs() > _costEps;

/// Derives a share-based holding's single-product trade unit cost (using each
/// buy's actual trade `amount` instead of the funding source's transferred
/// principal `costMovedAmount`).
///
/// The database column [HoldingRow.costPrice] keeps portfolio-level cost
/// conservation intact for overview totals, snapshots, and risk calculations.
/// Holdings without transferred-cost buys (as well as amount-based holdings
/// and liabilities) return [HoldingRow.costPrice] unchanged.
double holdingTradeCostPrice(
  HoldingRow holding,
  Iterable<TransactionRow> transactions,
) {
  final type = AssetType.fromStorage(holding.assetType);
  if (type.isAmountBased || type == AssetType.liability) {
    return holding.costPrice;
  }

  final events = transactions
      .where((t) {
        if (t.holdingId != holding.id) return false;
        final txType = TransactionType.fromStorage(t.type);
        return txType == TransactionType.buy ||
            txType == TransactionType.sell ||
            txType == TransactionType.dividend ||
            txType == TransactionType.split;
      })
      .toList()
    ..sort(compareTransactionEntryOrder);

  if (!events.any(_hasTransferredCost)) {
    return holding.costPrice;
  }

  // Walk backwards in entry order to recover the start of the current position
  // cycle (either qty == 0 when the full history is recorded, or the opening
  // balance that existed before the earliest recorded transaction).
  var qty = holding.quantity;
  var unitCost = holding.costPrice;
  var totalCost = qty * unitCost;
  var startIndex = events.length;
  var sawClampedDividend = false;

  for (var i = events.length - 1; i >= 0; i--) {
    final t = events[i];
    final txType = TransactionType.fromStorage(t.type);
    if (txType == TransactionType.buy) {
      final q = t.quantity;
      if (q == null ||
          !q.isFinite ||
          q <= 0 ||
          !t.amount.isFinite ||
          t.amount < 0) {
        return holding.costPrice;
      }
      final prevQty = qty - q;
      if (prevQty < -_qtyEps) return holding.costPrice;
      startIndex = i;
      if (prevQty <= _qtyEps) {
        qty = 0;
        unitCost = 0;
        totalCost = 0;
        break;
      }
      final prevTotalCost = totalCost - _ledgerBuyCost(t);
      if (prevTotalCost < -1e-2) return holding.costPrice;
      qty = prevQty;
      totalCost = prevTotalCost < 0 ? 0.0 : prevTotalCost;
      unitCost = totalCost / qty;
    } else if (txType == TransactionType.sell) {
      final q = t.quantity;
      if (q == null || !q.isFinite || q <= 0) return holding.costPrice;
      startIndex = i;
      qty += q;
      totalCost = qty * unitCost;
    } else if (txType == TransactionType.split) {
      final ratio = t.amount;
      if (!ratio.isFinite || ratio <= 0) return holding.costPrice;
      startIndex = i;
      qty /= ratio;
      unitCost *= ratio;
      totalCost = qty * unitCost;
    } else if (txType == TransactionType.dividend) {
      if (!t.amount.isFinite || t.amount < 0) return holding.costPrice;
      startIndex = i;
      if (qty > _qtyEps) {
        if (unitCost <= _costEps && t.amount > _costEps) {
          // A cash dividend that clamped unitCost to 0 loses the pre-clamp
          // residual; if there is an unrecorded opening balance, we cannot
          // recover its exact original unit cost without fabricating cost.
          sawClampedDividend = true;
        }
        unitCost += t.amount / qty;
        totalCost = qty * unitCost;
      }
    }
  }

  if (startIndex >= events.length) return holding.costPrice;
  if (qty > _qtyEps && sawClampedDividend) return holding.costPrice;
  final cycle = events.sublist(startIndex);
  if (!cycle.any(_hasTransferredCost)) return holding.costPrice;

  // Replay the current cycle forward using each buy's actual trade amount.
  var replayQty = qty;
  var replayUnitCost = unitCost;
  for (final t in cycle) {
    final txType = TransactionType.fromStorage(t.type);
    if (txType == TransactionType.buy) {
      final q = t.quantity!;
      final nextQty = replayQty + q;
      if (nextQty <= _qtyEps) return holding.costPrice;
      replayUnitCost = (replayQty * replayUnitCost + t.amount) / nextQty;
      replayQty = nextQty;
    } else if (txType == TransactionType.sell) {
      final q = t.quantity!;
      replayQty = (replayQty - q).clamp(0.0, double.infinity);
    } else if (txType == TransactionType.split) {
      final ratio = t.amount;
      replayQty *= ratio;
      replayUnitCost /= ratio;
    } else if (txType == TransactionType.dividend) {
      if (replayQty > _qtyEps) {
        replayUnitCost = (replayUnitCost - t.amount / replayQty).clamp(
          0.0,
          double.infinity,
        );
      }
    }
  }

  if (!replayUnitCost.isFinite || replayUnitCost < 0) {
    return holding.costPrice;
  }
  return replayUnitCost;
}

/// Computes single-product trade unit costs for all holdings in one pass.
Map<int, double> tradeCostPricesByHolding(
  Iterable<HoldingRow> holdings,
  Iterable<TransactionRow> transactions,
) {
  final byHolding = <int, List<TransactionRow>>{};
  for (final t in transactions) {
    final id = t.holdingId;
    if (id != null) {
      (byHolding[id] ??= []).add(t);
    }
  }
  return {
    for (final h in holdings)
      h.id: holdingTradeCostPrice(h, byHolding[h.id] ?? const []),
  };
}

/// True when the single-product trade unit cost visibly differs from the
/// portfolio-conserved ledger cost basis.
bool hasTransferredCostGap(HoldingRow holding, double tradeCostPrice) =>
    (tradeCostPrice - holding.costPrice).abs() > 1e-4;
