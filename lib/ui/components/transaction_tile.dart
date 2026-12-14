import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../core/history_sync.dart';
import '../../data/database.dart';
import '../tokens.dart';
import 'terminal_card.dart';
import 'transaction_details.dart';

/// One transaction row, shared by the holding detail sheet and the unified
/// transaction history page.
///
/// [holdingName] / [accountName] / [counterpartyText] are optional context
/// lines shown in the subtitle (the holding sheet omits them, the history
/// page fills them in, e.g. counterparty "扣款来源：天天宝").
class TransactionTile extends ConsumerWidget {
  const TransactionTile({
    super.key,
    required this.txn,
    this.costPrice,
    this.holdingName,
    this.accountName,
    this.counterpartyText,
    this.repaymentLabel,
    this.overrideLabel,
    this.transferDirection,
    this.neutralTransfer = false,
    this.onEditDate,
  });

  final TransactionRow txn;
  final double? costPrice;
  final String? holdingName;
  final String? accountName;
  final String? counterpartyText;
  final String? repaymentLabel;
  final String? overrideLabel;

  /// Optional viewer-relative direction for transfers: `-1` out, `0` neutral, `+1` in.
  final int? transferDirection;
  final bool neutralTransfer;
  final Future<void> Function()? onEditDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = TransactionType.fromStorage(txn.type);
    final hide = ref.watch(hideAmountsProvider);
    final isCalibration = type == TransactionType.calibration;
    final calibrationDelta = isCalibration ? (txn.quantity ?? txn.amount) : 0.0;
    final isNeutral =
        repaymentLabel != null ||
        neutralTransfer ||
        transferDirection == 0 ||
        type == TransactionType.split ||
        (isCalibration && calibrationDelta == 0);
    final isIn = transferDirection != null
        ? transferDirection! > 0
        : isCalibration
        ? calibrationDelta >= 0
        : (type == TransactionType.buy ||
              type == TransactionType.transferIn ||
              type == TransactionType.income ||
              type == TransactionType.dividend);
    final isSplit = type == TransactionType.split;
    final color = isNeutral
        ? context.palette.text3
        : context.palette.changeColor(isIn ? 1 : -1);
    final displayLabel = repaymentLabel ?? overrideLabel ?? type.label;
    final displayIcon = repaymentLabel != null
        ? Icons.payments_outlined
        : transferDirection != null
        ? (transferDirection == 0
              ? Icons.swap_horiz
              : (transferDirection! > 0
                    ? Icons.south_west
                    : Icons.north_east))
        : type.icon;
    final realized =
        type == TransactionType.sell &&
            !txn.internalMove &&
            costPrice != null &&
            txn.quantity != null &&
            txn.price != null
        ? (txn.price! - costPrice!) * txn.quantity!
        : null;
    // Built with plain statements: the null-aware element syntax the
    // analyzer suggests does not parse on the pinned Dart SDK (see
    // AGENTS.md pitfall 2).
    final subtitleParts = <String>[Formats.dateTime(txn.occurredAt.toLocal())];
    if (holdingName != null) subtitleParts.add(holdingName!);
    if (counterpartyText != null) subtitleParts.add(counterpartyText!);
    if (accountName != null) subtitleParts.add(accountName!);
    if (realized != null) {
      subtitleParts.add(
        hide
            ? '落袋 ****'
            : '落袋 ${realized >= 0 ? '+' : ''}${Formats.money(realized, txn.currency)}',
      );
    }
    return TerminalCard(
      padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: 8),
      margin: EdgeInsets.zero,
      onTap: () =>
          showTransactionDetails(context, txn, onEditDate: onEditDate),
      child: Row(
        children: [
          Icon(
            displayIcon,
            size: 17,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.palette.mono(
                    size: 12.5,
                    weight: FontWeight.w600,
                    color: context.palette.text1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitleParts.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.palette.mono(
                    size: 11,
                    color: context.palette.text3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: T.s2),
          Text(
            hide
                ? '****'
                : isSplit
                ? '×${Formats.smartNum(txn.amount)}'
                : '${isNeutral ? '' : (isIn ? '+' : '-')}${Formats.money(txn.amount, txn.currency)}',
            textAlign: TextAlign.end,
            style: context.palette.mono(
              size: 12.5,
              weight: FontWeight.w600,
              color: color,
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 26, height: 28),
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.delete_outline,
              size: 16,
              color: context.palette.text3,
            ),
            tooltip: '删除流水（自动回滚持仓）',
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('删除流水'),
                  content: const Text('删除后持仓会自动回滚到该笔交易前的状态。'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: context.palette.up,
                      ),
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('删除'),
                    ),
                  ],
                ),
              );
              if (ok != true || !context.mounted) return;
              final messenger = ScaffoldMessenger.maybeOf(context);
              final errorFill = context.palette.errorFill;
              final txnService = ref.read(transactionServiceProvider);
              final dao = ref.read(daoProvider);
              final result = await txnService.remove(txn.id);
              if (result.ok) {
                await dao.setSetting(historySyncDirtyKey, historyDirtySet);
              }
              if (messenger?.mounted != true) return;
              messenger!.showSnackBar(
                SnackBar(
                  content: Text(
                    result.ok ? '已删除并回滚' : (result.message ?? '删除失败'),
                  ),
                  backgroundColor: result.ok ? null : errorFill,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
