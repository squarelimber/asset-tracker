import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../data/database.dart';
import '../../../domain/earnings_breakdown.dart';
import '../../../domain/instrument_registry.dart';
import '../../../domain/product_monthly_earnings.dart';
import '../../components/earnings_issue_notice.dart';
import '../../components/error_state.dart';
import '../../components/secondary_page_back_button.dart';
import '../../components/sparkline.dart';
import '../../components/status_chip.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../assets/instrument_detail_page.dart';
import '../holdings/open_holding_details.dart';

enum _RankPeriod { month, year, all }

enum _RankFilter { all, held }

enum _RankOrder { amount, rate }

/// Ranked per-product profit/loss leaderboard ("标的收益排行 · 红黑榜").
///
/// Replaces the legacy 12-column horizontal matrix with a mobile-first ranking
/// view supporting Month / Year / All-time scopes, Winners vs Losers sorting,
/// magnitude bars, sparklines, and direct drill-down into [InstrumentDetailPage].
class ProductEarningsCalendarPage extends ConsumerStatefulWidget {
  const ProductEarningsCalendarPage({super.key, this.initialMonth});

  final DateTime? initialMonth;

  @override
  ConsumerState<ProductEarningsCalendarPage> createState() =>
      _ProductEarningsCalendarPageState();
}

class _ProductEarningsCalendarPageState
    extends ConsumerState<ProductEarningsCalendarPage> {
  late int _year;
  late int _month;
  late _RankPeriod _period;
  _RankFilter _filter = _RankFilter.all;
  bool _includePureCash = false;
  _RankOrder _order = _RankOrder.amount;
  bool _descending = true; // true = 红榜（赚最多在前）, false = 黑榜（亏最多在前）

  @override
  void initState() {
    super.initState();
    final now = widget.initialMonth ?? DateTime.now();
    _year = now.year;
    _month = now.month;
    _period = widget.initialMonth != null
        ? _RankPeriod.month
        : _RankPeriod.year;
  }

  void _shiftYear(int delta) => setState(() {
    final now = DateTime.now();
    _year += delta;
    if (_year == now.year && _month > now.month) {
      _month = now.month;
    }
  });

  void _shiftMonth(int delta) {
    setState(() {
      final d = DateTime(_year, _month + delta, 1);
      _year = d.year;
      _month = d.month;
    });
  }

  @override
  Widget build(BuildContext context) {
    final queryYear = _period == _RankPeriod.all ? 0 : _year;
    final reportAsync = ref.watch(productEarningsReportProvider(queryYear));
    final holdings =
        ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final hidden = ref.watch(hideAmountsProvider);

    return Scaffold(
      appBar: AppBar(
        leading: const SecondaryPageBackButton(),
        title: const Text('标的收益排行'),
      ),
      body: reportAsync.when(
        skipLoadingOnReload: true,
        skipLoadingOnRefresh: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is StateError ? e.message.toString() : '标的收益数据加载失败，请重试',
          onRetry: () {
            ref.invalidate(historySyncProvider);
            ref.invalidate(productEarningsReportProvider(queryYear));
          },
        ),
        data: (report) => _LeaderboardBody(
          report: report,
          holdings: holdings,
          hidden: hidden,
          year: _year,
          month: _month,
          period: _period,
          filter: _filter,
          includePureCash: _includePureCash,
          order: _order,
          descending: _descending,
          onRefresh: () =>
              ref.invalidate(productEarningsReportProvider(queryYear)),
          onPeriodChanged: (p) => setState(() => _period = p),
          onFilterChanged: (f) => setState(() => _filter = f),
          onToggleIncludePureCash: () =>
              setState(() => _includePureCash = !_includePureCash),
          onOrderChanged: (o) => setState(() {
            if (_order == o) {
              _descending = !_descending;
            } else {
              _order = o;
              _descending = true;
            }
          }),
          onToggleDirection: () => setState(() => _descending = !_descending),
          onShiftYear: _shiftYear,
          onShiftMonth: _shiftMonth,
        ),
      ),
    );
  }
}

class _RankedProduct {
  const _RankedProduct({
    required this.product,
    required this.profit,
    required this.rate,
    required this.days,
    required this.dailyProfits,
  });

  final ProductEarnings product;
  final double profit;
  final double? rate;
  final int days;
  final List<double> dailyProfits;
}

class _LeaderboardBody extends StatelessWidget {
  const _LeaderboardBody({
    required this.report,
    required this.holdings,
    required this.hidden,
    required this.year,
    required this.month,
    required this.period,
    required this.filter,
    required this.includePureCash,
    required this.order,
    required this.descending,
    required this.onRefresh,
    required this.onPeriodChanged,
    required this.onFilterChanged,
    required this.onToggleIncludePureCash,
    required this.onOrderChanged,
    required this.onToggleDirection,
    required this.onShiftYear,
    required this.onShiftMonth,
  });

  final ProductEarningsReport report;
  final List<HoldingRow> holdings;
  final bool hidden;
  final int year;
  final int month;
  final _RankPeriod period;
  final _RankFilter filter;
  final bool includePureCash;
  final _RankOrder order;
  final bool descending;
  final VoidCallback onRefresh;
  final ValueChanged<_RankPeriod> onPeriodChanged;
  final ValueChanged<_RankFilter> onFilterChanged;
  final VoidCallback onToggleIncludePureCash;
  final ValueChanged<_RankOrder> onOrderChanged;
  final VoidCallback onToggleDirection;
  final ValueChanged<int> onShiftYear;
  final ValueChanged<int> onShiftMonth;

  List<_RankedProduct> _computeRows(Set<int> affectedMonths) {
    const calc = ProductEarningsCalculator();
    final rows = <_RankedProduct>[];
    for (final p in report.products) {
      if (!includePureCash && p.type == AssetType.cash) continue;
      if (filter == _RankFilter.held && p.closed) continue;

      switch (period) {
        case _RankPeriod.month:
          if (affectedMonths.contains(month)) continue;
          final agg = calc.monthOf(p, year, month);
          if (agg.days == 0) continue;
          rows.add(
            _RankedProduct(
              product: p,
              profit: agg.profit,
              rate: agg.rate,
              days: agg.days,
              dailyProfits: agg.dailyProfits,
            ),
          );
        case _RankPeriod.year:
          final months = calc
              .yearOf(p, year)
              .where((m) => !affectedMonths.contains(m.month))
              .toList();
          if (months.isEmpty) continue;
          final profit = calc.yearlyProfit(months);
          final rate = calc.yearlyRate(months, p, year);
          final days = months.fold(0, (s, m) => s + m.days);
          final spark = <double>[
            for (final m in months) ...m.dailyProfits,
          ];
          rows.add(
            _RankedProduct(
              product: p,
              profit: profit,
              rate: rate,
              days: days,
              dailyProfits: spark,
            ),
          );
        case _RankPeriod.all:
          if (p.daily.isEmpty) continue;
          final badYearMonths = <String>{
            for (final issue in report.issues)
              if (issue.date.length >= 7) issue.date.substring(0, 7),
          };
          final dailyProfits = <double>[];
          double? base;
          for (var i = 0; i < p.daily.length; i++) {
            final cur = p.daily[i];
            if (cur.date.length >= 7 &&
                badYearMonths.contains(cur.date.substring(0, 7))) {
              continue;
            }
            final prev = i > 0 ? p.daily[i - 1] : null;
            if (cur.value == 0 &&
                cur.cost == 0 &&
                (prev == null || (prev.value == 0 && prev.cost == 0)) &&
                (p.dailyProfitAdjustments[cur.date] ?? 0) == 0) {
              continue;
            }
            if (base == null || base <= 0) {
              final candidate =
                  (prev != null && prev.value > 0) ? prev.value : cur.value;
              if (candidate > 0) base = candidate;
            }
            final delta = prev == null
                ? 0.0
                : (cur.value - cur.cost) -
                      (prev.value - prev.cost) +
                      (p.dailyProfitAdjustments[cur.date] ?? 0);
            dailyProfits.add(delta);
          }
          if (dailyProfits.isEmpty) continue;
          final profit = dailyProfits.fold(0.0, (s, d) => s + d);
          rows.add(
            _RankedProduct(
              product: p,
              profit: profit,
              rate: (base == null || base <= 0) ? null : profit / base,
              days: dailyProfits.length,
              dailyProfits: dailyProfits,
            ),
          );
      }
    }

    rows.sort((a, b) {
      int cmp;
      if (order == _RankOrder.rate) {
        final ra = a.rate;
        final rb = b.rate;
        if (ra == null && rb == null) {
          cmp = a.profit.compareTo(b.profit);
        } else if (ra == null) {
          return 1;
        } else if (rb == null) {
          return -1;
        } else {
          cmp = ra.compareTo(rb);
        }
      } else {
        cmp = a.profit.compareTo(b.profit);
      }
      if (cmp == 0) cmp = a.product.name.compareTo(b.product.name);
      return descending ? -cmp : cmp;
    });
    return rows;
  }

  void _openInstrument(BuildContext context, ProductEarnings product) {
    final holdingById = {for (final h in holdings) h.id: h};
    HoldingRow? matched;
    for (final id in product.holdingIds) {
      final candidate = holdingById[id];
      if (candidate != null) {
        matched = candidate;
        break;
      }
    }
    matched ??= holdings
        .where((h) => h.name == product.name)
        .firstOrNull;
    if (matched != null) {
      final key = instrumentKeyForHolding(matched);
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
      return;
    }
    if (product.holdingIds.isNotEmpty) {
      openProductDetails(context, product.holdingIds);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final affectedMonths = _affectedMonths(report.issues, year);
    final affectedCount = period == _RankPeriod.all
        ? {
            for (final issue in report.issues)
              if (issue.date.length >= 7) issue.date.substring(0, 7),
          }.length
        : affectedMonths.length;
    final rows = _computeRows(affectedMonths);
    final totalProfit = rows.fold(0.0, (s, r) => s + r.profit);
    final gainCount = rows.where((r) => r.profit > 0.005).length;
    final lossCount = rows.where((r) => r.profit < -0.005).length;

    _RankedProduct? best;
    _RankedProduct? worst;
    for (final r in rows) {
      if (best == null || r.profit > best.profit) best = r;
      if (worst == null || r.profit < worst.profit) worst = r;
    }
    var maxAbs = 0.0;
    for (final r in rows) {
      if (r.profit.abs() > maxAbs) maxAbs = r.profit.abs();
    }
    if (maxAbs < 1e-6) maxAbs = 1.0;

    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;
    final now = DateTime.now();
    final canNextYear = year < now.year;
    final canNextMonth =
        year < now.year || (year == now.year && month < now.month);
    final periodTitle = switch (period) {
      _RankPeriod.month => '$year年$month月',
      _RankPeriod.year => '$year年',
      _RankPeriod.all => '全部历史',
    };

    return ResponsiveShell(
      padding: EdgeInsets.zero,
      child: RefreshIndicator(
        onRefresh: () async => onRefresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all(pad),
          children: [
            // Period selector & date stepper
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<_RankPeriod>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      textStyle: WidgetStatePropertyAll(
                        TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(value: _RankPeriod.month, label: Text('按月')),
                      ButtonSegment(value: _RankPeriod.year, label: Text('按年')),
                      ButtonSegment(value: _RankPeriod.all, label: Text('累计')),
                    ],
                    selected: {period},
                    onSelectionChanged: (s) => onPeriodChanged(s.first),
                  ),
                ),
                if (period != _RankPeriod.all) ...[
                  const SizedBox(width: T.s2),
                  Container(
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(T.rInput),
                      border: Border.all(color: palette.borderSoft),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: period == _RankPeriod.month ? '上个月' : '上一年',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 30,
                          ),
                          onPressed: () => period == _RankPeriod.month
                              ? onShiftMonth(-1)
                              : onShiftYear(-1),
                          icon: const Icon(Icons.chevron_left, size: 17),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            periodTitle,
                            style: palette.mono(
                              size: 12,
                              weight: FontWeight.w600,
                              color: palette.text1,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: period == _RankPeriod.month ? '下个月' : '下一年',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 30,
                          ),
                          onPressed: (period == _RankPeriod.month
                                  ? canNextMonth
                                  : canNextYear)
                              ? () => period == _RankPeriod.month
                                    ? onShiftMonth(1)
                                    : onShiftYear(1)
                              : null,
                          icon: const Icon(Icons.chevron_right, size: 17),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),

            // Attribution issue notice (if any affected months)
            if (report.issues.isNotEmpty && affectedCount > 0) ...[
              const SizedBox(height: T.s2),
              _IssueBanner(
                affectedCount: affectedCount,
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  isScrollControlled: true,
                  builder: (sheetCtx) => SafeArea(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.7,
                      ),
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(
                          T.s4,
                          0,
                          T.s4,
                          T.s4,
                        ),
                        children: [
                          Text(
                            '待核对月份说明',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: sheetCtx.palette.text1,
                            ),
                          ),
                          const SizedBox(height: T.s2),
                          for (var i = 0; i < report.issues.length; i++) ...[
                            if (i > 0)
                              Divider(
                                height: T.s3,
                                color: sheetCtx.palette.borderSoft,
                              ),
                            EarningsIssueNotice(issue: report.issues[i]),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],

            // Summary KPI card
            const SizedBox(height: T.s3),
            TerminalCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$periodTitle 标的合计收益',
                              style: palette.label(
                                size: 11,
                                color: palette.text3,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              rows.isEmpty
                                  ? '--'
                                  : hidden
                                  ? Formats.masked()
                                  : '${totalProfit >= 0 ? '+' : '-'}${Formats.money(totalProfit.abs(), 'CNY')}',
                              style: palette.mono(
                                size: 20,
                                weight: FontWeight.w700,
                                color: rows.isEmpty || hidden
                                    ? palette.text2
                                    : palette.changeColor(totalProfit),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: palette.bg,
                          borderRadius: BorderRadius.circular(T.rInput),
                          border: Border.all(color: palette.borderSoft),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '盈 $gainCount',
                              style: palette.mono(
                                size: 11,
                                weight: FontWeight.w600,
                                color: palette.up,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                              ),
                              child: Text(
                                '·',
                                style: TextStyle(color: palette.text3),
                              ),
                            ),
                            Text(
                              '亏 $lossCount',
                              style: palette.mono(
                                size: 11,
                                weight: FontWeight.w600,
                                color: palette.down,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (best != null &&
                      (best.profit > 0.005 ||
                          (worst != null && worst.profit < -0.005))) ...[
                    const SizedBox(height: T.s2),
                    Wrap(
                      spacing: T.s2,
                      runSpacing: 6,
                      children: [
                        if (best.profit > 0.005)
                          _HighlightChip(
                            tag: '最赚',
                            name: best.product.name,
                            value: hidden
                                ? '****'
                                : '+${Formats.amountCompact(best.profit)}',
                            color: palette.up,
                            onTap: () => _openInstrument(context, best!.product),
                          ),
                        if (worst != null && worst.profit < -0.005)
                          _HighlightChip(
                            tag: '最亏',
                            name: worst.product.name,
                            value: hidden
                                ? '****'
                                : Formats.amountCompact(worst.profit),
                            color: palette.down,
                            onTap: () =>
                                _openInstrument(context, worst!.product),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // Filter & sort bar
            const SizedBox(height: T.s2),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TinyTogglePill(
                      label: '全部',
                      selected: filter == _RankFilter.all,
                      onTap: () => onFilterChanged(_RankFilter.all),
                    ),
                    const SizedBox(width: 6),
                    _TinyTogglePill(
                      label: '在持',
                      selected: filter == _RankFilter.held,
                      onTap: () => onFilterChanged(_RankFilter.held),
                    ),
                    const SizedBox(width: 6),
                    _TinyTogglePill(
                      label: '含纯现金',
                      selected: includePureCash,
                      onTap: onToggleIncludePureCash,
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TinyTogglePill(
                      label: '收益额',
                      selected: order == _RankOrder.amount,
                      onTap: () => onOrderChanged(_RankOrder.amount),
                    ),
                    const SizedBox(width: 6),
                    _TinyTogglePill(
                      label: '收益率',
                      selected: order == _RankOrder.rate,
                      onTap: () => onOrderChanged(_RankOrder.rate),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      borderRadius: BorderRadius.circular(T.rInput),
                      onTap: onToggleDirection,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: (descending ? palette.up : palette.down)
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(T.rInput),
                          border: Border.all(
                            color: (descending ? palette.up : palette.down)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              descending ? '红榜' : '黑榜',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: descending ? palette.up : palette.down,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              descending
                                  ? Icons.arrow_downward_rounded
                                  : Icons.arrow_upward_rounded,
                              size: 12,
                              color: descending ? palette.up : palette.down,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),

            const SizedBox(height: T.s2),
            if (rows.isEmpty)
              TerminalCard(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: T.s5),
                  child: Center(
                    child: Text(
                      period == _RankPeriod.month &&
                              affectedMonths.contains(month)
                          ? '$periodTitle 数据待核对，点击上方提示可重建快照'
                          : '$periodTitle 暂无标的收益记录',
                      style: palette.label(size: 12.5, color: palette.text3),
                    ),
                  ),
                ),
              )
            else
              TerminalCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: T.s3,
                  vertical: T.s1,
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0) Divider(height: 1, color: palette.borderSoft),
                      _ProductRankRow(
                        rank: i + 1,
                        entry: rows[i],
                        maxAbsProfit: maxAbs,
                        hidden: hidden,
                        onTap: () =>
                            _openInstrument(context, rows[i].product),
                      ),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: T.s2),
            Text(
              '点击任意标的进入「持仓跟踪」查看历史收益曲线与 12 个月盈亏柱图',
              textAlign: TextAlign.center,
              style: palette.label(size: 11, color: palette.text3),
            ),
          ],
        ),
      ),
    );
  }

  static Set<int> _affectedMonths(
    List<EarningsAttributionIssue> issues,
    int year,
  ) {
    final prefix = '$year-';
    final months = <int>{};
    for (final issue in issues) {
      if (!issue.date.startsWith(prefix) || issue.date.length < 7) continue;
      final m = int.tryParse(issue.date.substring(5, 7));
      if (m != null && m >= 1 && m <= 12) months.add(m);
    }
    return months;
  }
}

class _IssueBanner extends StatelessWidget {
  const _IssueBanner({required this.affectedCount, required this.onTap});

  final int affectedCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.warning.withValues(alpha: 0.10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        side: BorderSide(color: palette.warning.withValues(alpha: 0.35)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(T.rInput),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 16, color: palette.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$affectedCount 个月待核对 · 汇总仅计已核对月份',
                  style: palette.label(size: 12, color: palette.warning),
                ),
              ),
              Icon(Icons.chevron_right, size: 16, color: palette.warning),
            ],
          ),
        ),
      ),
    );
  }
}

class _HighlightChip extends StatelessWidget {
  const _HighlightChip({
    required this.tag,
    required this.name,
    required this.value,
    required this.color,
    required this.onTap,
  });

  final String tag;
  final String name;
  final String value;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: color.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        side: BorderSide(color: color.withValues(alpha: 0.28)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(T.rInput),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                tag,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: palette.text1),
                ),
              ),
              const SizedBox(width: 5),
              Text(
                value,
                style: palette.mono(
                  size: 11.5,
                  weight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TinyTogglePill extends StatelessWidget {
  const _TinyTogglePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected
          ? palette.accent.withValues(alpha: 0.14)
          : palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        side: BorderSide(
          color: selected ? palette.accent : palette.borderSoft,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(T.rInput),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? palette.accent : palette.text2,
            ),
          ),
        ),
      ),
    );
  }
}

class _ProductRankRow extends StatelessWidget {
  const _ProductRankRow({
    required this.rank,
    required this.entry,
    required this.maxAbsProfit,
    required this.hidden,
    required this.onTap,
  });

  final int rank;
  final _RankedProduct entry;
  final double maxAbsProfit;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final p = entry.product;
    final profitColor = palette.changeColor(entry.profit);
    final ratio = (entry.profit.abs() / maxAbsProfit).clamp(0.04, 1.0);
    final sparkSeries = _cumulativeSpark(entry.dailyProfits);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Text(
                '$rank',
                textAlign: TextAlign.center,
                style: palette.mono(
                  size: 12,
                  weight: rank <= 3 ? FontWeight.w700 : FontWeight.w500,
                  color: rank <= 3 ? profitColor : palette.text3,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              p.type.icon,
              size: 16,
              color: palette.dataColor(p.type.color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: p.closed ? palette.text2 : palette.text1,
                          ),
                        ),
                      ),
                      if (p.closed) ...[
                        const SizedBox(width: 5),
                        const StatusChip('已清仓'),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: SizedBox(
                      height: 3.5,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: ratio,
                          child: ColoredBox(
                            color: profitColor.withValues(alpha: 0.72),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (sparkSeries.length >= 2) ...[
              const SizedBox(width: 10),
              Sparkline(
                values: sparkSeries,
                color: profitColor,
                width: 42,
                height: 20,
              ),
            ],
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  hidden
                      ? '****'
                      : Formats.signedAmount(entry.profit),
                  style: palette.mono(
                    size: 13,
                    weight: FontWeight.w700,
                    color: hidden ? palette.text2 : profitColor,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  entry.rate == null
                      ? '${entry.days}天'
                      : '${entry.rate! >= 0 ? '+' : ''}${Formats.pct(entry.rate!)}',
                  style: palette.mono(
                    size: 11,
                    color: entry.rate == null
                        ? palette.text3
                        : palette.changeColor(entry.rate!),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 15, color: palette.text3),
          ],
        ),
      ),
    );
  }

  static List<double> _cumulativeSpark(List<double> daily) {
    if (daily.length < 2) return const [];
    final out = <double>[];
    var sum = 0.0;
    for (final d in daily) {
      sum += d;
      out.add(sum);
    }
    return out;
  }
}
