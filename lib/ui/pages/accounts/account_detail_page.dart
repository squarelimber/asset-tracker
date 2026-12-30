import 'package:flutter/material.dart' hide DataRow;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/market_session.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/closed_holding.dart';
import '../../../domain/holding_category.dart';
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
import '../assets/balance_calibration_sheet.dart';
import '../assets/instrument_detail_page.dart';
import '../holdings/holding_dialogs.dart';
import '../transaction_dialogs.dart';

enum _AccountHoldingSort {
  value('市值'),
  pnl('累计收益'),
  returnPct('收益率'),
  name('名称');

  const _AccountHoldingSort(this.label);
  final String label;
}

/// Account detail page: modern account hero summary, category allocation bar,
/// contextual quick actions, sortable holdings (with collapsible closed/archived),
/// account tracking curve, and account transactions ledger.
class AccountDetailPage extends ConsumerStatefulWidget {
  const AccountDetailPage({super.key, required this.accountId});

  final int accountId;

  @override
  ConsumerState<AccountDetailPage> createState() => _AccountDetailPageState();
}

class _AccountDetailPageState extends ConsumerState<AccountDetailPage> {
  int _tab = 0; // 0 = 持仓, 1 = 交易流水
  _AccountHoldingSort _sortBy = _AccountHoldingSort.value;
  bool _sortDesc = true;
  bool _showClosed = false;

  void _toggleSort(_AccountHoldingSort target) {
    setState(() {
      if (_sortBy == target) {
        _sortDesc = !_sortDesc;
      } else {
        _sortBy = target;
        _sortDesc = target != _AccountHoldingSort.name;
      }
    });
  }

  Future<void> _refresh() async {
    try {
      await ref.read(marketServiceProvider).refreshAll();
    } catch (_) {
      // Offline / partial quote failures are non-fatal here.
    }
    ref.invalidate(accountProvider(widget.accountId));
    ref.invalidate(holdingsByAccountProvider(widget.accountId));
    ref.invalidate(transactionsByAccountProvider(widget.accountId));
    ref.invalidate(priceCacheProvider);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;
    final account = ref.watch(accountProvider(widget.accountId));
    final holdingsAsync = ref.watch(holdingsByAccountProvider(widget.accountId));
    final txnsAsync = ref.watch(transactionsByAccountProvider(widget.accountId));
    final allHoldings =
        ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final accounts =
        ref.watch(accountsProvider).valueOrNull ?? const <AccountRow>[];
    final rates =
        ref.watch(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    final tradeCosts = ref.watch(holdingTradeCostPricesProvider);
    final priceCache =
        ref.watch(priceCacheProvider).valueOrNull ??
        const <String, PriceCacheRow>{};
    final hidden = ref.watch(hideAmountsProvider);
    final holdingsById = {for (final h in allHoldings) h.id: h};
    final accountNames = {for (final a in accounts) a.id: a.name};

    return Scaffold(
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
                showAccountTransactionDialog(context, ref, widget.accountId),
          ),
        ],
      ),
      body: ResponsiveShell(
        padding: EdgeInsets.zero,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(pad),
            children: [
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment<int>(value: 0, label: Text('持仓')),
                  ButtonSegment<int>(value: 1, label: Text('交易流水')),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() => _tab = s.first),
              ),
              const SizedBox(height: T.s3),
              if (_tab == 0)
                holdingsAsync.when(
                  data: (list) => _buildHoldingsTab(
                    context,
                    palette: palette,
                    list: list,
                    allHoldings: allHoldings,
                    rates: rates,
                    tradeCosts: tradeCosts,
                    priceCache: priceCache,
                    hidden: hidden,
                  ),
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => ErrorState(
                    message: '持仓加载失败，请重试',
                    onRetry: () => ref.invalidate(
                      holdingsByAccountProvider(widget.accountId),
                    ),
                  ),
                )
              else
                txnsAsync.when(
                  data: (list) => list.isEmpty
                      ? const EmptyState(message: '暂无流水')
                      : Column(
                          children: [
                            for (final t in list)
                              _TransactionRow(
                                txn: t,
                                accountId: widget.accountId,
                                holdingsById: holdingsById,
                                accountNames: accountNames,
                              ),
                          ],
                        ),
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => ErrorState(
                    message: '流水加载失败，请重试',
                    onRetry: () => ref.invalidate(
                      transactionsByAccountProvider(widget.accountId),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHoldingsTab(
    BuildContext context, {
    required AppPalette palette,
    required List<HoldingRow> list,
    required List<HoldingRow> allHoldings,
    required Map<String, double> rates,
    required Map<int, double> tradeCosts,
    required Map<String, PriceCacheRow> priceCache,
    required bool hidden,
  }) {
    final active = <HoldingRow>[];
    final inactive = <HoldingRow>[];
    for (final h in list) {
      if (h.archived || isHoldingClosed(h)) {
        inactive.add(h);
      } else {
        active.add(h);
      }
    }

    double cnyValueOf(HoldingRow h) {
      final rate = valueRateOf(h, rates);
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) return nativeHoldingValueOf(h) * rate;
      if (type.isAmountBased) return h.quantity * rate;
      final unitCost = tradeCosts[h.id] ?? h.costPrice;
      final unitPrice = h.latestPrice > 0 ? h.latestPrice : unitCost;
      return h.quantity * unitPrice * rate;
    }

    double cnyPnlOf(HoldingRow h) {
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) return 0.0;
      final val = cnyValueOf(h);
      final cost = type.isAmountBased
          ? effectiveCostOf(h) * costRateOf(h, rates)
          : h.quantity * (tradeCosts[h.id] ?? h.costPrice) * costRateOf(h, rates);
      return val - cost;
    }

    double returnPctOf(HoldingRow h) {
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) return double.negativeInfinity;
      final cost = type.isAmountBased
          ? effectiveCostOf(h) * costRateOf(h, rates)
          : h.quantity * (tradeCosts[h.id] ?? h.costPrice) * costRateOf(h, rates);
      if (cost <= 0) return double.negativeInfinity;
      return cnyPnlOf(h) / cost;
    }

    active.sort((a, b) {
      final cmp = switch (_sortBy) {
        _AccountHoldingSort.value => cnyValueOf(a).compareTo(cnyValueOf(b)),
        _AccountHoldingSort.pnl => cnyPnlOf(a).compareTo(cnyPnlOf(b)),
        _AccountHoldingSort.returnPct =>
          returnPctOf(a).compareTo(returnPctOf(b)),
        _AccountHoldingSort.name => a.name.compareTo(b.name),
      };
      return _sortDesc ? -cmp : cmp;
    });

    final hasCalibratable = list.any((h) {
      if (h.archived) return false;
      final type = AssetType.fromStorage(h.assetType);
      return type.isAmountBased || type == AssetType.liability;
    });
    final hasManualNavItems = list.any(
      (h) => supportsManualPriceUpdate(h) && !isHoldingClosed(h),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AccountHeroAndTrackingCard(
          accountId: widget.accountId,
          accountHoldings: list,
          allAccountHoldingIds: {
            for (final h in list) h.id,
            for (final h in allHoldings)
              if (h.accountId == widget.accountId) h.id,
          },
          rates: rates,
          tradeCosts: tradeCosts,
          priceCache: priceCache,
          hidden: hidden,
          hasCalibratable: hasCalibratable,
          hasManualNavItems: hasManualNavItems,
          onAddHolding: () => showAddHoldingDialog(
            context,
            ref,
            initialAccountId: widget.accountId,
          ),
          onCalibrate: () => showBalanceCalibrationSheet(
            context,
            accountId: widget.accountId,
            initialTab: hasCalibratable ? 0 : 1,
          ),
          onRecordAccountTxn: () =>
              showAccountTransactionDialog(context, ref, widget.accountId),
        ),
        const SizedBox(height: T.s3),
        if (list.isEmpty)
          EmptyState(
            message: '该账户暂无持仓',
            action: FilledButton.tonalIcon(
              onPressed: () => showAddHoldingDialog(
                context,
                ref,
                initialAccountId: widget.accountId,
              ),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('新增持仓'),
            ),
          )
        else ...[
          if (active.length > 1) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '持有中 (${active.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: palette.label(size: 11, color: palette.text3),
                  ),
                ),
                const SizedBox(width: T.s2),
                Flexible(
                  flex: 2,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final s in _AccountHoldingSort.values)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(T.rInput),
                              onTap: () => _toggleSort(s),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: _sortBy == s
                                      ? palette.accent.withValues(alpha: 0.14)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(T.rInput),
                                ),
                                child: Text(
                                  _sortBy == s
                                      ? '${s.label}${_sortDesc ? '↓' : '↑'}'
                                      : s.label,
                                  style: palette.label(
                                    size: 11,
                                    color: _sortBy == s
                                        ? palette.accent
                                        : palette.text3,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: T.s2),
          ],
          for (final h in active) ...[
            _HoldingRow(h: h),
            const SizedBox(height: T.s1),
          ],
          if (inactive.isNotEmpty) ...[
            const SizedBox(height: T.s2),
            InkWell(
              borderRadius: BorderRadius.circular(T.rInput),
              onTap: () => setState(() => _showClosed = !_showClosed),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  children: [
                    Icon(
                      _showClosed
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_right,
                      size: 18,
                      color: palette.text3,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '已清仓 / 已归档 (${inactive.length})',
                      style: palette.label(size: 12, color: palette.text3),
                    ),
                  ],
                ),
              ),
            ),
            if (_showClosed) ...[
              const SizedBox(height: T.s1),
              for (final h in inactive) ...[
                _HoldingRow(h: h),
                const SizedBox(height: T.s1),
              ],
            ],
          ],
        ],
      ],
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
      leading: Icon(
        type.icon,
        size: 16,
        color: context.palette.dataColor(type.color),
      ),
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
                Text(
                  label,
                  style: context.palette.mono(
                    size: 13,
                    color: context.palette.text1,
                  ),
                ),
                Text(
                  contextParts.join(' · '),
                  style: context.palette.label(
                    size: 11,
                    color: context.palette.text3,
                  ),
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
                    : isCalibration
                    ? '${calibrationDelta >= 0 ? '+' : '-'}${Formats.money(calibrationDelta.abs(), txn.currency)}'
                    : neutralTransfer
                    ? Formats.money(txn.amount, txn.currency)
                    : '${isIn ? '+' : '-'}${Formats.money(txn.amount, txn.currency)}',
                style: context.palette.mono(
                  size: 13,
                  weight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountHeroAndTrackingCard extends ConsumerStatefulWidget {
  const _AccountHeroAndTrackingCard({
    required this.accountId,
    required this.accountHoldings,
    required this.allAccountHoldingIds,
    required this.rates,
    required this.tradeCosts,
    required this.priceCache,
    required this.hidden,
    required this.hasCalibratable,
    required this.hasManualNavItems,
    required this.onAddHolding,
    required this.onCalibrate,
    required this.onRecordAccountTxn,
  });

  final int accountId;
  final List<HoldingRow> accountHoldings;
  final Set<int> allAccountHoldingIds;
  final Map<String, double> rates;
  final Map<int, double> tradeCosts;
  final Map<String, PriceCacheRow> priceCache;
  final bool hidden;
  final bool hasCalibratable;
  final bool hasManualNavItems;
  final VoidCallback onAddHolding;
  final VoidCallback onCalibrate;
  final VoidCallback onRecordAccountTxn;

  @override
  ConsumerState<_AccountHeroAndTrackingCard> createState() =>
      _AccountHeroAndTrackingCardState();
}

class _AccountHeroAndTrackingCardState
    extends ConsumerState<_AccountHeroAndTrackingCard> {
  TrackingCurveMode _mode = TrackingCurveMode.netWorth;
  TrackingRange _range = TrackingRange.m3;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hidden = widget.hidden;
    final rates = widget.rates;
    final tradeCosts = widget.tradeCosts;
    final snapshots =
        ref.watch(snapshotsProvider).valueOrNull ?? const <SnapshotRow>[];
    final txns =
        ref.watch(transactionsProvider).valueOrNull ?? const <TransactionRow>[];

    var totalAssets = 0.0;
    var totalDebt = 0.0;
    var totalCost = 0.0;
    var todayPnl = 0.0;
    var hasTodayQuote = false;
    var hasMissingFx = false;
    final catValues = <AssetCategory, double>{};
    final now = DateTime.now();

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
        continue;
      }
      double cnyVal;
      if (type.isAmountBased) {
        cnyVal = h.quantity * rate;
        totalAssets += cnyVal;
        totalCost += effectiveCostOf(h) * costRateOf(h, rates);
      } else {
        final unitCost = tradeCosts[h.id] ?? h.costPrice;
        final unitPrice = h.latestPrice > 0 ? h.latestPrice : unitCost;
        cnyVal = h.quantity * unitPrice * rate;
        totalAssets += cnyVal;
        totalCost += h.quantity * unitCost * costRateOf(h, rates);

        final cached = cachedQuoteForHolding(widget.priceCache, h);
        final livePrice = h.latestPrice > 0
            ? h.latestPrice
            : (cached != null && cached.price > 0 ? cached.price : 0.0);
        if (cached != null &&
            livePrice > 0 &&
            cached.prevClose != null &&
            cached.prevClose! > 0 &&
            quoteObservationIsToday(
              now,
              fetchedAt: cached.fetchedAt,
              quoteDate: cached.quoteDate,
              source: MarketSource.fromStorage(h.marketSource),
              symbol: h.symbol ?? cached.symbol,
              currency: h.currency,
            )) {
          todayPnl += h.quantity * (livePrice - cached.prevClose!) * rate;
          hasTodayQuote = true;
        }
      }
      final cat = effectiveCategoryOf(h);
      catValues[cat] = (catValues[cat] ?? 0) + cnyVal;
    }

    final netWorth = totalAssets - totalDebt;
    final pnl = totalAssets - totalCost;
    final pnlPct = totalCost > 0 ? pnl / totalCost : null;
    final sortedCats = catValues.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));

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
          // Top hero: Net worth + cumulative P&L + today P&L
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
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
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        hidden
                            ? Formats.masked()
                            : hasMissingFx && totalAssets == 0 && totalDebt == 0
                            ? '待折算'
                            : Formats.money(netWorth, 'CNY'),
                        style: palette.mono(
                          size: 22,
                          weight: FontWeight.w700,
                          color: palette.text1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: T.s2),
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
                        : '${pnl >= 0 ? '+' : '-'}${Formats.money(pnl.abs(), 'CNY')}'
                          '${pnlPct != null ? ' (${pnlPct >= 0 ? '+' : ''}${Formats.pct(pnlPct)})' : ''}',
                    style: palette.mono(
                      size: 12.5,
                      weight: FontWeight.w600,
                      color: hidden ? palette.text2 : palette.changeColor(pnl),
                    ),
                  ),
                  if (hasTodayQuote) ...[
                    const SizedBox(height: 3),
                    Text(
                      hidden
                          ? '今日 ****'
                          : '今日 ${todayPnl >= 0 ? '+' : '-'}${Formats.money(todayPnl.abs(), 'CNY')}',
                      style: palette.mono(
                        size: 11,
                        color: hidden
                            ? palette.text3
                            : palette.changeColor(todayPnl),
                      ),
                    ),
                  ],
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
                        ? '总资产 **** · 负债 ****'
                        : '总资产 ${Formats.money(totalAssets, 'CNY')} · 负债 ${Formats.money(totalDebt, 'CNY')}',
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

          // Category allocation stacked bar
          if (totalAssets > 0 && sortedCats.isNotEmpty) ...[
            const SizedBox(height: T.s3),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 6,
                child: Row(
                  children: [
                    for (final entry in sortedCats)
                      Expanded(
                        flex: ((entry.value / totalAssets) * 1000).round().clamp(
                          1,
                          1000,
                        ),
                        child: Container(
                          color: palette.dataColor(entry.key.color),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                for (final entry in sortedCats.take(4))
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: palette.dataColor(entry.key.color),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${entry.key.label} ${(entry.value / totalAssets * 100).toStringAsFixed(0)}%',
                        style: palette.label(size: 10.5, color: palette.text2),
                      ),
                    ],
                  ),
              ],
            ),
          ],

          // Contextual quick action strip
          const SizedBox(height: T.s3),
          Wrap(
            spacing: T.s2,
            runSpacing: T.s1,
            children: [
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                onPressed: widget.onAddHolding,
                icon: const Icon(Icons.add, size: 15),
                label: const Text('新增持仓', style: TextStyle(fontSize: 12)),
              ),
              if (widget.hasCalibratable || widget.hasManualNavItems)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  onPressed: widget.onCalibrate,
                  icon: const Icon(Icons.tune, size: 15),
                  label: Text(
                    widget.hasCalibratable ? '校准余额' : '更新净值',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                onPressed: widget.onRecordAccountTxn,
                icon: const Icon(Icons.swap_horiz, size: 15),
                label: const Text('记流水', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),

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
            const SizedBox(height: T.s2),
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
