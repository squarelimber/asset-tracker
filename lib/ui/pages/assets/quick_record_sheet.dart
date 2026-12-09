import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../data/database.dart';
import '../../tokens.dart';
import '../holdings/holding_dialogs.dart';
import '../transaction_dialogs.dart';
import 'balance_calibration_sheet.dart';

/// Center `[+]` quick-record 4-action sheet ("记一笔").
Future<void> showQuickRecordSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) => _QuickRecordSheet(parentContext: context, ref: ref),
  );
}

class _QuickRecordSheet extends StatelessWidget {
  const _QuickRecordSheet({required this.parentContext, required this.ref});

  final BuildContext parentContext;
  final WidgetRef ref;

  Future<void> _openBuySell(BuildContext sheetCtx) async {
    Navigator.of(sheetCtx).pop();
    final holdings = await ref.read(holdingsProvider.future);
    if (!parentContext.mounted) return;
    final shareHoldings = holdings.where((h) {
      if (h.archived) return false;
      final t = AssetType.fromStorage(h.assetType);
      return !t.isAmountBased && t != AssetType.liability;
    }).toList();
    if (shareHoldings.isEmpty) {
      await showAddHoldingDialog(parentContext, ref);
      return;
    }
    if (shareHoldings.length == 1) {
      await showHoldingTransactionDialog(parentContext, ref, shareHoldings.first);
      return;
    }
    final picked = await showModalBottomSheet<HoldingRow>(
      context: parentContext,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
        children: [
          Text(
            '选择要记录买卖的标的',
            style: Theme.of(ctx).textTheme.titleMedium,
          ),
          const SizedBox(height: T.s2),
          for (final h in shareHoldings)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(h.name),
              subtitle: h.symbol == null || h.symbol!.isEmpty
                  ? null
                  : Text(h.symbol!),
              onTap: () => Navigator.of(ctx).pop(h),
            ),
        ],
      ),
    );
    if (picked != null && parentContext.mounted) {
      await showHoldingTransactionDialog(parentContext, ref, picked);
    }
  }

  Future<void> _openTransfer(BuildContext sheetCtx) async {
    Navigator.of(sheetCtx).pop();
    final accounts = await ref.read(accountsProvider.future);
    if (!parentContext.mounted) return;
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(parentContext).showSnackBar(
        const SnackBar(content: Text('请先在资产页添加一个账户')),
      );
      return;
    }
    if (accounts.length == 1) {
      await showAccountTransactionDialog(parentContext, ref, accounts.first.id);
      return;
    }
    final picked = await showModalBottomSheet<AccountRow>(
      context: parentContext,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
        children: [
          Text('选择发起转账/还款的账户', style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(height: T.s2),
          for (final a in accounts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(a.name),
              onTap: () => Navigator.of(ctx).pop(a),
            ),
        ],
      ),
    );
    if (picked != null && parentContext.mounted) {
      await showAccountTransactionDialog(parentContext, ref, picked.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '记一笔',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.text1,
            ),
          ),
          const SizedBox(height: T.s3),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: T.s2,
            crossAxisSpacing: T.s2,
            childAspectRatio: 1.85,
            children: [
              _QuickActionTile(
                icon: Icons.swap_horiz,
                iconColor: palette.up,
                title: '买入 / 卖出',
                subtitle: '股票、ETF、基金申赎',
                onTap: () => _openBuySell(context),
              ),
              _QuickActionTile(
                icon: Icons.tune,
                iconColor: palette.accent,
                title: '余额校准',
                subtitle: '银行卡/活期/信用卡对账',
                onTap: () {
                  Navigator.of(context).pop();
                  showBalanceCalibrationSheet(parentContext);
                },
              ),
              _QuickActionTile(
                icon: Icons.compare_arrows,
                iconColor: palette.down,
                title: '转账 / 还款',
                subtitle: '跨账户划转与还信用卡',
                onTap: () => _openTransfer(context),
              ),
              _QuickActionTile(
                icon: Icons.add_circle_outline,
                iconColor: palette.text1,
                title: '新增持仓',
                subtitle: '输入代码自动匹配名称',
                onTap: () {
                  Navigator.of(context).pop();
                  showAddHoldingDialog(parentContext, ref);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rCard),
        side: BorderSide(color: palette.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(T.rCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(T.s3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Icon(icon, size: 17, color: iconColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: palette.text1,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: palette.label(size: 11, color: palette.text3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
