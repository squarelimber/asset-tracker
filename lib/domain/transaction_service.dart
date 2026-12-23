import 'package:drift/drift.dart';

import '../core/enums.dart';
import '../core/formats.dart';
import '../core/history_sync.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import 'balance_calibration.dart';
import 'holding_cost.dart';
import 'holding_valuation.dart';
import 'legacy_transfer_principal.dart';
import 'transaction_identity.dart';

export 'balance_calibration.dart';

part 'transaction_correction.dart';
part 'transaction_merge.dart';

/// Outcome of a transaction record/remove operation.
class TransactionResult {
  const TransactionResult({required this.ok, this.message, this.movedCost = 0});

  final bool ok;
  final String? message;

  /// Invested amount this flow actually moved, when that is meaningful to
  /// the caller. Redemption flows report the cost that left the source (so
  /// a new holding funded by the redemption can carry it as its cost
  /// basis); everything else reports 0.
  final double movedCost;

  static const success = TransactionResult(ok: true);
  static TransactionResult okWith(double movedCost, {String? message}) =>
      TransactionResult(ok: true, message: message, movedCost: movedCost);
  static TransactionResult fail(String message) =>
      TransactionResult(ok: false, message: message);
}

/// Orchestrates transaction records and their effect on holdings.
///
  /// Linkage rules:
  /// - buy:     share holding quantity +q, moving-average cost;
  ///            optional cash source holding -amount, invested moves with it
  ///            so the cash return rate stays undistorted (the money leaves
  ///            the cash pool and enters the security's cost basis).
  /// - sell:    share holding quantity -q (must not go negative); cost
  ///            unchanged; optional cash target holding +amount (invested
  ///            moves with it, mirror of buy).
/// - transfer: source and target are cash/liability holdings; source -amount,
///            target +amount (repaying a liability = transfer to it). The
///            invested amount moves **proportionally** with the money and by
///            the same absolute number on both legs, so a transfer never
///            changes the portfolio's total cost (see [movedCostOf]).
  /// - dividend: cash holding +amount (invested untouched -> counts as gain).
  /// - income:   cash +amount AND invested +amount (capital entering, excluded
  ///            from investment P/L).
  /// - expense:  cash -amount AND invested -amount (consumption).
///
/// Removing a transaction reverses the linkage. Removing a `buy` requires
/// that no later transaction exists for the same share holding (moving
/// average can only be reversed in chronological order).
class TransactionService {
  TransactionService(this._dao);

  final AssetDao _dao;

  // ---------------------------------------------------------------------------
  // Record
  // ---------------------------------------------------------------------------

  Future<TransactionResult> record({
    required int accountId,
    int? holdingId,
    required TransactionType type,
    double? quantity,
    double? price,
    required double amount,
    String currency = 'CNY',
    DateTime? occurredAt,
    int? cashSourceId,
    int? cashTargetId,
    String? note,
  }) async {
    try {
      _validateNumbers(amount: amount, quantity: quantity, price: price);
      // The invested amount the cash leg actually moved. Persisted so the
      // history replay can undo this exact number: it is a *proportional*
      // share of the principal, so re-deriving it from `amount` at replay
      // time back-computes a wrong principal for every day before the flow.
      double movedCost = 0;
      await _dao.transaction(() async {
        if (occurredAt != null) {
          await _validateHoldingDates(occurredAt, [holdingId, cashSourceId, cashTargetId]);
        }
        movedCost = await _applyFlow(
          type: type,
          holdingId: holdingId,
          quantity: quantity,
          amount: amount,
          cashSourceId: cashSourceId,
          cashTargetId: cashTargetId,
        );
        final isSell = type == TransactionType.sell;
        final externalPrincipal = isSell ? movedCost : null;
        if (isSell) {
          movedCost = cashTargetId != null ? amount : 0;
        }

        await _dao.createTransaction(TransactionsCompanion.insert(
          accountId: accountId,
          holdingId: holdingId == null ? const Value.absent() : Value(holdingId),
          cashSourceId: cashSourceId == null ? const Value.absent() : Value(cashSourceId),
          cashTargetId: cashTargetId == null ? const Value.absent() : Value(cashTargetId),
          type: type.storageName,
          quantity: quantity == null ? const Value.absent() : Value(quantity),
          price: price == null ? const Value.absent() : Value(price),
          amount: amount,
          currency: Value(currency),
          occurredAt: occurredAt ?? DateTime.now(),
          note: note == null || note.isEmpty ? const Value.absent() : Value(note),
          costMovedAmount: Value(movedCost),
          externalSellPrincipal: Value(externalPrincipal),
          // Scheme A: sales credited to cash move cash balance & principal 1:1
          // and realize profit directly on the sold holding via
          // externalSellPrincipal, so internalMove stays false.
          internalMove: const Value(false),
        ));
      });
      return TransactionResult.okWith(movedCost);
    } catch (e) {
      return TransactionResult.fail(_failMessage(e));
    }
  }

  /// Records a **backdated** transaction.
  ///
  /// Backdated entries fill in history that was never recorded (e.g. a buy
  /// made before the app grew a funding-source flow). They apply the same
  /// balance/quantity effects as an ordinary record on the *current*
  /// holdings — a backdated buy debits the funding cash holding, a sell
  /// credits its proceeds — so every account always shows its true current
  /// balance, and the history replay (backfill) re-derives each historical
  /// day from the flows. The balance checks therefore use the current state
  /// (an amount-based source must actually have the money); an account that
  /// is drained today cannot fund a past buy, and the history will show the
  /// account going negative in between.
  ///
  /// Validates the same shape constraints as [record].
  Future<TransactionResult> recordHistorical({
    required int accountId,
    int? holdingId,
    required TransactionType type,
    double? quantity,
    double? price,
    required double amount,
    String currency = 'CNY',
    required DateTime occurredAt,
    int? cashSourceId,
    int? cashTargetId,
    String? note,
  }) async {
    try {
      if (occurredAt.isAfter(DateTime.now())) {
        throw ArgumentError('发生日期不能晚于今天');
      }
      _validateNumbers(amount: amount, quantity: quantity, price: price);
      if ((type == TransactionType.buy || type == TransactionType.sell) &&
          (quantity == null || quantity <= 0)) {
        throw ArgumentError('数量必须大于 0');
      }
      // Apply the same balance/quantity effects as an ordinary record so the
      // current holdings stay in sync with the flows (no manual editing /
      // rebuild to "fix" the balance afterwards).
      double movedCost = 0;
      await _dao.transaction(() async {
        await _validateHoldingDates(occurredAt, [holdingId, cashSourceId, cashTargetId]);
        movedCost = await _applyFlow(
          type: type,
          holdingId: holdingId,
          quantity: quantity,
          amount: amount,
          cashSourceId: cashSourceId,
          cashTargetId: cashTargetId,
        );
        final isSell = type == TransactionType.sell;
        final externalPrincipal = isSell ? movedCost : null;
        if (isSell) {
          movedCost = cashTargetId != null ? amount : 0;
        }

        await _dao.createTransaction(TransactionsCompanion.insert(
          accountId: accountId,
          holdingId: holdingId == null ? const Value.absent() : Value(holdingId),
          cashSourceId:
              cashSourceId == null ? const Value.absent() : Value(cashSourceId),
          cashTargetId:
              cashTargetId == null ? const Value.absent() : Value(cashTargetId),
          type: type.storageName,
          quantity: quantity == null ? const Value.absent() : Value(quantity),
          price: price == null ? const Value.absent() : Value(price),
          amount: amount,
          currency: Value(currency),
          occurredAt: occurredAt,
          note: note == null || note.isEmpty ? const Value.absent() : Value(note),
          costMovedAmount: Value(movedCost),
          externalSellPrincipal: Value(externalPrincipal),
          internalMove: const Value(false),
        ));
        if (todayKey(occurredAt.toLocal()) != todayKey()) {
          await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
          await _dao.setSetting(historyFullRebuildKey, '1');
        }
      });
      return TransactionResult.okWith(movedCost);
    } catch (e) {
      return TransactionResult.fail(_failMessage(e));
    }
  }

  /// Creates the position and its opening flows together. A rejected debit
  /// must roll back the new position as well, so the user can safely retry.
  Future<int> createHolding(
    HoldingsCompanion draft, {
    int? redemptionSourceId,
    double redemptionAmount = 0,
    double? price,
  }) => _dao.transaction(() async {
    if ((draft.quantity.present && !draft.quantity.value.isFinite) ||
        (draft.costPrice.present && !draft.costPrice.value.isFinite) ||
        (draft.latestPrice.present && !draft.latestPrice.value.isFinite) ||
        (draft.costFxRate.present && draft.costFxRate.value?.isFinite == false)) {
      throw ArgumentError('持仓数值无效，请检查数量、单价及汇率');
    }
    final id = await _dao.createHolding(draft);
    final holding = await _getHolding(id);
    final type = AssetType.fromStorage(holding.assetType);
    final when = holding.purchaseDate ?? holding.createdAt;
    if (redemptionSourceId != null) {
      if (type == AssetType.liability || holding.quantity <= 0) {
        throw ArgumentError('赎回购买需指定有余额的资产持仓');
      }
      final result = await recordRedemption(
        sourceHoldingId: redemptionSourceId,
        amount: redemptionAmount,
        currency: holding.currency,
        occurredAt: when,
        note: '赎回购买 ${holding.name}',
        targetHoldingId: id,
        targetQuantity: holding.quantity,
        targetPrice: price,
      );
      if (!result.ok) throw ArgumentError(result.message);
      await _dao.updateHolding(
        holding.copyWith(
          costPrice: type.isAmountBased
              ? result.movedCost
              : result.movedCost / holding.quantity,
          costRecorded: true,
        ),
      );
    } else if (holding.quantity > 0) {
      final result = await recordHoldingCreation(
        accountId: holding.accountId,
        holdingId: id,
        type: type,
        quantity: holding.quantity,
        price: price,
        amount: type.isAmountBased
            ? holding.quantity
            : holding.quantity * holding.costPrice,
        currency: holding.currency,
        occurredAt: when,
        note: '新建持仓：${holding.name}',
      );
      if (!result.ok) throw ArgumentError(result.message);
    }
    // Only mark history dirty when the new holding's purchase date predates
    // today; a same-day new holding does not invalidate earlier snapshots.
    if (todayKey(when.toLocal()).compareTo(todayKey()) < 0) {
      await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
    }
    return id;
  });

  /// Records the **initial** flow behind a newly created holding.
  ///
  /// A holding created without a funding source (直接新增, as opposed to
  /// "赎回购买" which writes a sell+buy pair) carries its quantity and cost
  /// on the holding row already — this writes the flow that explains where
  /// that value came from, without touching the holding (it was just
  /// created):
  /// - share-based (funds/stocks/ETF/gold...): a `buy` with no source —
  ///   external money entered the portfolio, asset AND cost rise together;
  /// - amount-based assets (cash/deposit/liquid wealth): an `income` (new
  ///   capital);
  /// - liability: a `transferOut` (借款) — the mirror of repayment
  ///   (transferIn).
  ///
  /// Without this row the history replay would see the position appear from
  /// nowhere on its purchase date (value +cost with no corresponding flow),
  /// which is exactly how "凭空持仓" spikes happened. The row is NOT
  /// internal: external money genuinely entered, so it participates in the
  /// cash-flow stats.
  Future<TransactionResult> recordHoldingCreation({
    required int accountId,
    required int holdingId,
    required AssetType type,
    required double quantity,
    double? price,
    required double amount,
    String currency = 'CNY',
    required DateTime occurredAt,
    String? note,
  }) async {
    try {
      if (!quantity.isFinite || price?.isFinite == false) {
        throw ArgumentError('数量或单价无效');
      }
      final holding = await _getHolding(holdingId);
      // 零余额/零数量持仓不需要初始化流水（负债也只在有余额时记借款）。
      if (quantity <= 0 && holding.quantity <= 0 && amount <= 0) {
        return TransactionResult.success;
      }
      final isAmountAsset = type.isAmountBased;
      final isLiability = type == AssetType.liability;
      if (!amount.isFinite || amount < 0 ||
          (amount == 0 && (isAmountAsset || isLiability))) {
        throw ArgumentError('金额无效');
      }
      final txnType = isLiability
          ? TransactionType.transferOut
          : (isAmountAsset ? TransactionType.income : TransactionType.buy);

      await _dao.createTransaction(TransactionsCompanion.insert(
        accountId: accountId,
        holdingId: Value(holdingId),
        cashSourceId: isLiability ? Value(holdingId) : const Value.absent(),
        cashTargetId:
            isAmountAsset || isLiability ? Value(holdingId) : const Value.absent(),
        type: txnType.storageName,
        quantity: isAmountAsset || isLiability
            ? const Value.absent()
            : Value(quantity),
        price: isAmountAsset || isLiability ? const Value.absent() : Value(price),
        amount: amount,
        currency: Value(currency),
        occurredAt: occurredAt,
        note: note == null || note.isEmpty ? const Value.absent() : Value(note),
        costMovedAmount: Value(isAmountAsset ? effectiveCostOf(holding) : amount),
        internalMove: const Value(false),
        opensHolding: const Value(true),
      ));
      return TransactionResult.success;
    } catch (e) {
      return TransactionResult.fail(_failMessage(e));
    }
  }

  /// Records a purchase of [targetHoldingId] funded by redeeming
  /// [sourceHoldingId]: atomically writes a sell row for the source (the
  /// redemption, proceeds not parked in cash) and a buy row for the target,
  /// both with the same timestamp. This is the "use money from an existing
  /// holding (e.g. a money-market fund) to buy a new product" flow.
  ///
  /// The source's redemption quantity is derived from its current unit
  /// price: latestPrice -> costPrice -> 1.0 (money-market funds trade at
  /// 1.000). Amount-based sources (cash/deposit/liquid wealth) are debited
  /// by [amount] directly, with the invested amount moving along (same as a
  /// plain buy deduction).
  ///
  /// Both ledger rows are undone together by [remove].
  Future<TransactionResult> recordBuyFundedByHolding({
    required int sourceHoldingId,
    required int targetHoldingId,
    required double targetQuantity,
    double? targetPrice,
    required double amount,
    String currency = 'CNY',
    DateTime? occurredAt,
    String? note,
  }) async {
    try {
      if (sourceHoldingId == targetHoldingId) {
        throw ArgumentError('资金来源与目标产品不能相同');
      }
      _validateNumbers(amount: amount, quantity: targetQuantity, price: targetPrice);
      if (!targetQuantity.isFinite || targetQuantity <= 0) {
        throw ArgumentError('买入数量必须大于 0');
      }

      // The cost that leaves the source travels into the target: for a
      // share-based source it is the redeemed units' principal
      // (`sourceQty * costPrice`); for an amount-based one the proportional
      // share [movedCostOf]. The target's cost basis is that moved cost —
      // **not** the full market `amount` — so the portfolio's total cost is
      // conserved and the redemption does not realize a gain that never
      // left the portfolio (a swap must not move the day's P/L). Both rows
      // are marked internal: when the proceeds never leave the portfolio
      // the sell is not a realization and must not feed the realized-profit
      // estimates.
      double moved = 0;
      await _dao.transaction(() async {
        final source = await _getHolding(sourceHoldingId);
        final target = await _getHolding(targetHoldingId);
        final when = occurredAt ?? DateTime.now();
        _assertHoldingOpened(source, when);
        _assertHoldingOpened(target, when);
        final sourceType = AssetType.fromStorage(source.assetType);
        if (sourceType == AssetType.liability) {
          throw ArgumentError('负债不能作为资金来源');
        }
        _assertSameCurrency(source, target);
        final (unit, sourceQty) = _redemptionOf(source, sourceType, amount);
        moved = await _applyRedemption(source, sourceType, amount, sourceQty);
        await _applyBuy(
          holdingId: targetHoldingId,
          quantity: targetQuantity,
          amount: amount,
          cashSourceId: null,
          costBasis: moved,
        );

        final group = AssetDao.newSyncId().toString();
        await _dao.createTransaction(TransactionsCompanion.insert(
          accountId: source.accountId,
          holdingId: Value(sourceHoldingId),
          type: TransactionType.sell.storageName,
          quantity: Value(sourceQty),
          price: Value(unit),
          amount: amount,
          currency: Value(currency),
          occurredAt: when,
          note: Value('赎回购买 ${target.name}'),
          costMovedAmount: Value(moved),
          internalMove: const Value(true),
          redemptionGroup: Value(group),
        ));
        await _dao.createTransaction(TransactionsCompanion.insert(
          accountId: target.accountId,
          holdingId: Value(targetHoldingId),
          type: TransactionType.buy.storageName,
          quantity: Value(targetQuantity),
          price: targetPrice == null ? const Value.absent() : Value(targetPrice),
          amount: amount,
          currency: Value(currency),
          occurredAt: when,
          note: (note == null || note.isEmpty)
              ? Value('由 ${source.name} 出资')
              : Value(note),
          // The target's cost basis actually added (the moved cost, which
          // differs from `amount` whenever the source carried unrealized
          // gain/loss); reversing this row must undo exactly this number.
          costMovedAmount: Value(moved),
          internalMove: const Value(true),
          redemptionGroup: Value(group),
        ));
      });
      return TransactionResult.okWith(moved);
    } catch (e) {
      return TransactionResult.fail(_failMessage(e));
    }
  }

  /// Records a standalone redemption of [sourceHoldingId] (proceeds not
  /// parked in any cash holding): a single sell row with the derived
  /// quantity. Used e.g. when a brand-new holding is created and its
  /// funding comes from redeeming an existing holding.
  ///
  /// [targetHoldingId] / [targetQuantity] / [targetPrice], when given, also
  /// write the matching buy row for the funded holding, so a
  /// redeem-to-create flows both legs (sell of the source + buy of the
  /// target). The target holding row itself was created by the caller with
  /// its quantity and cost already set, so the buy leg is recorded for
  /// history only and must NOT re-apply the position.
  Future<TransactionResult> recordRedemption({
    required int sourceHoldingId,
    required double amount,
    String currency = 'CNY',
    DateTime? occurredAt,
    String? note,
    int? targetHoldingId,
    double? targetQuantity,
    double? targetPrice,
  }) async {
    try {
      _validateNumbers(amount: amount, quantity: targetQuantity, price: targetPrice);
      if (targetHoldingId != null && (targetQuantity == null || targetQuantity <= 0)) {
        throw ArgumentError('入账份额必须大于 0');
      }
      final when = occurredAt ?? DateTime.now();
      final group = targetHoldingId == null ? null : AssetDao.newSyncId().toString();

      double moved = 0;
      await _dao.transaction(() async {
        final source = await _getHolding(sourceHoldingId);
        _assertHoldingOpened(source, when);
        final sourceType = AssetType.fromStorage(source.assetType);
        if (sourceType == AssetType.liability) {
          throw ArgumentError('负债不能赎回');
        }
        final (unit, sourceQty) = _redemptionOf(source, sourceType, amount);
        moved = await _applyRedemption(source, sourceType, amount, sourceQty);
        await _dao.createTransaction(TransactionsCompanion.insert(
          accountId: source.accountId,
          holdingId: Value(sourceHoldingId),
          type: TransactionType.sell.storageName,
          quantity: Value(sourceQty),
          price: Value(unit),
          amount: amount,
          currency: Value(currency),
          occurredAt: when,
          note: (note == null || note.isEmpty) ? const Value.absent() : Value(note),
          costMovedAmount: Value(moved),
          // A standalone redemption exists only to fund a brand-new holding
          // (the caller's holding-creation flow): the money stays in the
          // portfolio, so this is an internal move, not a realization. The
          // caller reads [TransactionResult.movedCost] to set the new
          // holding's cost basis to the principal that travelled.
          internalMove: const Value(true),
          redemptionGroup: Value(group),
        ));
        if (targetHoldingId != null && targetQuantity != null && targetQuantity > 0) {
          final target = await _getHolding(targetHoldingId);
          if (source.id == target.id) throw ArgumentError('资金来源与目标产品不能相同');
          _assertSameCurrency(source, target);
          await _dao.createTransaction(TransactionsCompanion.insert(
            accountId: target.accountId,
            holdingId: Value(targetHoldingId),
            type: TransactionType.buy.storageName,
            quantity: Value(targetQuantity),
            price: targetPrice == null ? const Value.absent() : Value(targetPrice),
            amount: amount,
            currency: Value(currency),
            occurredAt: when,
            note: (note == null || note.isEmpty) ? const Value.absent() : Value(note),
            costMovedAmount: Value(moved),
            internalMove: const Value(true),
            redemptionGroup: Value(group),
            opensHolding: const Value(true),
          ));
        }
      });
      return TransactionResult.okWith(moved);
    } catch (e) {
      return TransactionResult.fail(_failMessage(e));
    }
  }

  /// Redemption unit price and quantity for debiting [source] by [amount]:
  /// amount-based sources move [amount] at unit 1.0; share-based sources
  /// move amount / unit at unit = latestPrice -> costPrice -> 1.0.
  (double, double) _redemptionOf(
    HoldingRow source,
    AssetType sourceType,
    double amount,
  ) {
    if (sourceType.isAmountBased) {
      if (source.quantity + 1e-6 < amount) {
        throw ArgumentError(
            '资金来源「${source.name}」余额不足（可用 ${_fmt(source.quantity)}）');
      }
      return (1.0, amount);
    }
    // Per-unit price fallback (1.0) — a DIFFERENT rule from effectiveCostOf(),
    // which is about an amount-based principal. This branch only values
    // share-based funding sources. Do not unify the two.
    final unit = source.latestPrice > 0
        ? source.latestPrice
        : (source.costPrice > 0 ? source.costPrice : 1.0);
    final available = source.quantity * unit;
    if (available + 1e-6 < amount) {
      throw ArgumentError(
          '资金来源「${source.name}」可用市值不足（可用 ${_fmt(available)}）');
    }
    // Inverting quantity * unit can round down and leave a phantom holding.
    final quantity = amount >= available ? source.quantity : amount / unit;
    return (unit, quantity);
  }

  /// Applies the redemption to [source]: amount-based debits balance and
  /// invested (same as a buy deduction); share-based reduces quantity with
  /// the unit cost kept (same invariant as a sell).
  ///
  /// Returns the invested amount that left the source, so the caller can
  /// credit it to the position the proceeds fund — the portfolio's total
  /// cost must be conserved when money moves inside it:
  /// - amount-based: the proportional share [movedCostOf];
  /// - share-based: the redeemed units' principal `sourceQty * costPrice`
  ///   ("the cost travels with the units"). The units' cost basis leaves
  ///   the source the moment the quantity shrinks; the destination has to
  ///   receive exactly that number. Handing it the full market `amount`
  ///   instead re-books the unrealized gain as new principal, inflating
  ///   the total cost and surfacing as a same-day loss of that size.
  Future<double> _applyRedemption(
    HoldingRow source,
    AssetType sourceType,
    double amount,
    double sourceQty,
  ) async {
    if (sourceType.isAmountBased) {
      return _applyCashMove(source.id, -amount, invested: true);
    }
    await _updateHolding(
      source,
      quantity: (source.quantity - sourceQty).clamp(0.0, double.infinity),
    );
    return sourceQty * source.costPrice;
  }

  static String _fmt(double v) =>
      v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  static String _failMessage(Object e) =>
      e is ArgumentError ? e.message.toString() : '操作失败: $e';

  static void _validateNumbers({
    required double amount,
    double? quantity,
    double? price,
  }) {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('请填写有效的正数金额');
    }
    if (quantity?.isFinite == false) throw ArgumentError('请填写有效数量');
    if (price != null && (!price.isFinite || price < 0)) {
      throw ArgumentError('请填写有效单价');
    }
  }

  Future<void> _validateHoldingDates(DateTime date, List<int?> holdingIds) async {
    for (final id in holdingIds.whereType<int>().toSet()) {
      _assertHoldingOpened(await _getHolding(id), date);
    }
  }

  void _assertHoldingOpened(HoldingRow holding, DateTime date) {
    final opened = holding.purchaseDate;
    if (opened != null &&
        todayKey(date.toLocal()).compareTo(todayKey(opened.toLocal())) < 0) {
      throw ArgumentError('交易日期不能早于「${holding.name}」的建仓日期');
    }
  }

  void _assertSameCurrency(HoldingRow a, HoldingRow b) {
    if (a.currency != b.currency) {
      throw ArgumentError(
          '币种不一致：「${a.name}」(${a.currency}) 与「${b.name}」(${b.currency})');
    }
  }

  Future<double> _applyFlow({
    required TransactionType type,
    required int? holdingId,
    required double? quantity,
    required double amount,
    required int? cashSourceId,
    required int? cashTargetId,
    bool moveCost = true,
    bool carrySellCostToCash = false,
  }) async {
    switch (type) {
      case TransactionType.buy:
        return _applyBuy(
          holdingId: holdingId,
          quantity: quantity,
          amount: amount,
          cashSourceId: cashSourceId,
        );
      case TransactionType.sell:
        return _applySell(
          holdingId: holdingId,
          quantity: quantity,
          amount: amount,
          cashTargetId: cashTargetId,
          carryCostToCash: carrySellCostToCash,
        );
      case TransactionType.transferIn || TransactionType.transferOut:
        return _applyTransfer(
          sourceId: cashSourceId,
          targetId: cashTargetId,
          amount: amount,
          moveCost: moveCost,
        );
      case TransactionType.income:
        return _applyCashMove(cashTargetId, amount, invested: true);
      case TransactionType.expense:
        return _applyCashMove(cashTargetId, -amount, invested: true);
      case TransactionType.dividend:
        await _applyDividend(holdingId, amount, cashTargetId);
      case TransactionType.consume:
        await _applyConsume(holdingId, amount);
      case TransactionType.split:
        await _applySplit(holdingId, amount);
      case TransactionType.calibration:
        throw ArgumentError('请使用 calibrateBalances 进行余额校准');
    }
    return 0;
  }

  /// Solution A batch balance calibration ("对账模式").
  ///
  /// Reconciles one or more cash/deposit/liquid-wealth/liability holdings to
  /// their observed actual balances in a single atomic transaction:
  /// - **Operating accounts** (bank card, Alipay/WeChat cash, credit cards):
  ///   moves balance and principal together (`costMoved = true`,
  ///   `costMovedAmount = costDelta`) so untracked daily spending, salary, or
  ///   card repayments never produce fake investment profit/loss.
  /// - **Yield-bearing liquid wealth** (余额宝/朝朝宝/存款):
  ///   updates balance while keeping principal fixed (`costMoved = false`,
  ///   `costMovedAmount = 0`) so balance growth is recognized as investment yield.
  Future<BalanceCalibrationResult> calibrateBalances(
    List<BalanceCalibrationInput> inputs, {
    DateTime? now,
  }) async {
    if (inputs.isEmpty) {
      return const BalanceCalibrationResult(ok: true);
    }
    try {
      final items = <CalibratedHoldingItem>[];
      var skipped = 0;
      final defaultTime = now ?? DateTime.now();

      await _dao.transaction(() async {
        for (final input in inputs) {
          if (!input.newBalance.isFinite || input.newBalance < 0) {
            throw ArgumentError('校准余额必须为有效的非负数');
          }
          final holding = await _getHolding(input.holdingId);
          final type = AssetType.fromStorage(holding.assetType);
          final isLiability = type == AssetType.liability;
          if (!type.isAmountBased && !isLiability) {
            throw ArgumentError('「${holding.name}」为份额类资产，请通过交易流水调整');
          }

          final oldBalance = holding.quantity;
          final delta = input.newBalance - oldBalance;
          if (delta.abs() < 1e-9) {
            skipped++;
            continue;
          }

          final occurredAt = input.occurredAt ?? defaultTime;
          _assertHoldingOpened(holding, occurredAt);

          final account = await _dao.getAccount(holding.accountId);
          final operating = isOperatingHolding(
            holding,
            account: account,
            override: input.isOperating,
          );

          final oldCost = isLiability ? 0.0 : effectiveCostOf(holding);
          var newCost = oldCost;
          var costDelta = 0.0;
          if (!isLiability) {
            if (operating) {
              newCost = (oldCost + delta).clamp(0.0, double.infinity);
              costDelta = newCost - oldCost;
            } else {
              // Yield-bearing holding: keep principal fixed; pin costRecorded
              // so future edits/reads don't re-infer principal from newBalance.
              newCost = oldCost;
              costDelta = 0.0;
            }
          }

          await _updateHolding(
            holding,
            quantity: input.newBalance,
            costPrice: isLiability ? holding.costPrice : newCost,
            markCostRecorded: !isLiability,
          );

          final note = (input.note != null && input.note!.trim().isNotEmpty)
              ? input.note!.trim()
              : (isLiability
                    ? '负债余额校准'
                    : (operating ? '日常账户余额校准' : '理财余额校准（含收益）'));

          final txnId = await _dao.createTransaction(
            TransactionsCompanion.insert(
              accountId: holding.accountId,
              holdingId: Value(holding.id),
              cashTargetId: Value(holding.id),
              type: TransactionType.calibration.storageName,
              // Signed balance delta for exact replay & rollback.
              quantity: Value(delta),
              // Post-calibration observed balance for audit trail.
              price: Value(input.newBalance),
              amount: delta.abs(),
              currency: Value(holding.currency),
              occurredAt: occurredAt,
              note: Value(note),
              costMoved: Value(!isLiability && operating),
              costMovedAmount: Value(costDelta),
              internalMove: const Value(false),
            ),
          );

          items.add(
            CalibratedHoldingItem(
              holdingId: holding.id,
              transactionId: txnId,
              previousBalance: oldBalance,
              newBalance: input.newBalance,
              balanceDelta: delta,
              costDelta: costDelta,
              isOperating: operating,
            ),
          );
        }

        final today = todayKey(defaultTime.toLocal());
        final hasBackdated = inputs.any(
          (i) => i.occurredAt != null && todayKey(i.occurredAt!.toLocal()) != today,
        );
        if (items.isNotEmpty && hasBackdated) {
          await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
          await _dao.setSetting(historyFullRebuildKey, '1');
        }
      });

      return BalanceCalibrationResult(
        ok: true,
        items: items,
        skipped: skipped,
      );
    } catch (e) {
      return BalanceCalibrationResult.fail(_failMessage(e));
    }
  }

  /// Records a liability / credit-card repayment from [sourceHoldingId] to
  /// [liabilityHoldingId] tailored for asset-tracker usage (where daily swipes
  /// are not individually logged):
  ///
  /// - Cash [sourceHoldingId] decreases by the exact [amount] (bill amount).
  /// - On same-day repayments:
  ///   - When [remainingUnbilled] is provided (`>= 0`), the liability ends at
  ///     exactly [remainingUnbilled] by first writing a paired liability
  ///     `calibration` to `remainingUnbilled + amount` (only when different
  ///     from current debt), followed by the `transferOut` repayment.
  ///   - When [remainingUnbilled] is `null`, the liability decreases by [amount]
  ///     and never drops below `0` (auto-calibrating up to [amount] first when
  ///     recorded debt is stale).
  /// - On backdated repayments, [remainingUnbilled] is disallowed and today's
  ///   debt is never silently overwritten with a synthetic calibration.
  Future<TransactionResult> recordRepayment({
    required int accountId,
    required int sourceHoldingId,
    required int liabilityHoldingId,
    required double amount,
    double? remainingUnbilled,
    String currency = 'CNY',
    DateTime? occurredAt,
    String? note,
  }) async {
    try {
      _validateNumbers(amount: amount);
      if (remainingUnbilled != null &&
          (!remainingUnbilled.isFinite || remainingUnbilled < 0)) {
        throw ArgumentError('剩余未出账单须为有效的非负数');
      }
      if (sourceHoldingId == liabilityHoldingId) {
        throw ArgumentError('资金来源和去向不能相同');
      }
      final now = DateTime.now();
      final when = occurredAt ?? now;
      if (todayKey(when.toLocal()).compareTo(todayKey(now.toLocal())) > 0) {
        throw ArgumentError('交易日期不能晚于今天');
      }
      final isBackdated = todayKey(when.toLocal()) != todayKey(now.toLocal());
      if (isBackdated && remainingUnbilled != null) {
        throw ArgumentError('补录历史日期还款不支持同步当前未出账单');
      }
      double movedCost = 0;

      await _dao.transaction(() async {
        final source = await _getHolding(sourceHoldingId);
        final liability = await _getHolding(liabilityHoldingId);
        final sourceType = AssetType.fromStorage(source.assetType);
        final liabilityType = AssetType.fromStorage(liability.assetType);
        if (!sourceType.isAmountBased) {
          throw ArgumentError('还款资金来源须为现金/存款/活期类持仓');
        }
        if (liabilityType != AssetType.liability) {
          throw ArgumentError('还款目标须为负债/信用卡持仓');
        }
        _assertSameCurrency(source, liability);
        await _validateHoldingDates(when, [sourceHoldingId, liabilityHoldingId]);
        if (source.quantity + 1e-6 < amount) {
          throw ArgumentError(
            '「${source.name}」余额不足（可用 ${_fmt(source.quantity)}）',
          );
        }

        final legCurrency = source.currency;
        String? repayGroup;
        if (!isBackdated) {
          final targetAfterRepay = remainingUnbilled ??
              (liability.quantity > amount ? liability.quantity - amount : 0.0);
          final targetBeforeRepay = targetAfterRepay + amount;
          final calibDelta = targetBeforeRepay - liability.quantity;

          if (calibDelta.abs() >= 1e-6) {
            repayGroup = 'repay:${AssetDao.newSyncId()}';
            await _updateHolding(liability, quantity: targetBeforeRepay);
            await _dao.createTransaction(
              TransactionsCompanion.insert(
                accountId: liability.accountId,
                holdingId: Value(liability.id),
                cashTargetId: Value(liability.id),
                type: TransactionType.calibration.storageName,
                quantity: Value(calibDelta),
                price: Value(targetBeforeRepay),
                amount: calibDelta.abs(),
                currency: Value(legCurrency),
                occurredAt: when,
                note: Value(
                  remainingUnbilled != null ? '还款前未出账单同步' : '还款前补齐未记消费',
                ),
                costMoved: const Value(false),
                costMovedAmount: const Value(0.0),
                internalMove: const Value(false),
                redemptionGroup: Value(repayGroup),
              ),
            );
          }
        }

        movedCost = await _applyTransfer(
          sourceId: sourceHoldingId,
          targetId: liabilityHoldingId,
          amount: amount,
        );
        await _dao.createTransaction(
          TransactionsCompanion.insert(
            accountId: accountId,
            cashSourceId: Value(sourceHoldingId),
            cashTargetId: Value(liabilityHoldingId),
            type: TransactionType.transferOut.storageName,
            amount: amount,
            currency: Value(legCurrency),
            occurredAt: when,
            note: note == null || note.isEmpty
                ? const Value.absent()
                : Value(note),
            costMovedAmount: Value(movedCost),
            internalMove: const Value(false),
            redemptionGroup: repayGroup == null
                ? const Value.absent()
                : Value(repayGroup),
          ),
        );
        if (isBackdated) {
          await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
          await _dao.setSetting(historyFullRebuildKey, '1');
        }
      });

      return TransactionResult.okWith(movedCost);
    } catch (e) {
      return TransactionResult.fail(_failMessage(e));
    }
  }

  /// Buys into [holdingId], optionally funded from [cashSourceId]. Returns
  /// the invested amount the funding leg moved (0 when it has no cash leg).
  ///
  /// [costBasis] overrides the amount that enters the holding's cost basis.
  /// An unfunded buy adds the full purchase price; a redemption-funded buy
  /// adds only the principal that travelled from the source. A buy **from a
  /// cash holding** also adds only the principal the cash leg actually moved
  /// ([movedCostOf]): the difference is unrealized gain/loss that must keep
  /// living in the position (on the cash account), not become new principal —
  /// otherwise every 卖出回款 → 现金 → 再买入 cycle re-books the cash's gain
  /// as cost and the day shows a phantom loss of that size.
  Future<double> _applyBuy({
    required int? holdingId,
    required double? quantity,
    required double amount,
    int? cashSourceId,
    double? costBasis,
  }) async {
    if (holdingId == null || quantity == null || quantity <= 0 || amount <= 0) {
      throw ArgumentError('买入需指定持仓、数量和金额');
    }
    final holding = await _getHolding(holdingId);
    if (cashSourceId != null) {
      final source = await _getHolding(cashSourceId);
      _assertSameCurrency(source, holding);
      // Cash leg first: the moved principal is what the target must receive
      // to conserve the portfolio's total cost.
      final moved = await _applyCashMove(cashSourceId, -amount, invested: true);
      final newQty = holding.quantity + quantity;
      final totalCost = holding.quantity * holding.costPrice + moved;
      await _updateHolding(
          holding, quantity: newQty, costPrice: totalCost / newQty);
      return moved;
    }
    final newQty = holding.quantity + quantity;
    final totalCost =
        holding.quantity * holding.costPrice + (costBasis ?? amount);
    await _updateHolding(holding, quantity: newQty, costPrice: totalCost / newQty);
    return 0;
  }

  /// Sells out of [holdingId], optionally crediting net proceeds into
  /// [cashTargetId]. Returns the sold cost basis (`quantity x unit cost`).
  ///
  /// Under Scheme A ([carryCostToCash] = false, default for all new sells):
  /// net proceeds credit the cash holding 1:1 (both balance and invested
  /// principal grow by [amount]), so cash accounts stay P/L-neutral while the
  /// realized gain/loss (`amount - soldPrincipal`) remains attributed to the
  /// sold holding via `externalSellPrincipal`.
  ///
  /// Legacy carried-cost sells (`internalMove == true`) still replay with
  /// [carryCostToCash] = true during transaction correction so historical rows
  /// remain reversible and reconcilable.
  Future<double> _applySell({
    required int? holdingId,
    required double? quantity,
    required double amount,
    int? cashTargetId,
    bool carryCostToCash = false,
  }) async {
    if (holdingId == null || quantity == null || quantity <= 0 || amount <= 0) {
      throw ArgumentError('卖出需指定持仓、数量和金额');
    }
    final holding = await _getHolding(holdingId);
    if (quantity > holding.quantity) {
      throw ArgumentError('卖出数量超过持仓数量（当前 ${_fmt(holding.quantity)}）');
    }
    final newQty = holding.quantity - quantity;
    final soldPrincipal = quantity * holding.costPrice;
    // Keep the unit cost after a full sell-out: the realized-gain estimate
    // reads the holding's current cost, and a later buy overwrites it
    // (moving average with oldQty = 0 is just the new purchase price).
    await _updateHolding(holding, quantity: newQty);
    if (cashTargetId != null) {
      final target = await _getHolding(cashTargetId);
      _assertSameCurrency(target, holding);
      if (carryCostToCash) {
        return _applyCashMove(
          cashTargetId,
          amount,
          invested: true,
          costCredit: soldPrincipal,
        );
      }
      await _applyCashMove(cashTargetId, amount, invested: true);
    }
    return soldPrincipal;
  }

  /// Moves [amount] between two cash/liability holdings. Returns the
  /// invested amount that actually travelled (0 for a legacy transfer whose
  /// cost was not moved).
  Future<double> _applyTransfer({
    required int? sourceId,
    required int? targetId,
    required double amount,
    bool moveCost = true,
    double? movedCostOverride,
  }) async {
    if (sourceId == null || targetId == null || amount <= 0) {
      throw ArgumentError('转账需指定源和目标持仓');
    }
    if (sourceId == targetId) {
      // Moving X with itself would clamp the cost mid-way (the down-move
      // clamps at 0, the up-move does not restore the excess) and corrupt
      // the invested amount permanently.
      throw ArgumentError('转账的源和目标不能是同一持仓');
    }
    final source = await _getHolding(sourceId);
    final target = await _getHolding(targetId);
    _assertSameCurrency(source, target);
    // A plain balance cannot go below zero: no silent overdrafts.
    final sourceType = AssetType.fromStorage(source.assetType);
    if (sourceType.isAmountBased && source.quantity + 1e-6 < amount) {
      throw ArgumentError(
          '「${source.name}」余额不足（可用 ${_fmt(source.quantity)}）');
    }
    // The invested amount that travels with the money: computed **once**,
    // from the source, and applied symmetrically to both legs so the
    // portfolio's total cost is exactly conserved. An internal transfer
    // must never create or destroy cost — when it did, the account's
    // unrealized gain turned into a same-sized loss on the overview card.
    final moved = moveCost ? (movedCostOverride ?? movedCostOf(source, amount)) : 0.0;
    if (movedCostOverride != null && sourceType.isAmountBased &&
        effectiveCostOf(source) + 1e-6 < moved) {
      throw ArgumentError('该账户的本金已发生变化，请先撤销后续流水');
    }
    await _applyBalanceMove(sourceId, -amount, costDelta: -moved);
    await _applyBalanceMove(targetId, amount, costDelta: moved);
    return moved;
  }

  /// Moves [delta] on a cash or liability holding. For liabilities the
  /// direction is inverted: receiving money repays debt (balance falls),
  /// paying out increases the debt.
  ///
  /// [costDelta] is the change applied to the invested amount. Transfers
  /// pass the moved principal explicitly (source −moved, target +moved,
  /// same number — see [movedCostOf]); 0 leaves the invested amount
  /// untouched, which is what legacy transfers recorded before cost
  /// tracking need when they are reversed.
  ///
  /// The base is the *effective* cost ([effectiveCostOf]), not the raw
  /// column: a holding whose invested amount was never recorded keeps its
  /// implied principal instead of having it reset (or invented) by the
  /// move. Liabilities have no cost basis and only move the balance.
  Future<void> _applyBalanceMove(
    int holdingId,
    double delta, {
    double costDelta = 0,
  }) async {
    final holding = await _getHolding(holdingId);
    final type = AssetType.fromStorage(holding.assetType);
    if (!type.isAmountBased && type != AssetType.liability) {
      throw ArgumentError('目标持仓不是现金/负债类资产');
    }
    final effective = type == AssetType.liability ? -delta : delta;
    final nextQty = holding.quantity + effective;
    if (type == AssetType.liability && nextQty < -1e-6) {
      throw ArgumentError('「${holding.name}」当前欠款不足，无法扣减为负值');
    }
    final newCost = type.isAmountBased && costDelta != 0
        ? (effectiveCostOf(holding) + costDelta).clamp(0.0, double.infinity)
        : holding.costPrice;
    await _updateHolding(
      holding,
      quantity: nextQty < 0 ? 0.0 : nextQty,
      costPrice: newCost,
      markCostRecorded: type.isAmountBased && costDelta != 0,
    );
  }

  /// Records consumption on a liability holding (e.g. credit-card spend):
  /// the outstanding balance (quantity) increases by [amount]. No cash
  /// holding is involved. A negative [amount] reverses the effect.
  Future<void> _applyConsume(int? holdingId, double amount) async {
    if (holdingId == null) {
      throw ArgumentError('消费需指定负债持仓');
    }
    final holding = await _getHolding(holdingId);
    if (AssetType.fromStorage(holding.assetType) != AssetType.liability) {
      throw ArgumentError('消费只能记在负债类持仓上');
    }
    final nextQty = holding.quantity + amount;
    if (nextQty < -1e-6) {
      throw ArgumentError('「${holding.name}」当前欠款不足，无法撤销该消费');
    }
    await _updateHolding(holding, quantity: nextQty < 0 ? 0.0 : nextQty);
  }

  /// Unit split / reverse split on a share holding: quantity x ratio,
  /// costPrice / ratio (market value and total cost stay unchanged).
  /// Removal applies the inverse ratio.
  Future<void> _applySplit(int? holdingId, double ratio) async {
    if (holdingId == null) {
      throw ArgumentError('份额折算需指定持仓');
    }
    if (ratio <= 0) {
      throw ArgumentError('折算比例必须大于 0');
    }
    final holding = await _getHolding(holdingId);
    final type = AssetType.fromStorage(holding.assetType);
    if (type.isAmountBased || type == AssetType.liability) {
      throw ArgumentError('份额折算只适用于份额类持仓');
    }
    await _updateHolding(
      holding,
      quantity: holding.quantity * ratio,
      costPrice: holding.costPrice / ratio,
    );
  }

  /// Cash dividend on a share holding (cost-basis method):
  /// - the cash target receives [amount] (invested untouched: it is a gain);
  /// - the holding's unit cost is reduced by [amount] / quantity, so the
  ///   ex-dividend price drop does not distort the return rate.
  /// A negative [amount] reverses the effect (removal).
  Future<void> _applyDividend(int? holdingId, double amount, int? cashTargetId) async {
    if (cashTargetId == null) {
      throw ArgumentError('需要指定现金持仓');
    }
    final cash = await _getHolding(cashTargetId);
    if (holdingId != null) {
      final holding = await _getHolding(holdingId);
      _assertSameCurrency(holding, cash);
    }
    await _applyCashMove(cashTargetId, amount, invested: false);
    if (holdingId == null) return;
    final holding = await _getHolding(holdingId);
    final type = AssetType.fromStorage(holding.assetType);
    if (type.isAmountBased || type == AssetType.liability) return;
    if (holding.quantity <= 0) return;
    final newCost = (holding.costPrice - amount / holding.quantity)
        .clamp(0.0, double.infinity);
    await _updateHolding(
      holding,
      quantity: holding.quantity,
      costPrice: newCost,
    );
  }

  /// Moves [delta] on a cash holding (buy deduction, sell credit,
  /// dividend, income, expense). Liabilities are not allowed here —
  /// their flows go through transfers (repayment/borrowing).
  ///
  /// [costCredit] overrides the invested-amount change for money *arriving*
  /// from an internal movement (sell proceeds): the balance grows by the
  /// full [delta] (the proceeds) but the invested amount grows only by the
  /// principal that left the sold holding. Without it the plain income rule
  /// ("arriving money is new capital, 1:1") would re-book the sold lots'
  /// unrealized gain as principal, inflating the portfolio's total cost and
  /// surfacing as a same-day phantom loss.
  ///
  /// Returns the invested amount this leg actually moved (0 when
  /// [invested] is false), so the caller can persist it and the history
  /// replay can undo exactly that number rather than re-deriving it from
  /// the raw amount — the two only coincide when the principal equals the
  /// balance.
  Future<double> _applyCashMove(
    int? holdingId,
    double delta, {
    required bool invested,
    double? costCredit,
  }) async {
    if (holdingId == null) {
      throw ArgumentError('需要指定现金持仓');
    }
    final holding = await _getHolding(holdingId);
    final type = AssetType.fromStorage(holding.assetType);
    if (!type.isAmountBased) {
      throw ArgumentError('目标持仓不是现金类资产');
    }
    // The invested amount must be moved off the *effective* cost
    // ([effectiveCostOf]), never the raw column: an account whose principal
    // was never recorded carries its balance as the implied principal, so
    // reading the 0 default here would reset — or invent — that principal.
    //
    // Money *leaving* takes a proportional share of the principal, the same
    // rule transfers use ([movedCostOf]) and for the same reason: a flat
    // `costPrice - amount` clamped at 0 pins the column to its
    // "never recorded" sentinel, and the totals then re-read that 0 as the
    // whole remaining balance. Spending 5,000 out of a 10,000 balance with
    // 3,000 recorded handed the remaining 5,000 a cost of 5,000 (zero gain)
    // instead of 1,500 — a 3,500 phantom loss. Money *arriving* is new
    // capital with no gain attached, so it adds 1:1 — except sell proceeds
    // ([costCredit]), which carry their principal with them.
    var movedCost = 0.0;
    var newCost = effectiveCostOf(holding);
    if (invested) {
      if (delta >= 0) {
        movedCost = delta;
        newCost = effectiveCostOf(holding) + delta;
      } else {
        movedCost = movedCostOf(holding, delta);
        newCost = effectiveCostOf(holding) - movedCost;
      }
    }
    if (costCredit != null) {
      movedCost = costCredit;
      newCost = effectiveCostOf(holding) + costCredit;
      if (newCost < -1e-6) {
        throw ArgumentError('该账户的本金已发生变化，请先撤销后续流水');
      }
      if (newCost < 0) newCost = 0;
    }
    // 资产类账户不允许扣成负数（负债账户经 transfer 流转，不在这里）。
    // 只有钱确实离开才校验：卖出回款入账（costCredit）与收入是流入，跳过。
    final newQuantity = holding.quantity + delta;
    if (type != AssetType.liability && newQuantity < -1e-6) {
      throw ArgumentError(
          '「${holding.name}」余额不足（可用 ${_fmt(holding.quantity)}）');
    }
    await _updateHolding(
      holding,
      quantity: newQuantity,
      costPrice: newCost,
      markCostRecorded: true,
    );
    return movedCost;
  }

  Future<HoldingRow> _getHolding(int id) async {
    final holding = await _dao.getHolding(id);
    if (holding == null) throw ArgumentError('持仓不存在');
    return holding;
  }

  Future<void> _updateHolding(
    HoldingRow holding, {
    required double quantity,
    double? costPrice,
    bool markCostRecorded = false,
  }) {
    if (!quantity.isFinite || costPrice?.isFinite == false) {
      throw ArgumentError('计算结果超出范围，请检查输入数值');
    }
    return _dao.updateHolding(
      holding.copyWith(
        quantity: quantity,
        costPrice: costPrice ?? holding.costPrice,
        costRecorded: holding.costRecorded ||
            (AssetType.fromStorage(holding.assetType).isAmountBased &&
                (markCostRecorded ||
                    (costPrice != null && costPrice != holding.costPrice))),
      ),
    );
  }

  /// Move the two halves of a redeem-to-buy together. Their timestamp is
  /// part of the pairing key used by historical earnings.
  Future<TransactionResult> reschedule(int id, DateTime day) async {
    try {
      return await _dao.transaction(() async {
        final transaction = await _dao.getTransaction(id);
        if (transaction == null) throw ArgumentError('流水不存在');
        final local = transaction.occurredAt.toLocal();
        final now = DateTime.now();
        var date = DateTime(
          day.year,
          day.month,
          day.day,
          local.hour,
          local.minute,
          local.second,
        );
        // Moving a past evening transaction onto today during the morning would
        // inherit the old future time-of-day; clamp to now on the same day.
        if (todayKey(day) == todayKey(now) && date.isAfter(now)) {
          date = now;
        }
        if (date.isAtSameMomentAs(local)) return TransactionResult.success;
        if (date.isAfter(now)) throw ArgumentError('调整后的交易时间晚于现在');
        final partner = await _dao.getRedemptionPartner(transaction);
        final rows = [transaction, ?partner];
        await _validateRescheduledBalances(rows, date);
        for (final row in rows) {
          await _updateOpeningDate(row, date, now);
          await _dao.updateTransaction(
            row.copyWith(
              occurredAt: date,
              ledgerUpdatedAt: const Value(null),
              legacySyncKey: Value(row.syncKeyBeforeLedgerEdit),
            ),
            now: now,
            checkDuplicate: true,
          );
        }
        await _dao.setSetting(historyFullRebuildKey, '1');
        await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
        return TransactionResult.okWith(
          0,
          message: rows.length == 2 ? '关联的赎回与买入日期已一并更新' : '流水日期已更新',
        );
      });
    } catch (e) {
      return TransactionResult.fail(_failMessage(e));
    }
  }

  Future<void> _validateRescheduledBalances(
    List<TransactionRow> rows, DateTime date,
  ) async {
    final moved = rows.map((row) => row.id).toSet();
    for (final id in rows.expand(_correctionHoldingIds).toSet()) {
      final holding = await _getHolding(id);
      final opened = holding.purchaseDate;
      if (opened != null &&
          todayKey(date).compareTo(todayKey(opened)) < 0 &&
          rows.any((row) => row.holdingId != id &&
              (row.cashSourceId == id || row.cashTargetId == id))) {
        throw ArgumentError('交易日期不能早于「${holding.name}」的建仓日期');
      }
      final type = AssetType.fromStorage(holding.assetType);
      if (type == AssetType.liability) continue;
      final timeline = await _dao.getTransactionsForHolding(id);
      int byDate(TransactionRow a, TransactionRow b) {
        final dateOrder = a.occurredAt.compareTo(b.occurredAt);
        return dateOrder != 0 ? dateOrder : compareTransactionEntryOrder(a, b);
      }
      timeline.sort(byDate);
      var opening = holding.quantity;
      for (final row in timeline.reversed) {
        final (delta, factor) = _balanceEffect(holding, row);
        opening = (opening - delta) / factor;
      }
      final revised = [
        for (final row in timeline) moved.contains(row.id) ? row.copyWith(occurredAt: date) : row,
      ]..sort(byDate);
      var balance = opening;
      for (final row in revised) {
        final (delta, factor) = _balanceEffect(holding, row);
        balance = balance * factor + delta;
        if (balance < -1e-6) {
          throw ArgumentError('调整后 ${todayKey(row.occurredAt.toLocal())} 的「${holding.name}」余额或份额不足');
        }
      }
      if (!_correctionClose(balance, holding.quantity)) {
        throw ArgumentError('调整后「${holding.name}」的份额与现有账本不一致，请检查折算与交易顺序');
      }
    }
  }

  (double, double) _balanceEffect(HoldingRow holding, TransactionRow row) {
    final type = TransactionType.fromStorage(row.type);
    final amountBased = AssetType.fromStorage(holding.assetType).isAmountBased;
    final subject = row.holdingId == holding.id;
    final source = row.cashSourceId == holding.id;
    final target = row.cashTargetId == holding.id;
    final quantity = amountBased ? row.amount : (row.quantity ?? 0);
    final delta = switch (type) {
      TransactionType.buy => (subject ? quantity : 0) - (source ? row.amount : 0),
      TransactionType.sell => (target ? row.amount : 0) - (subject ? quantity : 0),
      TransactionType.transferIn || TransactionType.transferOut =>
        (target ? row.amount : 0) - (source ? row.amount : 0),
      TransactionType.income || TransactionType.dividend => target ? row.amount : 0.0,
      TransactionType.expense => target ? -row.amount : 0.0,
      TransactionType.calibration => (subject || target) ? (row.quantity ?? 0.0) : 0.0,
      _ => 0.0,
    };
    return (delta.toDouble(), subject && type == TransactionType.split && row.amount > 0
        ? row.amount : 1);
  }

  Future<void> _updateOpeningDate(
    TransactionRow row, DateTime date, DateTime now,
  ) async {
    final holdingId = row.holdingId;
    if (holdingId == null) return;
    final holding = await _getHolding(holdingId);
    final original = holding.purchaseDate ?? holding.createdAt;
    final opening = row.opensHolding ??
        (todayKey(original) == todayKey(row.occurredAt) &&
            ((row.note?.startsWith('新建持仓：') ?? false) ||
                (isRedemptionLeg(row) &&
                    row.type == TransactionType.buy.storageName)));
    if (!opening) {
      _assertHoldingOpened(holding, date);
      return;
    }
    final related = await _dao.getTransactionsForHolding(holdingId);
    if (related.any((other) =>
        other.id != row.id &&
        todayKey(other.occurredAt).compareTo(todayKey(date)) < 0)) {
      throw ArgumentError('建仓日期不能晚于该持仓的其他流水');
    }
    await _dao.updateHolding(holding.copyWith(purchaseDate: Value(date)), now: now);
  }

  Future<TransactionResult> remove(int transactionId) async {
    try {
      await _dao.transaction(() async {
        final txn = await _dao.getTransaction(transactionId);
        if (txn == null) throw ArgumentError('流水不存在');
        final partner = await _dao.getRedemptionPartner(txn);
        TransactionRow? repayPartner;
        if (partner == null &&
            txn.redemptionGroup != null &&
            txn.redemptionGroup!.startsWith('repay:')) {
          final all = await _dao.getTransactions();
          repayPartner = all
              .where(
                (other) =>
                    other.id != txn.id &&
                    other.redemptionGroup == txn.redemptionGroup,
              )
              .firstOrNull;
        }
        final rows = [txn, ?partner, ?repayPartner]
          ..sort((a, b) => compareTransactionEntryOrder(b, a));
        if (partner != null) {
          for (final row in rows) {
            final later = (await _dao.getTransactionsForHolding(row.holdingId!)).any(
              (other) => other.id != partner.id && other.id != txn.id &&
                  compareTransactionEntryOrder(other, row) > 0,
            );
            if (later) throw ArgumentError('关联持仓存在更晚的流水，请先撤销后续交易');
          }
        }
        for (final row in rows) {
          await _reverseTransaction(row);
        }
        for (final row in rows) {
          await _dao.deleteTransaction(row.id);
        }
        await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
        await _dao.setSetting(historyFullRebuildKey, '1');
      });
      return TransactionResult.success;
    } catch (e) {
      return TransactionResult.fail(e is ArgumentError ? e.message.toString() : '删除失败: $e');
    }
  }

  Future<void> _reverseTransaction(TransactionRow txn, {bool checkNewer = true}) async {
    final type = TransactionType.fromStorage(txn.type);

    switch (type) {
      case TransactionType.buy:
        await _reverseBuy(txn, checkNewer: checkNewer);
      case TransactionType.sell:
        await _reverseSell(txn, checkNewer: checkNewer);
      case TransactionType.transferIn || TransactionType.transferOut:
        // Opening a liability writes a self-referenced transfer_out
        // (cashSourceId == cashTargetId == holdingId); reverse it by reducing
        // the liability balance instead of rejecting source == target.
        if (txn.cashSourceId != null && txn.cashSourceId == txn.cashTargetId) {
          await _applyConsume(txn.cashSourceId, -txn.amount);
        } else {
          // Reversing a transfer swaps the source and target; rolling the
          // same direction back would deduct twice. Legacy transfers did
          // not move the cash cost, so that is only rolled back when the
          // original recording did (costMoved).
          await _applyTransfer(
            sourceId: txn.cashTargetId,
            targetId: txn.cashSourceId,
            amount: txn.amount,
            moveCost: txn.costMoved,
            movedCostOverride: txn.costMovedAmount,
          );
        }
      case TransactionType.dividend:
        await _reverseDividend(txn, checkNewer: checkNewer);
      case TransactionType.income:
        await _applyCashMove(txn.cashTargetId, -txn.amount,
            invested: true,
            costCredit: txn.costMovedAmount == null
                ? null
                : -txn.costMovedAmount!);
      case TransactionType.expense:
        await _applyCashMove(txn.cashTargetId, txn.amount,
            invested: true, costCredit: txn.costMovedAmount);
      case TransactionType.consume:
        await _applyConsume(txn.holdingId, -txn.amount);
      case TransactionType.split:
        await _reverseSplit(txn, checkNewer: checkNewer);
      case TransactionType.calibration:
        await _reverseCalibration(txn);
    }
  }

  Future<double> _applyCalibrationReplay(TransactionRow txn) async {
    final holdingId = txn.holdingId ?? txn.cashTargetId;
    if (holdingId == null) throw ArgumentError('校准流水缺少持仓');
    final holding = await _getHolding(holdingId);
    final type = AssetType.fromStorage(holding.assetType);
    final isLiability = type == AssetType.liability;
    if (!type.isAmountBased && !isLiability) {
      throw ArgumentError('校准流水对应的持仓不支持余额校准');
    }
    final balanceDelta = txn.quantity ?? 0.0;
    final nextBalance = holding.quantity + balanceDelta;
    if (nextBalance < -1e-6) {
      throw ArgumentError('当前余额不足以回放该笔余额校准');
    }
    final oldCost = isLiability ? 0.0 : effectiveCostOf(holding);
    var nextCost = oldCost;
    var costDelta = 0.0;
    if (!isLiability && txn.costMoved) {
      final requested = txn.costMovedAmount ?? balanceDelta;
      nextCost = (oldCost + requested).clamp(0.0, double.infinity);
      costDelta = nextCost - oldCost;
    }
    await _updateHolding(
      holding,
      quantity: nextBalance < 0 ? 0.0 : nextBalance,
      costPrice: isLiability ? holding.costPrice : nextCost,
      markCostRecorded: !isLiability,
    );
    return costDelta;
  }

  Future<void> _reverseCalibration(TransactionRow txn) async {
    final holdingId = txn.holdingId ?? txn.cashTargetId;
    if (holdingId == null) throw ArgumentError('校准流水缺少持仓');
    final holding = await _getHolding(holdingId);
    final type = AssetType.fromStorage(holding.assetType);
    final isLiability = type == AssetType.liability;
    if (!type.isAmountBased && !isLiability) {
      throw ArgumentError('校准流水对应的持仓不支持余额回滚');
    }
    final balanceDelta = txn.quantity ?? 0.0;
    final restoredBalance = holding.quantity - balanceDelta;
    if (restoredBalance < -1e-6) {
      throw ArgumentError('当前余额不足以撤销该笔余额校准');
    }
    final costDelta = txn.costMoved ? (txn.costMovedAmount ?? 0.0) : 0.0;
    final restoredCost = isLiability
        ? holding.costPrice
        : (effectiveCostOf(holding) - costDelta).clamp(0.0, double.infinity);
    await _updateHolding(
      holding,
      quantity: restoredBalance < 0 ? 0.0 : restoredBalance,
      costPrice: restoredCost,
      markCostRecorded: !isLiability,
    );
  }

  Future<void> _reverseBuy(TransactionRow txn, {required bool checkNewer}) async {
    final holdingId = txn.holdingId;
    if (holdingId == null) throw ArgumentError('买入流水缺少持仓');
    final holding = await _getHolding(holdingId);

    // Moving average can only be reversed when this is the latest
    // transaction of the holding.
    final newer = checkNewer && await _dao.hasNewerTransaction(holdingId, txn);
    if (newer) {
      throw ArgumentError('该持仓存在更晚的交易，请先删除更晚的流水');
    }
    final qty = txn.quantity ?? 0;
    if (qty <= 0) throw ArgumentError('买入流水数量无效');
    // Internal (redemption-funded) and cash-funded buys add only the
    // principal that travelled, recorded in [costMovedAmount] at write time
    // — the full amount re-books unrealized gain as principal, so undo
    // exactly what was added, never `amount`. An unbudgeted buy (no funding
    // leg) adds the full amount and carries no moved cost, so it keeps the
    // amount rule.
    final basis = (txn.internalMove || txn.cashSourceId != null)
        ? (txn.costMovedAmount ?? txn.amount)
        : txn.amount;
    if (qty > holding.quantity + (checkNewer ? 0 : 1e-9)) {
      throw ArgumentError('当前持仓数量不足，无法撤销该买入');
    }
    if (AssetType.fromStorage(holding.assetType).isAmountBased) {
      await _applyCashMove(
        holdingId,
        -txn.amount,
        invested: true,
        costCredit: -basis,
      );
    } else {
      final newQty = (holding.quantity - qty).clamp(0.0, double.infinity);
      // A full reversal keeps the unit cost (same invariant as a full
      // sell-out) so realized gains stay computable.
      final cost = newQty == 0
          ? holding.costPrice
          : (holding.quantity * holding.costPrice - basis) / newQty;
      await _updateHolding(holding, quantity: newQty, costPrice: cost < 0 ? 0.0 : cost);
    }
    if (txn.cashSourceId != null) {
      // Restore the exact principal removed by the original buy. The cash
      // balance may include gains, so its moved principal can be smaller
      // than the amount refunded. Legacy rows without a recorded amount
      // retain the previous full-amount fallback.
      await _applyCashMove(txn.cashSourceId, txn.amount,
          invested: true, costCredit: txn.costMovedAmount);
    }
  }

  Future<void> _reverseSell(TransactionRow txn, {required bool checkNewer}) async {
    final holdingId = txn.holdingId;
    if (holdingId == null) throw ArgumentError('卖出流水缺少持仓');
    final holding = await _getHolding(holdingId);
    if (checkNewer && await _dao.hasNewerTransaction(holdingId, txn)) {
      throw ArgumentError('该持仓存在更晚的交易，请先删除更晚的流水');
    }
    final qty = txn.quantity ?? 0;
    // An internal redemption recorded on an amount-based holding itself
    // debited its balance *and* invested; reversing must restore both,
    // otherwise the balance comes back while the principal stays short — a
    // phantom gain of the moved cost. Ordinary sells of share-based
    // holdings never touch `costPrice`. Legacy rows without
    // [TransactionRow.costMovedAmount] keep the old behaviour.
    final type = AssetType.fromStorage(holding.assetType);
    final restoreInvested = type.isAmountBased &&
        txn.internalMove &&
        txn.costMovedAmount != null;
    await _updateHolding(
      holding,
      quantity: holding.quantity + qty,
      costPrice: restoreInvested
          ? effectiveCostOf(holding) + txn.costMovedAmount!
          : holding.costPrice,
      markCostRecorded: restoreInvested,
    );
    if (txn.cashTargetId != null) {
      // Reverse the credit exactly as it was written: full proceeds off the
      // balance, sold principal off the invested amount (see [_applySell]).
      final credit = txn.costMovedAmount;
      await _applyCashMove(
        txn.cashTargetId,
        -txn.amount,
        invested: true,
        costCredit: credit == null ? null : -credit,
      );
    }
  }

  /// Reverses a split. A split rescales quantity AND unit cost, and every
  /// later trade of the holding was recorded at the post-split scale —
  /// deleting a non-latest split would silently rescale those later
  /// numbers too. Like a buy reversal, require strict chronological
  /// order first.
  Future<void> _reverseSplit(TransactionRow txn, {required bool checkNewer}) async {
    final holdingId = txn.holdingId;
    if (holdingId == null) throw ArgumentError('折算流水缺少持仓');
    final ratio = txn.amount;
    if (ratio <= 0) throw ArgumentError('折算流水比例无效');
    final newer = checkNewer && await _dao.hasNewerTransaction(holdingId, txn);
    if (newer) {
      throw ArgumentError('该持仓存在更晚的交易，请先删除更晚的流水');
    }
    await _applySplit(holdingId, 1 / ratio);
  }

  /// Reverses a cash dividend. For share-based holdings, reversing after a
  /// later trade or after a dividend that clamped `costPrice` to 0 would
  /// distort unit cost, so enforce chronological order and positive residual
  /// cost before restoring.
  Future<void> _reverseDividend(
    TransactionRow txn, {
    required bool checkNewer,
  }) async {
    final holdingId = txn.holdingId;
    if (holdingId != null) {
      final holding = await _getHolding(holdingId);
      final type = AssetType.fromStorage(holding.assetType);
      if (!type.isAmountBased && type != AssetType.liability) {
        if (checkNewer && await _dao.hasNewerTransaction(holdingId, txn)) {
          throw ArgumentError('该持仓存在更晚的交易，请先删除更晚的流水');
        }
        if (holding.quantity <= 0) {
          throw ArgumentError('该持仓已清仓，请先撤销更晚的卖出流水');
        }
        if (holding.costPrice <= 0 && txn.amount > 0) {
          throw ArgumentError('该笔分红曾使持仓成本归零，无法准确直接撤销');
        }
      }
    }
    await _applyDividend(txn.holdingId, -txn.amount, txn.cashTargetId);
  }
}
