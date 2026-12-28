import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../data/database.dart';
import '../../../domain/closed_holding.dart';
import '../../../domain/holding_cost.dart';
import '../../../domain/holding_kline.dart';
import '../../../core/symbols.dart';
import '../../../domain/performance_metrics.dart';
import '../../../domain/tracking_series.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../components/tracking_charts.dart';
import '../../components/transaction_details.dart';
import '../../components/transaction_presentation.dart';
import '../../tokens.dart';
import '../holdings/holding_dialogs.dart';
import '../holdings/holding_nav_trend.dart';
import '../markets/kline_page.dart';
import '../transaction_dialogs.dart';
import 'balance_calibration_sheet.dart';

/// Full-screen canonical instrument detail page combining cross-account
/// positions, FX vs. underlying asset return attribution (M2), K-line link,
/// account breakdown, and related ledger transactions.
class InstrumentDetailPage extends ConsumerWidget {
  const InstrumentDetailPage({super.key, required this.instrumentKey});

  final String instrumentKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final hidden = ref.watch(hideAmountsProvider);
    final groups = ref.watch(instrumentGroupsProvider);
    final allItems = groups[instrumentKey] ?? const <HoldingRow>[];
    final activeItems = allItems.where((h) => !h.archived).toList();
    // Mirror AssetsPage: exclude archived rows whenever active holdings exist
    // so merged instrument totals agree with Overview and Assets lists.
    final items = activeItems.isNotEmpty ? activeItems : allItems;
    final accounts =
        ref.watch(accountsProvider).valueOrNull ?? const <AccountRow>[];
    final accountMap = {for (final a in accounts) a.id: a};
    final rates =
        ref.watch(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    final tradeCosts = ref.watch(holdingTradeCostPricesProvider);
    final allTxns =
        ref.watch(transactionsProvider).valueOrNull ?? const <TransactionRow>[];

    if (items.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('标的详情')),
        body: Center(
          child: Text('未找到该标的持仓', style: TextStyle(color: palette.text3)),
        ),
      );
    }

    final first = items.first;
    final type = AssetType.fromStorage(first.assetType);
    final isAmount = type.isAmountBased;
    final isDebt = type == AssetType.liability;
    final currency = first.currency.toUpperCase();
    final fxLinked = isFxLinked(first);
    final curFx = fxLinked
        ? 1.0
        : (currency == 'CNY' ? 1.0 : (rates[currency] ?? 1.0));

    var totalQty = 0.0;
    var totalMarketNative = 0.0;
    var totalMarketCny = 0.0;
    var totalCostNative = 0.0;
    var weightedCostFxNumerator = 0.0;
    for (final h in items) {
      totalQty += h.quantity;
      final valRate = valueRateOf(h, rates);
      if (isAmount || isDebt) {
        totalMarketNative += h.quantity;
        totalMarketCny += h.quantity * valRate;
        final c = isDebt ? 0.0 : effectiveCostOf(h);
        totalCostNative += c;
        weightedCostFxNumerator += c * costRateOf(h, rates);
      } else {
        final unitCost = tradeCosts[h.id] ?? h.costPrice;
        final unitPrice = h.latestPrice > 0 ? h.latestPrice : unitCost;
        final nativeVal = h.quantity * unitPrice;
        totalMarketNative += nativeVal;
        totalMarketCny += nativeVal * valRate;
        final c = h.quantity * unitCost;
        totalCostNative += c;
        weightedCostFxNumerator += c * costRateOf(h, rates);
      }
    }

    final avgTradeCost = (!isAmount && !isDebt && totalQty > 0)
        ? totalCostNative / totalQty
        : 0.0;
    final effectiveCostFx = totalCostNative > 0
        ? weightedCostFxNumerator / totalCostNative
        : curFx;
    final totalCostCny = totalCostNative * effectiveCostFx;
    final totalPnlCny = isDebt ? 0.0 : totalMarketCny - totalCostCny;
    final totalPnlPct = (!isDebt && totalCostCny > 0)
        ? totalPnlCny / totalCostCny
        : null;

    final CurrencyAttribution? fxAttr =
        (!isDebt && !fxLinked && currency != 'CNY' && totalCostNative > 0)
        ? attributeCurrencyReturn(
            marketNative: totalMarketNative,
            costNative: totalCostNative,
            costFxRate: effectiveCostFx,
            currentFxRate: curFx,
          )
        : null;

    final holdingsById = <int, HoldingRow>{
      for (final list in groups.values)
        for (final h in list) h.id: h,
    };
    final holdingIds = items.map((h) => h.id).toSet();
    final relatedTxns = allTxns
        .where(
          (t) =>
              holdingIds.contains(t.holdingId) ||
              holdingIds.contains(t.cashSourceId) ||
              holdingIds.contains(t.cashTargetId),
        )
        .toList();

    final latestPrice = items
        .map((h) => h.latestPrice)
        .firstWhere((p) => p > 0, orElse: () => avgTradeCost);

    String fmtCny(double v) => hidden ? Formats.masked() : Formats.money(v, 'CNY');

    final klineSymbol = items
        .map(klineSymbolForHolding)
        .whereType<String>()
        .firstOrNull;

    void openKline() {
      if (klineSymbol == null) return;
      final router = GoRouter.maybeOf(context);
      final singleHoldingId = items.length == 1 ? items.first.id : null;
      if (router != null) {
        router.push(
          Uri(
            path: '/markets/kline',
            queryParameters: {
              'symbol': klineSymbol,
              'name': first.name,
              if (singleHoldingId != null) 'holdingId': '$singleHoldingId',
              'fromInstrument': '1',
            },
          ).toString(),
        );
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => KlinePage(
            initialSymbol: klineSymbol,
            initialName: first.name,
            initialHoldingId: singleHoldingId,
            fromInstrumentDetail: true,
          ),
        ),
      );
    }

    final manualHoldings = items
        .where((h) => supportsManualPriceUpdate(h) && !isHoldingClosed(h))
        .toList();
    final canUpdateNav = manualHoldings.isNotEmpty;

    Future<void> openQuickNavUpdate() async {
      if (manualHoldings.length == 1) {
        await showUpdatePriceDialog(context, ref, manualHoldings.first);
      } else {
        await showBalanceCalibrationSheet(context, initialTab: 1);
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          first.symbol != null && first.symbol!.isNotEmpty
              ? '${first.name} (${first.symbol})'
              : first.name,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (canUpdateNav)
            TextButton.icon(
              onPressed: openQuickNavUpdate,
              icon: const Icon(Icons.edit_note, size: 18),
              label: Text(
                manualHoldings.any(hasManualNav) ? '更新净值' : '更新单价',
              ),
            ),
          if (klineSymbol != null)
            IconButton(
              tooltip: '查看 K 线图',
              onPressed: openKline,
              icon: const Icon(Icons.candlestick_chart_outlined),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(T.s4),
        children: [
          // Header quote + 4 metrics
          TerminalCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          (!isAmount && !isDebt)
                              ? Formats.smartNum(latestPrice)
                              : fmtCny(totalMarketCny),
                          style: palette.mono(
                            size: 24,
                            weight: FontWeight.w700,
                            color: palette.text1,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: T.s2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surface2,
                        border: Border.all(color: palette.border),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Text(
                        items.length > 1
                            ? '${items.length} 账户合并 · $currency'
                            : '${type.label} · $currency',
                        style: palette.mono(size: 10, color: palette.text2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: T.s3),
                Wrap(
                  spacing: T.s3,
                  runSpacing: T.s2,
                  children: [
                    _DetailMetric(
                      label: isDebt ? '欠款余额 (CNY)' : '持仓市值 (CNY)',
                      value: fmtCny(totalMarketCny),
                    ),
                    if (!isDebt)
                      _DetailMetric(
                        label: '累计盈亏 (CNY)',
                        value: hidden
                            ? Formats.masked()
                            : '${totalPnlCny >= 0 ? '+' : ''}${Formats.amount(totalPnlCny)}',
                        sub: totalPnlPct == null
                            ? null
                            : '${totalPnlPct >= 0 ? '+' : ''}${Formats.pct(totalPnlPct)}',
                        valueColor: palette.changeColor(totalPnlCny),
                      ),
                    if (!isAmount && !isDebt) ...[
                      _DetailMetric(
                        label: '合并总份额',
                        value: hidden ? Formats.masked() : Formats.smartNum(totalQty),
                      ),
                      _DetailMetric(
                        label: '交易成本均价',
                        value: hidden
                            ? Formats.masked()
                            : Formats.smartNum(avgTradeCost),
                      ),
                    ] else if (!isDebt) ...[
                      _DetailMetric(
                        label: '累计本金 (CNY)',
                        value: fmtCny(totalCostCny),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),

          // Instrument tracking card: cumulative P&L / value-vs-cost curve,
          // 12-month P&L bars, and inline NAV trend for funds/manual wealth.
          if (!isDebt) ...[
            const SizedBox(height: T.s3),
            _InstrumentTrackingCard(
              holdingIds: holdingIds,
              primaryHolding: first,
              isAmount: isAmount,
              hidden: hidden,
              onOpenKline: klineSymbol != null ? openKline : null,
            ),
          ],

          // M2 FX vs Asset attribution card for foreign-currency instruments
          if (fxAttr != null) ...[
            const SizedBox(height: T.s3),
            TerminalCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SectionHeader(
                          label: '外币收益双归因（$currency → CNY）',
                        ),
                      ),
                      Text(
                        '汇率 ${effectiveCostFx.toStringAsFixed(2)} → ${curFx.toStringAsFixed(2)}',
                        style: palette.mono(size: 11, color: palette.text3),
                      ),
                    ],
                  ),
                  const SizedBox(height: T.s2),
                  Container(
                    padding: const EdgeInsets.all(T.s3),
                    decoration: BoxDecoration(
                      color: palette.bg,
                      borderRadius: BorderRadius.circular(T.rInput),
                      border: Border(
                        left: BorderSide(color: palette.accent, width: 2),
                        top: BorderSide(color: palette.borderSoft),
                        right: BorderSide(color: palette.borderSoft),
                        bottom: BorderSide(color: palette.borderSoft),
                      ),
                    ),
                    child: Column(
                      children: [
                        _AttrRow(
                          label: '标的涨跌贡献',
                          amountText: hidden
                              ? Formats.masked()
                              : '${fxAttr.assetGainCny >= 0 ? '+' : ''}${Formats.amount(fxAttr.assetGainCny)}',
                          pctText: fxAttr.assetReturnPct == null
                              ? null
                              : '${fxAttr.assetReturnPct! >= 0 ? '+' : ''}${Formats.pct(fxAttr.assetReturnPct!)}',
                          color: palette.changeColor(fxAttr.assetGainCny),
                        ),
                        const SizedBox(height: 6),
                        _AttrRow(
                          label: '汇率波动贡献',
                          amountText: hidden
                              ? Formats.masked()
                              : '${fxAttr.fxGainCny >= 0 ? '+' : ''}${Formats.amount(fxAttr.fxGainCny)}',
                          pctText: fxAttr.fxReturnPct == null
                              ? null
                              : '${fxAttr.fxReturnPct! >= 0 ? '+' : ''}${Formats.pct(fxAttr.fxReturnPct!)}',
                          color: palette.changeColor(fxAttr.fxGainCny),
                        ),
                        Divider(height: 14, color: palette.borderSoft),
                        _AttrRow(
                          label: '人民币总盈亏',
                          amountText: hidden
                              ? Formats.masked()
                              : '${fxAttr.totalGainCny >= 0 ? '+' : ''}${Formats.amount(fxAttr.totalGainCny)}',
                          color: palette.changeColor(fxAttr.totalGainCny),
                          bold: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Cross-account breakdown
          const SizedBox(height: T.s3),
          TerminalCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(label: '账户分布 (${items.length})'),
                const SizedBox(height: T.s1),
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: palette.borderSoft),
                  _AccountPositionRow(
                    holding: items[i],
                    accountName:
                        accountMap[items[i].accountId]?.name ?? '未知账户',
                    tradeCostPrice:
                        tradeCosts[items[i].id] ?? items[i].costPrice,
                    cnyRate: valueRateOf(items[i], rates),
                    hidden: hidden,
                    onEdit: () => showEditHoldingDialog(context, ref, items[i]),
                    onRecord: () =>
                        showHoldingTransactionDialog(context, ref, items[i]),
                  ),
                ],
              ],
            ),
          ),

          // Related transactions
          const SizedBox(height: T.s3),
          TerminalCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SectionHeader(
                        label: '关联交易流水 (${relatedTxns.length})',
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.push('/transactions'),
                      child: const Text('全部流水'),
                    ),
                  ],
                ),
                if (relatedTxns.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: T.s3),
                    child: Text(
                      '暂无关联流水',
                      style: TextStyle(color: palette.text3, fontSize: 12),
                    ),
                  )
                else
                  for (var i = 0;
                      i < (relatedTxns.length > 10 ? 10 : relatedTxns.length);
                      i++) ...[
                    if (i > 0) Divider(height: 1, color: palette.borderSoft),
                    _CompactTxnRow(
                      txn: relatedTxns[i],
                      hidden: hidden,
                      holdingsById: holdingsById,
                      viewerHoldingIds: holdingIds,
                    ),
                  ],
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: T.s2),
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border(top: BorderSide(color: palette.borderSoft)),
          ),
          child: Row(
            children: [
              if (klineSymbol != null) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: openKline,
                    icon: const Icon(Icons.candlestick_chart_outlined, size: 17),
                    label: const Text('K线 / 分时'),
                  ),
                ),
                const SizedBox(width: T.s2),
              ],
              Expanded(
                child: FilledButton.icon(
                  onPressed: () async {
                    if (items.length == 1) {
                      await showHoldingTransactionDialog(
                        context,
                        ref,
                        items.first,
                      );
                      return;
                    }
                    final picked = await showModalBottomSheet<HoldingRow>(
                      context: context,
                      useSafeArea: true,
                      showDragHandle: true,
                      builder: (ctx) => ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
                        children: [
                          Text(
                            '选择要记交易的账户持仓',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: ctx.palette.text1,
                            ),
                          ),
                          const SizedBox(height: T.s2),
                          for (final h in items)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                accountMap[h.accountId]?.name ??
                                    '账户 #${h.accountId}',
                              ),
                              subtitle: Text(
                                hidden
                                    ? Formats.masked()
                                    : isAmount || isDebt
                                    ? Formats.money(h.quantity, h.currency)
                                    : '${Formats.smartNum(h.quantity)} 份',
                              ),
                              onTap: () => Navigator.of(ctx).pop(h),
                            ),
                        ],
                      ),
                    );
                    if (picked != null && context.mounted) {
                      await showHoldingTransactionDialog(context, ref, picked);
                    }
                  },
                  icon: const Icon(Icons.swap_horiz, size: 17),
                  label: const Text('记一笔交易'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InstrumentTrackingCard extends ConsumerStatefulWidget {
  const _InstrumentTrackingCard({
    required this.holdingIds,
    required this.primaryHolding,
    required this.isAmount,
    required this.hidden,
    this.onOpenKline,
  });

  final Set<int> holdingIds;
  final HoldingRow primaryHolding;
  final bool isAmount;
  final bool hidden;
  final VoidCallback? onOpenKline;

  @override
  ConsumerState<_InstrumentTrackingCard> createState() =>
      _InstrumentTrackingCardState();
}

class _InstrumentTrackingCardState
    extends ConsumerState<_InstrumentTrackingCard> {
  int _tab = 0; // 0 = 收益曲线, 1 = 月度盈亏, 2 = 单位净值
  TrackingRange _range = TrackingRange.m3;
  TrackingCurveMode _curveMode = TrackingCurveMode.cumulativeProfit;
  int _year = DateTime.now().year;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final snapshots =
        ref.watch(snapshotsProvider).valueOrNull ?? const <SnapshotRow>[];
    final txns =
        ref.watch(transactionsProvider).valueOrNull ?? const <TransactionRow>[];

    final allPoints = buildHoldingSetTrackingSeries(
      snapshots: snapshots,
      holdingIds: widget.holdingIds,
      transactions: txns,
    );
    final sliced = sliceTrackingSeries(allPoints, _range);
    final years = trackingAvailableYears(allPoints);
    final effectiveYear = years.isEmpty
        ? _year
        : (years.contains(_year) ? _year : years.last);
    final monthlyBars = buildMonthlyProfitBars(allPoints, effectiveYear);
    final hasNav =
        hasManualNav(widget.primaryHolding) ||
        widget.primaryHolding.assetType == AssetType.mutualFund.storageName;
    final effectiveTab = (!hasNav && _tab == 2) ? 0 : _tab;

    return TerminalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: SectionHeader(label: '持仓跟踪')),
              if (widget.onOpenKline != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: widget.onOpenKline,
                  icon: const Icon(Icons.candlestick_chart_outlined, size: 15),
                  label: const Text('行情 K 线', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          const SizedBox(height: T.s2),
          SegmentedButton<int>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              textStyle: WidgetStatePropertyAll(
                TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
            ),
            segments: [
              const ButtonSegment<int>(value: 0, label: Text('收益曲线')),
              const ButtonSegment<int>(value: 1, label: Text('月度盈亏')),
              if (hasNav)
                const ButtonSegment<int>(value: 2, label: Text('单位净值')),
            ],
            selected: {effectiveTab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
          const SizedBox(height: T.s2),
          if (effectiveTab == 0) ...[
            Row(
              children: [
                Expanded(
                  child: TrackingRangeBar(
                    selected: _range,
                    onSelected: (r) => setState(() => _range = r),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(T.rInput),
                  onTap: () => setState(() {
                    _curveMode =
                        _curveMode == TrackingCurveMode.cumulativeProfit
                        ? TrackingCurveMode.valueVsCost
                        : TrackingCurveMode.cumulativeProfit;
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surface2,
                      borderRadius: BorderRadius.circular(T.rInput),
                      border: Border.all(color: palette.borderSoft),
                    ),
                    child: Text(
                      _curveMode == TrackingCurveMode.cumulativeProfit
                          ? '切换市值/成本'
                          : '切换累计收益',
                      style: palette.label(size: 11, color: palette.accent),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: T.s2),
            TrackingCurveChart(
              points: sliced,
              mode: _curveMode,
              hidden: widget.hidden,
            ),
          ] else if (effectiveTab == 1) ...[
            MonthlyProfitBarChart(
              bars: monthlyBars,
              year: effectiveYear,
              availableYears: years,
              onYearChanged: (y) => setState(() => _year = y),
              hidden: widget.hidden,
            ),
          ] else ...[
            HoldingNavTrend(
              key: ValueKey('nav-${widget.primaryHolding.id}'),
              holding: widget.primaryHolding,
            ),
          ],
        ],
      ),
    );
  }
}

class _DetailMetric extends StatelessWidget {
  const _DetailMetric({
    required this.label,
    required this.value,
    this.sub,
    this.valueColor,
  });

  final String label;
  final String value;
  final String? sub;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: const BoxConstraints(minWidth: 140),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: palette.bg,
        border: Border.all(color: palette.borderSoft),
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: palette.label(size: 10, color: palette.text3)),
          const SizedBox(height: 3),
          Text(
            value,
            style: palette.mono(
              size: 14,
              weight: FontWeight.w700,
              color: valueColor ?? palette.text1,
            ),
          ),
          if (sub != null) ...[
            const SizedBox(height: 2),
            Text(
              sub!,
              style: palette.mono(
                size: 10,
                color: valueColor ?? palette.text3,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AttrRow extends StatelessWidget {
  const _AttrRow({
    required this.label,
    required this.amountText,
    this.pctText,
    required this.color,
    this.bold = false,
  });

  final String label;
  final String amountText;
  final String? pctText;
  final Color color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
              color: bold ? palette.text1 : palette.text2,
            ),
          ),
        ),
        Text(
          pctText == null ? amountText : '$amountText ($pctText)',
          style: palette.mono(
            size: 12,
            weight: bold ? FontWeight.w700 : FontWeight.w500,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _AccountPositionRow extends StatelessWidget {
  const _AccountPositionRow({
    required this.holding,
    required this.accountName,
    required this.tradeCostPrice,
    required this.cnyRate,
    required this.hidden,
    required this.onEdit,
    required this.onRecord,
  });

  final HoldingRow holding;
  final String accountName;
  final double tradeCostPrice;
  final double cnyRate;
  final bool hidden;
  final VoidCallback onEdit;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final type = AssetType.fromStorage(holding.assetType);
    final isAmount = type.isAmountBased || type == AssetType.liability;
    final valCny = isAmount
        ? holding.quantity * cnyRate
        : holding.quantity *
              (holding.latestPrice > 0 ? holding.latestPrice : tradeCostPrice) *
              cnyRate;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: T.s2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  accountName,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.text1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isAmount
                      ? (hidden
                            ? Formats.masked()
                            : Formats.money(holding.quantity, holding.currency))
                      : '${hidden ? '****' : Formats.smartNum(holding.quantity)} 份 · 成本 ${hidden ? '****' : Formats.smartNum(tradeCostPrice)}',
                  style: palette.mono(size: 11, color: palette.text3),
                ),
              ],
            ),
          ),
          Text(
            hidden ? Formats.masked() : Formats.money(valCny, 'CNY'),
            style: palette.mono(size: 13, weight: FontWeight.w600),
          ),
          IconButton(
            tooltip: '记交易',
            visualDensity: VisualDensity.compact,
            onPressed: onRecord,
            icon: const Icon(Icons.swap_horiz, size: 17),
          ),
          IconButton(
            tooltip: '编辑持仓',
            visualDensity: VisualDensity.compact,
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 16),
          ),
        ],
      ),
    );
  }
}

class _CompactTxnRow extends StatelessWidget {
  const _CompactTxnRow({
    required this.txn,
    required this.hidden,
    required this.holdingsById,
    required this.viewerHoldingIds,
  });

  final TransactionRow txn;
  final bool hidden;
  final Map<int, HoldingRow> holdingsById;
  final Set<int> viewerHoldingIds;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final type = TransactionType.fromStorage(txn.type);
    final transfer = describeTransfer(
      txn,
      source: holdingsById[txn.cashSourceId],
      target: holdingsById[txn.cashTargetId],
      viewerHoldingIds: viewerHoldingIds,
    );
    final badgeLabel = transfer?.label ?? type.label;
    final subtitleParts = <String>[
      Formats.dateTime(txn.occurredAt.toLocal()),
      if (transfer?.counterpartySummary != null) transfer!.counterpartySummary!,
    ];
    final isCalibration = type == TransactionType.calibration;
    final calibrationDelta = isCalibration ? (txn.quantity ?? txn.amount) : 0.0;
    final isSplit = type == TransactionType.split;
    final isNeutral =
        (transfer?.isNeutral ?? false) ||
        isSplit ||
        (isCalibration && calibrationDelta == 0);
    final viewerIsCashSource =
        viewerHoldingIds.contains(txn.cashSourceId) &&
        !viewerHoldingIds.contains(txn.holdingId);
    final viewerIsCashTarget =
        type == TransactionType.sell &&
        viewerHoldingIds.contains(txn.cashTargetId) &&
        !viewerHoldingIds.contains(txn.holdingId);
    final isIn = transfer != null
        ? transfer.direction > 0
        : isCalibration
        ? calibrationDelta >= 0
        : viewerIsCashSource
        ? false
        : viewerIsCashTarget
        ? true
        : (type == TransactionType.buy ||
              type == TransactionType.income ||
              type == TransactionType.dividend ||
              type == TransactionType.transferIn);
    final amountColor = isNeutral
        ? palette.text1
        : palette.changeColor(isIn ? 1 : -1);
    final amountPrefix = isNeutral ? '' : (isIn ? '+' : '-');
    return InkWell(
      borderRadius: BorderRadius.circular(T.rInput),
      onTap: () => showTransactionDetails(context, txn),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: palette.surface2,
                border: Border.all(color: palette.borderSoft),
                borderRadius: BorderRadius.circular(T.rInput),
              ),
              child: Text(
                badgeLabel,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: palette.text2,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    txn.note?.isNotEmpty == true ? txn.note! : badgeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: palette.text1),
                  ),
                  Text(
                    subtitleParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: palette.mono(size: 10, color: palette.text3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              hidden
                  ? Formats.masked()
                  : isSplit
                  ? '×${Formats.smartNum(txn.amount)}'
                  : '$amountPrefix${Formats.money(txn.amount, txn.currency)}',
              style: palette.mono(
                size: 12,
                weight: FontWeight.w600,
                color: amountColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
