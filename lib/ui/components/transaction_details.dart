import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/providers.dart';
import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../data/database.dart';
import '../pages/holdings/open_holding_details.dart';
import '../tokens.dart';
import 'transaction_correction_dialog.dart';
import 'transaction_presentation.dart';

/// Shows the values recorded on this transaction, without deriving missing
/// prices or quantities from the current holding.
enum _TransactionAction { editDate, correct }

Future<void> showTransactionDetails(
  BuildContext context,
  TransactionRow transaction, {
  Future<void> Function()? onEditDate,
}) async {
  final action = await showModalBottomSheet<_TransactionAction>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _TransactionDetails(
      transaction: transaction,
      canEditDate: onEditDate != null,
    ),
  );
  if (!context.mounted) return;
  if (action == _TransactionAction.editDate && onEditDate != null) {
    await onEditDate();
  } else if (action == _TransactionAction.correct) {
    await showTransactionCorrectionDialog(context, transaction);
  }
}

class _TransactionDetails extends ConsumerWidget {
  const _TransactionDetails({
    required this.transaction,
    required this.canEditDate,
  });

  final TransactionRow transaction;
  final bool canEditDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hide = ref.watch(hideAmountsProvider);
    final holdings =
        ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final accounts =
        ref.watch(accountsProvider).valueOrNull ?? const <AccountRow>[];
    HoldingRow? findHolding(int? id) {
      for (final holding in holdings) {
        if (holding.id == id) return holding;
      }
      return null;
    }

    String? accountName(int id) {
      for (final account in accounts) {
        if (account.id == id) return account.name;
      }
      return null;
    }

    final type = TransactionType.fromStorage(transaction.type);
    final transfer = describeTransfer(
      transaction,
      source: findHolding(transaction.cashSourceId),
      target: findHolding(transaction.cashTargetId),
    );
    final product = findHolding(transaction.holdingId);
    final isAmountBased =
        product != null &&
        AssetType.values.any(
          (type) => type.storageName == product.assetType && type.isAmountBased,
        );
    String? counterparty(int? id) {
      final holding = findHolding(id);
      if (holding == null) return null;
      final account = accountName(holding.accountId);
      return account == null ? holding.name : '$account / ${holding.name}';
    }

    final (counterpartyLabel, counterpartyId) = switch (type) {
      TransactionType.buy => ('扣款来源', transaction.cashSourceId),
      TransactionType.sell ||
      TransactionType.dividend ||
      TransactionType.income => ('入账', transaction.cashTargetId),
      TransactionType.expense => ('扣款', transaction.cashTargetId),
      _ => (null, null),
    };
    final note = transaction.note?.trim();
    final srcField = transfer?.sourceFieldLabel ?? '来源';
    final tgtField = transfer?.targetFieldLabel ?? '去向';
    final inferredFee =
        !isAmountBased &&
            (type == TransactionType.buy || type == TransactionType.sell) &&
            transaction.quantity != null &&
            transaction.price != null &&
            transaction.quantity! > 0 &&
            transaction.price! > 0
        ? (type == TransactionType.buy
              ? transaction.amount - transaction.quantity! * transaction.price!
              : transaction.quantity! * transaction.price! - transaction.amount)
        : 0.0;
    final hasFee = inferredFee.isFinite && inferredFee > 0.005;
    final rows = <(String, String)>[
      ('交易类型', transfer?.label ?? type.label),
      (
        '交易时间',
        DateFormat('yyyy-MM-dd HH:mm').format(transaction.occurredAt.toLocal()),
      ),
      if (product != null) ('产品', product.name),
      if (accountName(transaction.accountId) case final name?) ('账户', name),
      if (counterpartyLabel != null)
        if (counterparty(counterpartyId) case final name?)
          (counterpartyLabel, name),
      if (transfer != null) ...[
        if (counterparty(transaction.cashSourceId) case final name?)
          (srcField, name),
        if (counterparty(transaction.cashTargetId) case final name?)
          (tgtField, name),
      ],
      if (!isAmountBased && type != TransactionType.calibration) ...[
        if (transaction.price case final price?)
          ('成交价', hide ? '****' : Formats.plainNum(price, decimals: 6)),
        if (transaction.quantity case final quantity?)
          ('数量', hide ? '****' : Formats.plainNum(quantity, decimals: 6)),
        if (hasFee)
          (
            '手续费',
            hide ? '****' : Formats.money(inferredFee, transaction.currency),
          ),
      ],
      if (type == TransactionType.split)
        (
          '折算比例',
          hide
              ? '****'
              : '×${Formats.plainNum(transaction.amount, decimals: 6)}',
        )
      else if (type == TransactionType.calibration) ...[
        (
          '变动金额',
          hide
              ? '****'
              : '${(transaction.quantity ?? transaction.amount) >= 0 ? '+' : '-'}${Formats.money(transaction.amount, transaction.currency)}',
        ),
        if (transaction.price case final balance?)
          ('校准后余额', hide ? '****' : Formats.money(balance, transaction.currency)),
      ] else
        (
          hasFee
              ? (type == TransactionType.sell ? '实收净额' : '实际扣款')
              : '金额',
          hide
              ? '****'
              : Formats.money(transaction.amount, transaction.currency),
        ),
      if (note != null && note.isNotEmpty) ('备注', note),
    ];
    final links = <String, int>{
      if (product != null) '产品': product.id,
      if (counterpartyLabel != null && counterpartyId != null)
        counterpartyLabel: counterpartyId,
      if (transfer != null) ...{
        srcField: ?transaction.cashSourceId,
        tgtField: ?transaction.cashTargetId,
      },
    };
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(T.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '交易详情',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Wrap(
                spacing: T.s2,
                children: [
                  if (type != TransactionType.calibration &&
                      !(transaction.redemptionGroup?.startsWith('repay:') ??
                          false))
                    TextButton.icon(
                      onPressed: () =>
                          Navigator.pop(context, _TransactionAction.correct),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('更正交易'),
                    ),
                  if (canEditDate &&
                      !(transaction.redemptionGroup?.startsWith('repay:') ??
                          false))
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(context, _TransactionAction.editDate),
                      child: const Text('修改日期'),
                    ),
                ],
              ),
              for (final (label, value) in rows)
                _row(context, label, value, links[label]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String value,
    int? holdingId,
  ) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: T.s2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 80, child: Text(label, style: context.palette.label(size: 13))),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: context.palette.mono(size: 13),
            ),
          ),
          if (holdingId != null)
            Icon(Icons.chevron_right, size: 18, color: context.palette.text3),
        ],
      ),
    );
    return holdingId == null
        ? row
        : InkWell(
            onTap: () => openHoldingDetails(context, holdingId),
            child: row,
          );
  }
}
