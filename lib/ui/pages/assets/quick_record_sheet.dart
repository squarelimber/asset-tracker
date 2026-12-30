import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/closed_holding.dart';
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

enum _BuySellPickerSort { recent, value }

typedef _PickedBuySell = ({HoldingRow holding, TransactionRow? repeatBuy});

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
      await showHoldingTransactionDialog(
        parentContext,
        ref,
        shareHoldings.first,
      );
      return;
    }
    final accounts = await ref.read(accountsProvider.future);
    final txns = await ref.read(transactionsProvider.future);
    final rates = await ref.read(cnyRatesProvider.future);
    if (!parentContext.mounted) return;

    final accountNames = {for (final a in accounts) a.id: a.name};
    final shareHoldingsById = {for (final h in shareHoldings) h.id: h};
    final lastTxnAt = <int, DateTime>{};
    final lastBuyByHolding = <int, TransactionRow>{};
    for (final t in txns) {
      final hid = t.holdingId;
      if (hid == null) continue;
      final holding = shareHoldingsById[hid];
      if (holding == null) continue;
      final prev = lastTxnAt[hid];
      if (prev == null || t.occurredAt.isAfter(prev)) {
        lastTxnAt[hid] = t.occurredAt;
      }
      if (t.type == TransactionType.buy.storageName &&
          t.amount > 0 &&
          t.currency.toUpperCase() == holding.currency.toUpperCase()) {
        final prevBuy = lastBuyByHolding[hid];
        if (prevBuy == null || t.occurredAt.isAfter(prevBuy.occurredAt)) {
          lastBuyByHolding[hid] = t;
        }
      }
    }

    final picked = await showModalBottomSheet<_PickedBuySell>(
      context: parentContext,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _BuySellHoldingPickerSheet(
        holdings: shareHoldings,
        accountNames: accountNames,
        lastTxnAt: lastTxnAt,
        lastBuyByHolding: lastBuyByHolding,
        rates: rates,
        hidden: ref.read(hideAmountsProvider),
      ),
    );
    if (picked == null || !parentContext.mounted) return;

    final repeat = picked.repeatBuy;
    if (repeat != null) {
      final h = picked.holding;
      final unitPrice = h.latestPrice > 0
          ? h.latestPrice
          : (repeat.price != null && repeat.price! > 0 ? repeat.price! : null);
      final estimatedQty = (unitPrice != null && unitPrice > 0)
          ? repeat.amount / unitPrice
          : repeat.quantity;
      await showHoldingTransactionDialog(
        parentContext,
        ref,
        h,
        initialType: TransactionType.buy,
        initialPrice: unitPrice,
        initialQuantity: estimatedQty,
        initialAmount: repeat.amount,
        initialCashSourceId: repeat.cashSourceId,
        initialExternalFunding: repeat.cashSourceId == null,
      );
      return;
    }
    await showHoldingTransactionDialog(parentContext, ref, picked.holding);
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
    await showAccountTransactionDialog(
      parentContext,
      ref,
      accounts.first.id,
      allowAnySource: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final holdings =
        ref.read(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final hasManualNavItems = holdings.any(
      (h) => supportsManualPriceUpdate(h) && !isHoldingClosed(h),
    );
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
                subtitle: hasManualNavItems
                    ? '余额对账 · 理财净值批量更新'
                    : '银行卡/活期/信用卡对账',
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

class _BuySellHoldingPickerSheet extends StatefulWidget {
  const _BuySellHoldingPickerSheet({
    required this.holdings,
    required this.accountNames,
    required this.lastTxnAt,
    required this.lastBuyByHolding,
    required this.rates,
    required this.hidden,
  });

  final List<HoldingRow> holdings;
  final Map<int, String> accountNames;
  final Map<int, DateTime> lastTxnAt;
  final Map<int, TransactionRow> lastBuyByHolding;
  final Map<String, double> rates;
  final bool hidden;

  @override
  State<_BuySellHoldingPickerSheet> createState() =>
      _BuySellHoldingPickerSheetState();
}

class _BuySellHoldingPickerSheetState
    extends State<_BuySellHoldingPickerSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  _BuySellPickerSort _sort = _BuySellPickerSort.recent;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  double _cnyValue(HoldingRow h) {
    final unit = h.latestPrice > 0 ? h.latestPrice : h.costPrice;
    final ccy = h.currency.toUpperCase();
    final rate = isFxLinked(h) || ccy == 'CNY'
        ? 1.0
        : (widget.rates[ccy] ?? 1.0);
    return h.quantity * unit * rate;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final q = _query.trim().toLowerCase();
    final filtered = widget.holdings.where((h) {
      if (q.isEmpty) return true;
      final acc = (widget.accountNames[h.accountId] ?? '').toLowerCase();
      final sym = (h.symbol ?? '').toLowerCase();
      return h.name.toLowerCase().contains(q) ||
          sym.contains(q) ||
          acc.contains(q);
    }).toList();

    filtered.sort((a, b) {
      final aClosed = isHoldingClosed(a);
      final bClosed = isHoldingClosed(b);
      if (aClosed != bClosed) return aClosed ? 1 : -1;
      if (_sort == _BuySellPickerSort.recent) {
        final ta = widget.lastTxnAt[a.id];
        final tb = widget.lastTxnAt[b.id];
        if (ta != null && tb != null) {
          final cmp = tb.compareTo(ta);
          if (cmp != 0) return cmp;
        } else if (ta != null || tb != null) {
          return ta != null ? -1 : 1;
        }
      }
      final valCmp = _cnyValue(b).compareTo(_cnyValue(a));
      if (valCmp != 0) return valCmp;
      return a.name.compareTo(b.name);
    });

    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择要记录买卖的标的',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  SegmentedButton<_BuySellPickerSort>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      textStyle: WidgetStatePropertyAll(
                        TextStyle(fontSize: 11),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(
                        value: _BuySellPickerSort.recent,
                        label: Text('最近'),
                      ),
                      ButtonSegment(
                        value: _BuySellPickerSort.value,
                        label: Text('市值'),
                      ),
                    ],
                    selected: {_sort},
                    onSelectionChanged: (s) => setState(() => _sort = s.first),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s2),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: '搜索标的、代码或账户',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
              ),
            ),
            Flexible(
              child: filtered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(T.s5),
                      child: Center(
                        child: Text(
                          '未找到匹配标的',
                          style: palette.label(size: 13, color: palette.text3),
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: palette.borderSoft),
                      itemBuilder: (ctx, i) {
                        final h = filtered[i];
                        final closed = isHoldingClosed(h);
                        final lastBuy = widget.lastBuyByHolding[h.id];
                        final subParts = <String>[
                          ?widget.accountNames[h.accountId],
                          if (h.symbol != null && h.symbol!.isNotEmpty)
                            h.symbol!,
                          if (closed) '已清仓',
                        ];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            h.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: closed ? palette.text3 : palette.text1,
                            ),
                          ),
                          subtitle: Text(
                            subParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: palette.label(
                              size: 11,
                              color: palette.text3,
                            ),
                          ),
                          trailing: lastBuy != null
                              ? TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                  ),
                                  onPressed: () => Navigator.of(
                                    ctx,
                                  ).pop((holding: h, repeatBuy: lastBuy)),
                                  child: Text(
                                    widget.hidden
                                        ? '快捷复购'
                                        : '复购 ${Formats.money(lastBuy.amount, lastBuy.currency)}',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                )
                              : const Icon(Icons.chevron_right, size: 18),
                          onTap: () => Navigator.of(
                            ctx,
                          ).pop((holding: h, repeatBuy: null)),
                        );
                      },
                    ),
            ),
          ],
        ),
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
