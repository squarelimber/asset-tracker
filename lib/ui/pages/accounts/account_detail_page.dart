import 'package:flutter/material.dart' hide DataRow;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/closed_holding.dart';
import '../../../domain/holding_cost.dart';
import '../../../domain/instrument_registry.dart';
import '../../../domain/tracking_series.dart';
import '../../components/data_row.dart';
import '../../components/delta_text.dart';
import '../../components/empty_state.dart';
import '../../components/error_state.dart';
import '../../components/section_header.dart';
import '../../components/status_chip.dart';
import '../../components/terminal_card.dart';
import '../../components/tracking_charts.dart';
import '../../components/transaction_details.dart';
import '../../components/transaction_presentation.dart';
import '../../tokens.dart';
import '../assets/instrument_detail_page.dart';
import '../transaction_dialogs.dart';

/// Account detail page: holdings + transactions of one account.
class AccountDetailPage extends ConsumerWidget {
  const AccountDetailPage({super.key, required this.accountId});

  final int accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider(accountId));
    final holdings = ref.watch(holdingsByAccountProvider(accountId));
    final txns = ref.watch(transactionsByAccountProvider(accountId));
    final allHoldings =
        ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final accounts =
        ref.watch(accountsProvider).valueOrNull ?? const <AccountRow>[];
    final holdingsById = {for (final h in allHoldings) h.id: h};
    final accountNames = {for (final a in accounts) a.id: a.name};

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: account.when(
            data: (a) => Text(a?.name ?? '账户'),
            loading: () => const Text('账户'),
            error: (_, _) => const Text('账户'),
          ),
          actions: [
            IconButton(
              tooltip: '记流水',
              icon: const Icon(Icons.edit_note),
              onPressed: () =>
                  showAccountTransactionDialog(context, ref, accountId),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: '持仓'),
              Tab(text: '交易流水'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            RefreshIndicator(
              onRefresh: () async =>
                  ref.invalidate(holdingsByAccountProvider(accountId)),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(T.s3),
                children: [
                  holdings.when(
                    data: (list) => list.isEmpty
                        ? const EmptyState(message: '暂无持仓')
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _AccountTrackingCard(
                                accountHoldings: list,
                                allAccountHoldingIds: {
                                  for (final h in list) h.id,
                                  for (final h in allHoldings)
                                    if (h.accountId == accountId) h.id,
                                },
                              ),
                              const SizedBox(height: T.s2),
                              for (final h in list) ...[
                                _HoldingRow(h: h),
                                const SizedBox(height: T.s1),
                              ],
                            ],
                          ),
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => ErrorState(
                      message: '持仓加载失败，请重试',
                      onRetry: () =>
                          ref.invalidate(holdingsByAccountProvider(accountId)),
                    ),
                  ),
                ],
              ),
            ),
            RefreshIndicator(
              onRefresh: () async =>
                  ref.invalidate(transactionsByAccountProvider(accountId)),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(T.s3),
                children: [
                  txns.when(
                    data: (list) => list.isEmpty
                        ? const EmptyState(message: '暂无流水')
                        : Column(
                            children: [
                              for (final t in list) ...[
                                _TransactionRow(
                                  txn: t,
                                  accountId: accountId,
                                  holdingsById: holdingsById,
                                  accountNames: accountNames,
                                ),
                              ],
                            ],
                          ),
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => ErrorState(
                      message: '流水加载失败，请重试',
                      onRetry: () => ref.invalidate(
                        transactionsByAccountProvider(accountId),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HoldingRow extends ConsumerWidget {
  const _HoldingRow({required this.h});

  final HoldingRow h;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = AssetType.fromStorage(h.assetType);
    final tradeCosts = ref.watch(holdingTradeCostPricesProvider);
    final unitCost = type.isAmountBased
        ? h.costPrice
        : (tradeCosts[h.id] ?? h.costPrice);
    final isLiability = type == AssetType.liability;
    final marketValue = nativeHoldingValueOf(h);
    final displayCurrency = isFxLinked(h) ? 'CNY' : h.currency;
    final cost = isLiability
        ? 0.0
        : type.isAmountBased
        ? effectiveCostOf(h)
        : h.quantity * unitCost;
    final profit = isLiability ? 0.0 : marketValue - cost;
    final profitPct = cost == 0 ? 0.0 : profit / cost;
    final hide = ref.watch(hideAmountsProvider);
    final closed = isHoldingClosed(h);
    return DataRow(
      title: h.name,
      titleSuffix: closed
          ? StatusChip(closedHoldingLabel(h))
          : (h.archived ? const StatusChip('已归档') : null),
      dimmed: closed || h.archived,
      leading: Icon(type.icon, size: 16, color: context.palette.dataColor(type.color)),
      subtitle: Text(
        isLiability
            ? '负债 · 起始 ${Formats.date(h.purchaseDate ?? h.createdAt)}'
            : type.isAmountBased
            ? '持有 ${Formats.holdingDuration(h.purchaseDate ?? h.createdAt)}'
            : '${h.symbol ?? ''}  ${MarketSource.fromStorage(h.marketSource).label}',
        style: context.palette.label(size: 11, color: context.palette.text3),
      ),
      trailing: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.48,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                hide ? '****' : Formats.money(marketValue, displayCurrency),
                style: context.palette.mono(
                  size: 13,
                  weight: FontWeight.w600,
                  color: isLiability && marketValue > 0
                      ? context.palette.down
                      : context.palette.text1,
                ),
              ),
            ),
            if (isLiability)
              Text(
                marketValue > 0 ? '当前欠款' : '已还清',
                style: context.palette.label(
                  size: 11,
                  color: context.palette.text3,
                ),
              )
            else
              FittedBox(
                fit: BoxFit.scaleDown,
                child: DeltaText(
                  value: profit,
                  text: hide
                      ? '****'
                      : '${profit >= 0 ? '+' : ''}${Formats.money(profit, displayCurrency)} (${Formats.pct(profitPct)})',
                  size: 12,
                ),
              ),
          ],
        ),
      ),
      showChevron: true,
      onTap: () {
        final key = instrumentKeyForHolding(h);
        final router = GoRouter.maybeOf(context);
        if (router != null) {
          router.push(
            Uri(path: '/instrument', queryParameters: {'key': key}).toString(),
          );
          return;
        }
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => InstrumentDetailPage(instrumentKey: key),
          ),
        );
      },
    );
  }
}

class _TransactionRow extends ConsumerWidget {
  const _TransactionRow({
    required this.txn,
    required this.accountId,
    required this.holdingsById,
    required this.accountNames,
  });

  final TransactionRow txn;
  final int accountId;
  final Map<int, HoldingRow> holdingsById;
  final Map<int, String> accountNames;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = TransactionType.fromStorage(txn.type);
    final transfer = describeTransfer(
      txn,
      source: holdingsById[txn.cashSourceId],
      target: holdingsById[txn.cashTargetId],
      viewerAccountId: accountId,
    );
    final isTransfer = transfer != null;
    final neutralTransfer = transfer?.isNeutral ?? false;
    final isSplit = type == TransactionType.split;
    final isCalibration = type == TransactionType.calibration;
    final calibrationDelta = isCalibration ? (txn.quantity ?? txn.amount) : 0.0;
    final isNeutral =
        neutralTransfer || isSplit || (isCalibration && calibrationDelta == 0);
    final isIn = transfer != null
        ? transfer.direction > 0
        : isCalibration
        ? calibrationDelta >= 0
        : type == TransactionType.buy ||
              type == TransactionType.transferIn ||
              type == TransactionType.income ||
              type == TransactionType.dividend;
    final label = transfer?.label ?? type.label;
    final color = isNeutral
        ? context.palette.text2
        : context.palette.changeColor(isIn ? 1 : -1);
    final hide = ref.watch(hideAmountsProvider);
    String? holdingName(int? id) {
      final holding = holdingsById[id];
      if (holding == null) return null;
      final accountName = accountNames[holding.accountId];
      return accountName == null
          ? holding.name
          : '$accountName / ${holding.name}';
    }

    final product = holdingName(txn.holdingId);
    final source = holdingName(txn.cashSourceId);
    final target = holdingName(txn.cashTargetId);
    final targetLabel = switch (type) {
      TransactionType.expense => '扣款',
      TransactionType.income ||
      TransactionType.dividend ||
      TransactionType.sell => '入账',
      _ => transfer?.targetFieldLabel ?? '去向',
    };
    final contextParts = <String>[];
    if (product != null) contextParts.add(product);
    contextParts.addAll([
      if (source != null) '${transfer?.sourceFieldLabel ?? '来源'} $source',
      if (target != null) '$targetLabel $target',
      if (txn.note != null && txn.note!.isNotEmpty) txn.note!,
      Formats.dateTime(txn.occurredAt.toLocal()),
    ]);
    return TerminalCard(
      margin: const EdgeInsets.only(bottom: T.s2),
      padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: T.s2),
      onTap: () => showTransactionDetails(context, txn),
      child: Row(
        children: [
          Icon(
            transfer?.isRepayment == true
                ? Icons.payments_outlined
                : isTransfer && !neutralTransfer
                ? (isIn ? Icons.south_west : Icons.north_east)
                : neutralTransfer
                ? Icons.swap_horiz
                : type.icon,
            size: 16,
            color: color,
          ),
          const SizedBox(width: T.s2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: context.palette.mono(size: 13, color: context.palette.text1)),
                Text(
                  contextParts.join(' · '),
                  style: context.palette.label(size: 11, color: context.palette.text3),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.32,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                hide
                    ? '****'
                    : isSplit
                    ? '×${Formats.smartNum(txn.amount)}'
                    : '${isNeutral ? '' : (isIn ? '+' : '-')}${Formats.money(txn.amount, txn.currency)}',
                style: context.palette.mono(size: 13, weight: FontWeight.w600, color: color),
              ),
            ),
          ),
          Icon(Icons.chevron_right, size: 18, color: context.palette.text3),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline, size: 18),
            tooltip: '删除流水（自动回滚持仓）',
            onPressed: () => _confirmDelete(context, ref),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除流水'),
        content: const Text('删除后会回滚持仓。若为赎回出资，关联的赎回和买入会一起撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.palette.up),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final result = await ref.read(transactionServiceProvider).remove(txn.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.ok ? '已删除并回滚' : (result.message ?? '删除失败')),
        backgroundColor: result.ok ? null : context.palette.errorFill,
      ),
    );
  }
}

class _AccountTrackingCard extends ConsumerStatefulWidget {
  const _AccountTrackingCard({
    required this.accountHoldings,
    required this.allAccountHoldingIds,
  });

  final List<HoldingRow> accountHoldings;
  final Set<int> allAccountHoldingIds;

  @override
  ConsumerState<_AccountTrackingCard> createState() =>
      _AccountTrackingCardState();
}

class _AccountTrackingCardState extends ConsumerState<_AccountTrackingCard> {
  TrackingCurveMode _mode = TrackingCurveMode.netWorth;
  TrackingRange _range = TrackingRange.m3;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hidden = ref.watch(hideAmountsProvider);
    final rates =
        ref.watch(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    final tradeCosts = ref.watch(holdingTradeCostPricesProvider);
    final snapshots =
        ref.watch(snapshotsProvider).valueOrNull ?? const <SnapshotRow>[];
    final txns =
        ref.watch(transactionsProvider).valueOrNull ?? const <TransactionRow>[];

    var totalAssets = 0.0;
    var totalDebt = 0.0;
    var totalCost = 0.0;
    var hasMissingFx = false;
    for (final h in widget.accountHoldings) {
      if (h.archived || h.quantity <= 0) continue;
      final rate = valueRateOfOrNull(h, rates);
      if (rate == null) {
        hasMissingFx = true;
        continue;
      }
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) {
        totalDebt += nativeHoldingValueOf(h) * rate;
      } else if (type.isAmountBased) {
        totalAssets += h.quantity * rate;
        totalCost += effectiveCostOf(h) * costRateOf(h, rates);
      } else {
        final unitCost = tradeCosts[h.id] ?? h.costPrice;
        final unitPrice = h.latestPrice > 0 ? h.latestPrice : unitCost;
        totalAssets += h.quantity * unitPrice * rate;
        totalCost += h.quantity * unitCost * costRateOf(h, rates);
      }
    }
    final netWorth = totalAssets - totalDebt;
    final pnl = totalAssets - totalCost;
    final allPoints = buildHoldingSetTrackingSeries(
      snapshots: snapshots,
      holdingIds: widget.allAccountHoldingIds,
      transactions: txns,
    );
    final sliced = sliceTrackingSeries(allPoints, _range);

    return TerminalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '账户净值 (CNY)',
                      style: palette.label(size: 11, color: palette.text3),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hidden
                          ? Formats.masked()
                          : hasMissingFx && totalAssets == 0 && totalDebt == 0
                          ? '待折算'
                          : Formats.money(netWorth, 'CNY'),
                      style: palette.mono(
                        size: 18,
                        weight: FontWeight.w700,
                        color: palette.text1,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '累计持仓盈亏',
                    style: palette.label(size: 11, color: palette.text3),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hidden
                        ? Formats.masked()
                        : '${pnl >= 0 ? '+' : '-'}${Formats.money(pnl.abs(), 'CNY')}',
                    style: palette.mono(
                      size: 13.5,
                      weight: FontWeight.w600,
                      color: hidden ? palette.text2 : palette.changeColor(pnl),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (totalDebt > 0 || hasMissingFx) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: T.s3,
              runSpacing: 2,
              children: [
                if (totalDebt > 0)
                  Text(
                    hidden
                        ? '含负债 ****'
                        : '含负债 ${Formats.money(totalDebt, 'CNY')}',
                    style: palette.label(size: 11, color: palette.warning),
                  ),
                if (hasMissingFx)
                  Text(
                    '部分外币待折算',
                    style: palette.label(size: 11, color: palette.warning),
                  ),
              ],
            ),
          ],
          if (allPoints.length >= 2) ...[
            const SizedBox(height: T.s3),
            const SectionHeader(label: '账户跟踪曲线'),
            const SizedBox(height: T.s2),
            SegmentedButton<TrackingCurveMode>(
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                textStyle: WidgetStatePropertyAll(
                  TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ),
              segments: const [
                ButtonSegment(
                  value: TrackingCurveMode.netWorth,
                  label: Text('净值走势'),
                ),
                ButtonSegment(
                  value: TrackingCurveMode.cumulativeProfit,
                  label: Text('累计收益'),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: T.s2),
            TrackingRangeBar(
              selected: _range,
              onSelected: (r) => setState(() => _range = r),
            ),
            const SizedBox(height: T.s2),
            TrackingCurveChart(
              points: sliced,
              mode: _mode,
              hidden: hidden,
              height: 156,
            ),
          ] else ...[
            const SizedBox(height: 6),
            Text(
              '累积 2 天历史快照后自动展示账户净值与收益曲线',
              style: palette.label(size: 11, color: palette.text3),
            ),
          ],
        ],
      ),
    );
  }
}
