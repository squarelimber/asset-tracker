import '../../core/enums.dart';
import '../../data/database.dart';

bool isTransferRecord(TransactionRow transaction) =>
    transaction.type == TransactionType.transferIn.storageName ||
    transaction.type == TransactionType.transferOut.storageName;

bool _isAmountAsset(HoldingRow? holding) =>
    holding != null &&
    AssetType.values.any(
      (type) => type.storageName == holding.assetType && type.isAmountBased,
    );

bool _isLiability(HoldingRow? holding) =>
    holding != null && holding.assetType == AssetType.liability.storageName;

/// A transfer from a balance asset into a liability is a repayment.
/// Both endpoints are required to distinguish it from borrowing or a transfer.
({HoldingRow source, HoldingRow target, String label})? repaymentOf(
  TransactionRow transaction,
  HoldingRow? source,
  HoldingRow? target,
) {
  if (!isTransferRecord(transaction)) return null;
  if (!_isAmountAsset(source) || !_isLiability(target)) return null;
  return (
    source: source!,
    target: target!,
    // The holding type is shared by credit cards and other debt.
    label: target.name.contains('信用卡') ? '信用卡还款' : '还款',
  );
}

/// A transfer from a liability into a balance asset is a borrowing / cash advance.
({HoldingRow source, HoldingRow target, String label})? borrowingOf(
  TransactionRow transaction,
  HoldingRow? source,
  HoldingRow? target,
) {
  if (!isTransferRecord(transaction)) return null;
  if (!_isLiability(source) || !_isAmountAsset(target)) return null;
  return (source: source!, target: target!, label: '借款');
}

/// Normalized presentation for any transfer/repayment/borrowing record,
/// optionally anchored to a viewer holding set or viewer account.
class TransferPresentation {
  const TransferPresentation({
    required this.label,
    required this.direction,
    required this.isNeutral,
    required this.isRepayment,
    required this.isBorrowing,
    required this.sourceFieldLabel,
    required this.targetFieldLabel,
    required this.counterpartySummary,
  });

  final String label;

  /// `-1` outgoing from viewer, `+1` incoming to viewer, `0` neutral/internal/global.
  final int direction;
  final bool isNeutral;
  final bool isRepayment;
  final bool isBorrowing;
  final String sourceFieldLabel;
  final String targetFieldLabel;
  final String? counterpartySummary;
}

TransferPresentation? describeTransfer(
  TransactionRow transaction, {
  required HoldingRow? source,
  required HoldingRow? target,
  Set<int>? viewerHoldingIds,
  int? viewerAccountId,
}) {
  if (!isTransferRecord(transaction)) return null;

  final repayment = repaymentOf(transaction, source, target);
  if (repayment != null) {
    return TransferPresentation(
      label: repayment.label,
      direction: 0,
      isNeutral: true,
      isRepayment: true,
      isBorrowing: false,
      sourceFieldLabel: '资金来源',
      targetFieldLabel: '还款账户',
      counterpartySummary:
          '资金来源：${repayment.source.name} · 还款账户：${repayment.target.name}',
    );
  }

  final borrowing = borrowingOf(transaction, source, target);
  if (borrowing != null) {
    return TransferPresentation(
      label: borrowing.label,
      direction: 0,
      isNeutral: true,
      isRepayment: false,
      isBorrowing: true,
      sourceFieldLabel: '借款账户',
      targetFieldLabel: '入账账户',
      counterpartySummary:
          '借款账户：${borrowing.source.name} · 入账账户：${borrowing.target.name}',
    );
  }

  final summary = (source != null && target != null)
      ? '${source.name} → ${target.name}'
      : source != null
      ? '来源：${source.name}'
      : target != null
      ? '去向：${target.name}'
      : null;

  // Perspective by specific holding(s) (e.g. HoldingDetailSheet / InstrumentDetailPage)
  if (viewerHoldingIds != null && viewerHoldingIds.isNotEmpty) {
    final isSource =
        transaction.cashSourceId != null &&
        viewerHoldingIds.contains(transaction.cashSourceId);
    final isTarget =
        transaction.cashTargetId != null &&
        viewerHoldingIds.contains(transaction.cashTargetId);
    if (isSource && isTarget) {
      return TransferPresentation(
        label: '内部划转',
        direction: 0,
        isNeutral: true,
        isRepayment: false,
        isBorrowing: false,
        sourceFieldLabel: '来源',
        targetFieldLabel: '去向',
        counterpartySummary: summary,
      );
    }
    if (isSource) {
      return TransferPresentation(
        label: '转出',
        direction: -1,
        isNeutral: false,
        isRepayment: false,
        isBorrowing: false,
        sourceFieldLabel: '来源',
        targetFieldLabel: '去向',
        counterpartySummary: target != null ? '去向：${target.name}' : summary,
      );
    }
    if (isTarget) {
      return TransferPresentation(
        label: '转入',
        direction: 1,
        isNeutral: false,
        isRepayment: false,
        isBorrowing: false,
        sourceFieldLabel: '来源',
        targetFieldLabel: '去向',
        counterpartySummary: source != null ? '来源：${source.name}' : summary,
      );
    }
  }

  // Perspective by account (e.g. AccountDetailPage)
  if (viewerAccountId != null) {
    final sourceInAccount = source?.accountId == viewerAccountId;
    final targetInAccount = target?.accountId == viewerAccountId;
    final directionKnown =
        source != null && target != null && (sourceInAccount || targetInAccount);
    if (sourceInAccount && targetInAccount) {
      return TransferPresentation(
        label: '账户内转账',
        direction: 0,
        isNeutral: true,
        isRepayment: false,
        isBorrowing: false,
        sourceFieldLabel: '来源',
        targetFieldLabel: '去向',
        counterpartySummary: summary,
      );
    }
    if (directionKnown && sourceInAccount != targetInAccount) {
      return TransferPresentation(
        label: targetInAccount ? '转入' : '转出',
        direction: targetInAccount ? 1 : -1,
        isNeutral: false,
        isRepayment: false,
        isBorrowing: false,
        sourceFieldLabel: '来源',
        targetFieldLabel: '去向',
        counterpartySummary: summary,
      );
    }
  }

  // Global ledger / details view (no single viewer perspective)
  return TransferPresentation(
    label: '转账',
    direction: 0,
    isNeutral: true,
    isRepayment: false,
    isBorrowing: false,
    sourceFieldLabel: '来源',
    targetFieldLabel: '去向',
    counterpartySummary: summary,
  );
}
