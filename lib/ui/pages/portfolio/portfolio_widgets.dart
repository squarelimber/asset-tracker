import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../data/database.dart';
import '../../../domain/chart_downsample.dart';
import '../../../domain/nice_ticks.dart';
import '../../../domain/portfolio_calculator.dart';
import '../../../domain/range_stats.dart';
import '../../../domain/rate_series.dart';
import '../../../domain/target_allocation.dart';
import '../../../services/market/history_lookup.dart';
import '../../../services/market/history_source.dart';
import '../../../services/market/tencent_history_source.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../components/terminal_choice.dart';
import '../../tokens.dart';
import 'day_detail_sheet.dart';

/// Interactive asset allocation donut + adaptive breakdown list.
///
/// Tapping any slice or category row expands that slice and displays its
/// share & value inside the donut center. When no target allocation plan is
/// configured, the empty "目标/偏离" columns are replaced with clean mini
/// proportion bars to maximize legibility.
class AllocationCard extends ConsumerStatefulWidget {
  const AllocationCard({super.key, required this.summary});

  final PortfolioSummary summary;

  @override
  ConsumerState<AllocationCard> createState() => _AllocationCardState();
}

class _AllocationCardState extends ConsumerState<AllocationCard> {
  int? _selectedIndex;

  void _toggleSelection(int index) {
    setState(() {
      _selectedIndex = _selectedIndex == index ? null : index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final palette = context.palette;
    final hidden = ref.watch(hideAmountsProvider);
    final breakdown = summary.breakdown.where((b) => b.marketValue > 0).toList()
      ..sort((a, b) => b.marketValue.compareTo(a.marketValue));
    if (breakdown.isEmpty) {
      return TerminalCard(
        onTap: () => context.push('/category-earnings'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(child: SectionHeader(label: '资产配置')),
                Icon(Icons.chevron_right, size: 18, color: palette.text3),
              ],
            ),
            const SizedBox(height: T.s1),
            Text('暂无资产配置数据', style: TextStyle(color: palette.text3)),
          ],
        ),
      );
    }
    final total = summary.totalAssets;
    final byCat = <AssetCategory, double>{
      for (final b in summary.categoryBreakdown) b.category: b.marketValue,
    };
    final plan =
        ref.watch(targetAllocationProvider).value ??
        const <AssetCategory, double>{};
    final catEntries = [
      for (final entry in byCat.entries) (cat: entry.key, value: entry.value),
    ]..sort((a, b) => b.value.compareTo(a.value));

    final activeIndex =
        _selectedIndex != null && _selectedIndex! < catEntries.length
        ? _selectedIndex
        : null;
    final selectedEntry = activeIndex == null ? null : catEntries[activeIndex];

    String pp(double dev) {
      final rounded = (dev * 100).round();
      if (rounded == 0) return '0pp';
      return '${rounded > 0 ? '+' : ''}${rounded}pp';
    }

    final hasPlan = catEntries.any((e) => (plan[e.cat] ?? 0) > 0);
    String amountCompact(double v) =>
        hidden ? Formats.masked() : Formats.amountCompact(v);

    return TerminalCard(
      onTap: () => context.push('/category-earnings'),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 390;
          final donutSize = narrow ? 124.0 : 148.0;
          final centerRadius = narrow ? 37.0 : 44.0;
          final baseRadius = narrow ? 16.0 : 18.0;
          final activeRadius = narrow ? 21.0 : 23.0;

          final donutWidget = SizedBox(
            width: donutSize,
            height: donutSize,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Subtle inner disc gives the donut sphere tactile depth.
                Container(
                  width: centerRadius * 1.92,
                  height: centerRadius * 1.92,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.surface2.withValues(alpha: 0.45),
                    border: Border.all(color: palette.borderSoft),
                  ),
                ),
                PieChart(
                  PieChartData(
                    sectionsSpace: 2.5,
                    centerSpaceRadius: centerRadius,
                    startDegreeOffset: -90,
                    pieTouchData: PieTouchData(
                      enabled: true,
                      touchCallback: (event, response) {
                        if (event is FlTapUpEvent) {
                          final idx =
                              response?.touchedSection?.touchedSectionIndex;
                          if (idx == null ||
                              idx < 0 ||
                              idx >= catEntries.length) {
                            if (_selectedIndex != null) {
                              setState(() => _selectedIndex = null);
                            }
                          } else {
                            _toggleSelection(idx);
                          }
                        }
                      },
                    ),
                    sections: [
                      for (var i = 0; i < catEntries.length; i++)
                        PieChartSectionData(
                          value: catEntries[i].value,
                          color: activeIndex == null || activeIndex == i
                              ? catEntries[i].cat.color
                              : catEntries[i].cat.color.withValues(alpha: 0.28),
                          radius: activeIndex == i ? activeRadius : baseRadius,
                          showTitle: false,
                        ),
                    ],
                  ),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                ),
                IgnorePointer(
                  child: SizedBox(
                    width: centerRadius * 1.72,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: selectedEntry == null
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '资产类别',
                                  style: palette.label(
                                    size: 11,
                                    color: palette.text3,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${catEntries.length} 类',
                                  style: palette.mono(
                                    size: narrow ? 14 : 16,
                                    weight: FontWeight.w700,
                                    color: palette.text1,
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  selectedEntry.cat.label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: selectedEntry.cat.color,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  total == 0
                                      ? '--'
                                      : Formats.pct(
                                          selectedEntry.value / total,
                                        ),
                                  style: palette.mono(
                                    size: narrow ? 13 : 15,
                                    weight: FontWeight.w700,
                                    color: palette.text1,
                                  ),
                                ),
                                Text(
                                  amountCompact(selectedEntry.value),
                                  style: palette.mono(
                                    size: 10,
                                    color: palette.text3,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
          );

          final breakdownWidget = hasPlan
              ? _buildTargetBreakdown(
                  palette: palette,
                  catEntries: catEntries,
                  plan: plan,
                  total: total,
                  narrow: narrow,
                  activeIndex: activeIndex,
                  amountCompact: amountCompact,
                  pp: pp,
                )
              : _buildCleanBarBreakdown(
                  palette: palette,
                  catEntries: catEntries,
                  total: total,
                  activeIndex: activeIndex,
                  amountCompact: amountCompact,
                );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: SectionHeader(label: '资产配置')),
                  Icon(Icons.chevron_right, size: 18, color: palette.text3),
                ],
              ),
              const SizedBox(height: T.s2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  donutWidget,
                  const SizedBox(width: T.s3),
                  Expanded(child: breakdownWidget),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// Clean proportion-bar breakdown shown when no target allocation is set.
  Widget _buildCleanBarBreakdown({
    required AppPalette palette,
    required List<({AssetCategory cat, double value})> catEntries,
    required double total,
    required int? activeIndex,
    required String Function(double) amountCompact,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < catEntries.length; i++)
          Builder(
            builder: (context) {
              final e = catEntries[i];
              final share = total > 0 ? (e.value / total).clamp(0.0, 1.0) : 0.0;
              final isSelected = activeIndex == i;
              final dimmed = activeIndex != null && !isSelected;
              return Padding(
                padding: EdgeInsets.only(
                  bottom: i == catEntries.length - 1 ? 0 : 4,
                ),
                child: Material(
                  color: isSelected
                      ? palette.surface2
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(T.rInput),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(T.rInput),
                    onTap: () => _toggleSelection(i),
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 160),
                      opacity: dimmed ? 0.45 : 1.0,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 5,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: e.cat.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    e.cat.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: isSelected
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: palette.text1,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  total == 0 ? '--' : Formats.pct0(share),
                                  style: palette.mono(
                                    size: 12,
                                    weight: FontWeight.w600,
                                    color: palette.text1,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  amountCompact(e.value),
                                  style: palette.mono(
                                    size: 11,
                                    color: palette.text3,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: SizedBox(
                                height: 3.5,
                                child: Stack(
                                  children: [
                                    ColoredBox(
                                      color: palette.surface2,
                                      child: const SizedBox.expand(),
                                    ),
                                    FractionallySizedBox(
                                      widthFactor: share.clamp(0.02, 1.0),
                                      child: ColoredBox(
                                        color: e.cat.color,
                                        child: const SizedBox.expand(),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  /// Target-vs-actual interactive breakdown shown when a target plan exists.
  Widget _buildTargetBreakdown({
    required AppPalette palette,
    required List<({AssetCategory cat, double value})> catEntries,
    required Map<AssetCategory, double> plan,
    required double total,
    required bool narrow,
    required int? activeIndex,
    required String Function(double) amountCompact,
    required String Function(double) pp,
  }) {
    final colWidths = <int, TableColumnWidth>{
      0: const IntrinsicColumnWidth(),
      1: narrow ? const FixedColumnWidth(46) : const FixedColumnWidth(40),
      2: narrow ? const FixedColumnWidth(36) : const FixedColumnWidth(64),
      3: narrow ? const FixedColumnWidth(48) : const FixedColumnWidth(36),
      if (!narrow) 4: const FixedColumnWidth(48),
    };
    return Align(
      alignment: Alignment.centerRight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          columnWidths: colWidths,
          children: [
            TableRow(
              children: [
                const Text(''),
                Text(
                  '实际',
                  textAlign: TextAlign.end,
                  style: palette.label(size: 11, color: palette.text3),
                ),
                if (!narrow)
                  Text(
                    '金额',
                    textAlign: TextAlign.end,
                    style: palette.label(size: 11, color: palette.text3),
                  ),
                Text(
                  '目标',
                  textAlign: TextAlign.end,
                  style: palette.label(size: 11, color: palette.text3),
                ),
                Text(
                  '偏离',
                  textAlign: TextAlign.end,
                  style: palette.label(size: 11, color: palette.text3),
                ),
              ],
            ),
            for (var i = 0; i < catEntries.length; i++)
              _buildTargetRow(
                index: i,
                entry: catEntries[i],
                targetPct: (plan[catEntries[i].cat] ?? 0) / 100,
                total: total,
                narrow: narrow,
                palette: palette,
                isSelected: activeIndex == i,
                dimmed: activeIndex != null && activeIndex != i,
                amountCompact: amountCompact,
                pp: pp,
              ),
          ],
        ),
      ),
    );
  }

  TableRow _buildTargetRow({
    required int index,
    required ({AssetCategory cat, double value}) entry,
    required double targetPct,
    required double total,
    required bool narrow,
    required AppPalette palette,
    required bool isSelected,
    required bool dimmed,
    required String Function(double) amountCompact,
    required String Function(double) pp,
  }) {
    final actualPct = total > 0 ? entry.value / total : 0.0;
    final dev = actualPct - targetPct;
    final devColor = _devColor(palette, dev);
    final opacity = dimmed ? 0.45 : 1.0;

    Widget wrapTap(Widget child) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleSelection(index),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: opacity,
        child: child,
      ),
    );

    return TableRow(
      decoration: isSelected
          ? BoxDecoration(
              color: palette.surface2,
              borderRadius: BorderRadius.circular(T.rInput),
            )
          : null,
      children: [
        wrapTap(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: entry.cat.color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  entry.cat.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: palette.text1,
                  ),
                ),
              ],
            ),
          ),
        ),
        wrapTap(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: narrow
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        total == 0 ? '--' : Formats.pct0(actualPct),
                        style: palette.mono(size: 12, color: palette.text1),
                      ),
                      Text(
                        amountCompact(entry.value),
                        style: palette.mono(size: 11, color: palette.text3),
                      ),
                    ],
                  )
                : Text(
                    total == 0 ? '--' : Formats.pct0(actualPct),
                    textAlign: TextAlign.end,
                    style: palette.mono(size: 12, color: palette.text1),
                  ),
          ),
        ),
        if (!narrow)
          wrapTap(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Text(
                amountCompact(entry.value),
                textAlign: TextAlign.end,
                style: palette.mono(size: 11, color: palette.text3),
              ),
            ),
          ),
        wrapTap(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              Formats.pct0(targetPct),
              textAlign: TextAlign.end,
              style: palette.mono(size: 12, color: palette.text2),
            ),
          ),
        ),
        wrapTap(
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 5, 3, 5),
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: devColor == palette.text3
                      ? palette.surface2
                      : devColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(T.rInput),
                ),
                child: Text(
                  total > 0 ? pp(dev) : '--',
                  style: palette.mono(
                    size: 11,
                    weight: FontWeight.w600,
                    color: devColor,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 偏离着色：超配（实际 > 目标）红、低配绿、±0.5pp 内视为持平灰。
  static Color _devColor(AppPalette palette, double dev) {
    if (dev > 0.005) return palette.up;
    if (dev < -0.005) return palette.down;
    return palette.text3;
  }
}

/// Net worth and return trends with range statistics and benchmark overlays.
class NetWorthChart extends ConsumerStatefulWidget {
  const NetWorthChart({
    super.key,
    this.clock = DateTime.now,
    this.range,
    this.customFrom,
    this.customTo,
    this.effectiveStartDate,
    this.onRangeChanged,
  });

  final DateTime Function() clock;
  final RangeOption? range;
  final DateTime? customFrom;
  final DateTime? customTo;

  /// Optional lower-bound date (`yyyy-MM-dd`) that filters out incomplete
  /// pre-start historical snapshots across all preset ranges.
  final String? effectiveStartDate;

  /// Notifies parent when the user changes the range or custom dates so
  /// sibling cards (such as Portfolio Performance) stay in sync.
  final void Function(RangeOption range, DateTime? customFrom, DateTime? customTo)?
      onRangeChanged;

  @override
  ConsumerState<NetWorthChart> createState() => _NetWorthChartState();
}

class _NetWorthChartState extends ConsumerState<NetWorthChart> {
  RangeOption _range = RangeOption.ytd;

  DateTime? _customFrom;
  DateTime? _customTo;
  _TrendView _view = _TrendView.returnRate;

  RangeOption get _activeRange => widget.range ?? _range;
  DateTime? get _activeCustomFrom =>
      widget.range != null ? widget.customFrom : _customFrom;
  DateTime? get _activeCustomTo =>
      widget.range != null ? widget.customTo : _customTo;

  void _selectRange(RangeOption next, {DateTime? from, DateTime? to}) {
    final nextFrom = from ?? _activeCustomFrom;
    final nextTo = to ?? _activeCustomTo;
    setState(() {
      _range = next;
      _customFrom = nextFrom;
      _customTo = nextTo;
    });
    widget.onRangeChanged?.call(next, nextFrom, nextTo);
  }

  /// Benchmark indexes: symbol, label, line color.
  static const _benchIndexes = [
    (code: 'sh000300', label: '沪深300', color: Color(0xFF64B5F6)),
    (code: 'sh000001', label: '上证指数', color: Color(0xFF81C784)),
    (code: 'sh000016', label: '上证50', color: Color(0xFFBA68C8)),
    (code: 'sz399006', label: '创业板指', color: Color(0xFFFFB74D)),
  ];

  /// Max overlaid index lines: more than this is unreadable on a phone.
  static const _maxBenchmarks = 3;

  Set<String> _benchSelected = {};
  Map<String, HistoryPriceLookup> _benchData = {};

  Color _benchColor(String code) =>
      _benchIndexes.firstWhere((b) => b.code == code).color;

  /// 某个已选指数在当前区间（[list] 首末快照）内的累计收益率小标签，
  /// 颜色沿用指数曲线色；数据缺失时返回空。
  Widget _benchRangePct(String code, List<SnapshotRow> list) {
    final lookup = _benchData[code];
    if (lookup == null || list.isEmpty) return const SizedBox.shrink();
    final idx = _benchIndexes.firstWhere((b) => b.code == code);
    final first = lookup.priceOnOrBefore(list.first.date);
    final last = lookup.priceOnOrBefore(list.last.date);
    if (first == null || last == null || first <= 0) {
      return const SizedBox.shrink();
    }
    final pct = (last / first - 1) * 100;
    return Text(
      '${idx.label} ${pct >= 0 ? '+' : ''}${Formats.pct(pct / 100)}',
      style: context.palette.mono(
        size: 10,
        color: context.palette.dataColor(idx.color),
      ),
    );
  }

  Future<void> _showBenchmarkPanel() async {
    final selection = {..._benchSelected};
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '指数对比',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: context.palette.text1,
                  ),
                ),
                const SizedBox(height: T.s2),
                Text(
                  '在收益率视图中显示。已选 ${selection.length} / $_maxBenchmarks',
                  style: context.palette.label(size: 12),
                ),
                const SizedBox(height: T.s3),
                Wrap(
                  spacing: T.s2,
                  runSpacing: T.s1,
                  children: [
                    for (final b in _benchIndexes)
                      FilterChip(
                        label: Text(b.label),
                        selected: selection.contains(b.code),
                        onSelected:
                            selection.length == _maxBenchmarks &&
                                !selection.contains(b.code)
                            ? null
                            : (selected) => setSheetState(() {
                                if (selected) {
                                  selection.add(b.code);
                                } else {
                                  selection.remove(b.code);
                                }
                              }),
                      ),
                  ],
                ),
                const SizedBox(height: T.s4),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: T.s2,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, selection),
                      child: const Text('应用'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _benchSelected = result;
      if (result.isNotEmpty) _view = _TrendView.returnRate;
    });
    await _loadBenchmarks();
  }

  Future<void> _loadBenchmarks() async {
    final missing = _benchSelected
        .where((code) => !_benchData.containsKey(code))
        .toList();
    if (missing.isEmpty) return;
    final now = widget.clock();
    // Sina K-lines have no CORS support; the web build uses Tencent's.
    final HistoryDataSource source = kIsWeb
        ? TencentHistorySource()
        : SinaKLineSource();
    final data = <String, HistoryPriceLookup>{};
    for (final code in missing) {
      try {
        final history = await source.fetch(
          code,
          now.subtract(const Duration(days: 1500)),
          now,
        );
        if (history.isNotEmpty) {
          data[code] = HistoryPriceLookup(history);
        }
      } catch (_) {
        // Skip failed index.
      }
    }
    if (mounted && data.isNotEmpty) {
      setState(() => _benchData = {..._benchData, ...data});
    }
  }

  Future<void> _pickCustomRange() async {
    final now = widget.clock();
    final effParsed = widget.effectiveStartDate != null
        ? DateTime.tryParse(widget.effectiveStartDate!)
        : null;
    final floor = (effParsed != null && !effParsed.isAfter(now))
        ? effParsed
        : DateTime(2000);
    final rawInitial = _activeCustomFrom ?? now.subtract(const Duration(days: 90));
    final initialFrom = rawInitial.isBefore(floor)
        ? floor
        : (rawInitial.isAfter(now) ? now : rawInitial);
    final from = await showDatePicker(
      context: context,
      initialDate: initialFrom,
      firstDate: floor,
      lastDate: now,
      helpText: widget.effectiveStartDate == null
          ? '选择起始日期'
          : '选择起始日期（不早于 ${widget.effectiveStartDate}）',
    );
    if (from == null || !mounted) return;
    final previousTo = _activeCustomTo;
    final to = await showDatePicker(
      context: context,
      initialDate: previousTo != null && !previousTo.isBefore(from)
          ? (previousTo.isAfter(now) ? now : previousTo)
          : now,
      firstDate: from,
      lastDate: now,
      helpText: '选择结束日期',
    );
    if (to == null || !mounted) return;
    _selectRange(RangeOption.custom, from: from, to: to);
  }

  void _showReturnMethodDialog(BuildContext context) {
    final startNote = widget.effectiveStartDate == null
        ? ''
        : '\n\n当前复盘口径已设定起始日 ${widget.effectiveStartDate}，更早历史快照已自动过滤。';
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('收益率口径'),
        content: Text(
          '用相邻快照之间的盈亏除以该段期初资产，再逐段复利。'
          '收益率估算将本金变化视为发生在每段期末，并与指数同起点对比。$startNote',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshots = ref.watch(snapshotsProvider);
    final p = context.palette;
    final now = widget.clock();
    final visibleRanges = const RangeStatsCalculator().visibleRangeOptions(
      now: now,
      effectiveStartDate: widget.effectiveStartDate,
    );
    final effStartDate = widget.effectiveStartDate;
    final customOutOfRange =
        _activeRange == RangeOption.custom &&
        effStartDate != null &&
        _activeCustomTo != null &&
        Formats.date(_activeCustomTo!).compareTo(effStartDate) < 0;
    final effectiveRange =
        (!customOutOfRange && visibleRanges.contains(_activeRange))
        ? _activeRange
        : RangeOption.all;
    final clampedCustomFrom = _activeCustomFrom != null &&
            effStartDate != null &&
            Formats.date(_activeCustomFrom!).compareTo(effStartDate) < 0
        ? (DateTime.tryParse(effStartDate) ?? _activeCustomFrom)
        : _activeCustomFrom;
    return TerminalCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 1: Title + compact info icon on left, crisp pill switcher on right
          Row(
            children: [
              Text(
                '净值趋势',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: p.text1,
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                borderRadius: BorderRadius.circular(T.rPill),
                onTap: () => _showReturnMethodDialog(context),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(Icons.info_outline, size: 14, color: p.text3),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(T.rInput),
                  border: Border.all(color: p.borderSoft),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final view in _TrendView.values)
                      InkWell(
                        borderRadius: BorderRadius.circular(T.rInput - 2),
                        onTap: () => setState(() => _view = view),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _view == view ? p.surface : Colors.transparent,
                            borderRadius: BorderRadius.circular(T.rInput - 2),
                            border: _view == view
                                ? Border.all(color: p.borderSoft)
                                : null,
                          ),
                          child: Text(
                            view == _TrendView.returnRate ? '收益率' : '净值',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: _view == view
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: _view == view ? p.text1 : p.text3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: T.s2),
          // Row 2: Compact pill range bar (single row on standard phones, clean wrap on ultra-narrow screens)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: p.surface2.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(T.rInput + 2),
              border: Border.all(color: p.borderSoft),
            ),
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                for (final option in visibleRanges)
                  TerminalChoice(
                    label: option.label,
                    selected: effectiveRange == option,
                    compact: true,
                    onPressed: option == RangeOption.custom
                        ? _pickCustomRange
                        : () => _selectRange(option),
                  ),
              ],
            ),
          ),
          const SizedBox(height: T.s2),
          if (effectiveRange == RangeOption.custom &&
              clampedCustomFrom != null &&
              _activeCustomTo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: T.s2),
              child: Text(
                '${Formats.date(clampedCustomFrom)} 至 ${Formats.date(_activeCustomTo!)}',
                style: p.mono(size: 11, color: p.text2),
              ),
            ),
          snapshots.when(
            data: (all) {
              final list = const RangeStatsCalculator().filterForRange(
                all,
                range: effectiveRange,
                now: now,
                customFrom: clampedCustomFrom,
                customTo: _activeCustomTo,
                effectiveStartDate: widget.effectiveStartDate,
              );
              if (list.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      all.isEmpty ? '暂无净值记录' : '所选区间没有净值记录',
                      style: TextStyle(color: p.text3),
                    ),
                  ),
                );
              }
              final stats = const RangeStatsCalculator().compute(list);
              final isRate = _view == _TrendView.returnRate;
              final showBenchmarks =
                  isRate && _benchSelected.any(_benchData.containsKey);
              const rateCalculator = RateSeriesCalculator();
              final rates = rateCalculator.ratesOf(list);
              final rateDelta = list.length < 2 ? null : rates.last;
              final rateAnnualized = rateCalculator.annualizedRangeRate(
                list,
                rateDelta,
              );
              final mainValue = isRate
                  ? (rateDelta ?? 0)
                  : (stats?.profit ?? 0);
              final mainPct = isRate
                  ? (rateDelta ?? 0) / 100
                  : (stats?.profitPct ?? 0);
              final color = p.changeColor(mainValue);
              final hideAmounts = ref.watch(hideAmountsProvider);
              String moneyText(double v) =>
                  hideAmounts ? Formats.masked() : Formats.money(v);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (stats != null) ...[
                    // Hero readout row: primary metric left, benchmark compare action right
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                isRate ? '区间收益率' : '区间盈亏',
                                style: p.label(size: 11, color: p.text3),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      isRate
                                          ? '${mainValue >= 0 ? '+' : ''}${Formats.pct(mainPct)}'
                                          : '${mainValue >= 0 ? '+' : ''}${moneyText(mainValue)}',
                                      style: p.mono(
                                        size: 22,
                                        weight: FontWeight.w700,
                                        color: color,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      isRate
                                          ? '${stats.profit >= 0 ? '+' : ''}${moneyText(stats.profit)}'
                                          : '${stats.profitPct >= 0 ? '+' : ''}${Formats.pct(stats.profitPct)}',
                                      style: p.mono(
                                        size: 12,
                                        color: isRate ? p.text2 : color,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                () {
                                  final firstDate = list.first.date;
                                  final lastDate = list.last.date;
                                  final shortEnd =
                                      firstDate.length >= 4 &&
                                              lastDate.length >= 10 &&
                                              firstDate.substring(0, 4) ==
                                                  lastDate.substring(0, 4)
                                          ? lastDate.substring(5)
                                          : lastDate;
                                  final span = '$firstDate ~ $shortEnd';
                                  return isRate
                                      ? '年化 ${rateAnnualized == null ? '--' : Formats.pct(rateAnnualized)}'
                                            ' · ${stats.days} 天 ($span)'
                                      : '统计区间 ${stats.days} 天 ($span)';
                                }(),
                                style: p.mono(size: 11, color: p.text3),
                              ),
                              if (showBenchmarks)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Wrap(
                                    spacing: 10,
                                    runSpacing: 2,
                                    children: [
                                      for (final code in _benchSelected)
                                        if (_benchData.containsKey(code))
                                          _benchRangePct(code, list),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          borderRadius: BorderRadius.circular(T.rPill),
                          onTap: _showBenchmarkPanel,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: _benchSelected.isNotEmpty
                                  ? p.accent.withValues(alpha: 0.14)
                                  : p.surface2,
                              borderRadius: BorderRadius.circular(T.rPill),
                              border: Border.all(
                                color: _benchSelected.isNotEmpty
                                    ? p.accent.withValues(alpha: 0.45)
                                    : p.borderSoft,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.compare_arrows,
                                  size: 13,
                                  color: _benchSelected.isNotEmpty
                                      ? p.accent
                                      : p.text2,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _benchSelected.isEmpty
                                      ? '指数对比'
                                      : '对比 (${_benchSelected.length})',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: _benchSelected.isNotEmpty
                                        ? p.accent
                                        : p.text2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  // Legend above the chart (no overlay).
                  if (showBenchmarks)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        children: [
                          _LegendDot(gradient: context.palette.trendGradient, label: '资产'),
                          for (final code in _benchSelected)
                            if (_benchData.containsKey(code))
                              _LegendDot(
                                color: context.palette.dataColor(_benchColor(code)),
                                label: _benchIndexes
                                    .firstWhere((b) => b.code == code)
                                    .label,
                              ),
                        ],
                      ),
                    ),
                  _TrendChart(
                    list: list,
                    view: _view,
                    rates: rates,
                    hideAmounts: hideAmounts,
                    benchmarks: {
                      for (final code in _benchSelected)
                        if (_benchData.containsKey(code))
                          code: _BenchSeries(
                            name: _benchIndexes
                                .firstWhere((b) => b.code == code)
                                .label,
                            color: _benchColor(code),
                            lookup: _benchData[code]!,
                          ),
                    },
                    onDayTap: (date) => _showDayDetail(context, date),
                  ),
                ],
              );
            },
            loading: () => const SizedBox(
              height: 220,
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.all(24),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('净值数据加载失败', style: context.palette.mono(size: 12, color: context.palette.text2)),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => ref.invalidate(snapshotsProvider),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Bottom sheet with the per-holding breakdown of the tapped day.
  Future<void> _showDayDetail(BuildContext context, String date) async {
    final day = DateTime.tryParse(date);
    if (day == null) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DayDetailSheet(date: day),
    );
  }
}

enum _TrendView { returnRate, netValue }

/// One benchmark index overlay series.
class _BenchSeries {
  const _BenchSeries({
    required this.name,
    required this.color,
    required this.lookup,
  });

  final String name;
  final Color color;
  final HistoryPriceLookup lookup;
}

class _TrendChart extends StatefulWidget {
  const _TrendChart({
    required this.list,
    required this.view,
    required this.rates,
    required this.hideAmounts,
    this.benchmarks = const {},
    this.onDayTap,
  });

  final List<SnapshotRow> list;

  /// Current view mode.
  final _TrendView view;

  /// Daily return rates (%) aligned with [list] (return-rate view).
  final List<double> rates;

  /// Privacy toggle: masks monetary labels and tooltips.
  final bool hideAmounts;

  /// Selected benchmark indexes (code -> series).
  final Map<String, _BenchSeries> benchmarks;

  /// Called with the tapped snapshot date (yyyy-MM-dd).
  final ValueChanged<String>? onDayTap;

  @override
  State<_TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<_TrendChart> {
  final _hoverIndex = ValueNotifier<int?>(null);
  String? _selectedDate;

  @override
  void dispose() {
    _hoverIndex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.list;
    final view = widget.view;
    final rates = widget.rates;
    final hideAmounts = widget.hideAmounts;
    final palette = context.palette;

    // Keep measurements neutral; P&L readouts carry red/green semantics.
    final isRate = view == _TrendView.returnRate;
    // Normalize the asset series to start at 0% at the range start, so it
    // shares the same baseline as the normalized index benchmarks: both
    // series compare the return over the selected range.
    final rateBase = isRate && rates.isNotEmpty ? rates.first : 0.0;

    final rawPoints = <FlSpot>[];
    for (var i = 0; i < list.length; i++) {
      final v = isRate ? rates[i] - rateBase : list[i].totalValue;
      rawPoints.add(FlSpot(i.toDouble(), v));
    }
    // Benchmarks: normalized return rates (%), same start point as the
    // portfolio return-rate view: (price / base - 1) * 100.
    final benchRaw = <_BenchSeries, List<FlSpot>>{};
    if (isRate) {
      for (final entry in widget.benchmarks.entries) {
        final series = entry.value;
        final spots = <FlSpot>[];
        var base = 0.0;
        for (var i = 0; i < list.length; i++) {
          final idx = series.lookup.priceOnOrBefore(list[i].date);
          if (idx == null || idx <= 0) continue;
          if (base == 0) base = idx;
          spots.add(FlSpot(i.toDouble(), (idx / base - 1) * 100));
        }
        if (spots.isNotEmpty) benchRaw[series] = spots;
      }
    }

    // Y range from the full (pre-downsampled) data so the plot never clips.
    var minV = double.infinity;
    var maxV = double.negativeInfinity;
    for (final p in rawPoints) {
      if (p.y < minV) minV = p.y;
      if (p.y > maxV) maxV = p.y;
    }
    for (final spots in benchRaw.values) {
      for (final s in spots) {
        if (s.y < minV) minV = s.y;
        if (s.y > maxV) maxV = s.y;
      }
    }
    if (rawPoints.isEmpty) minV = 0;
    if (rawPoints.isEmpty) maxV = 0;
    final span = maxV - minV;
    final pad = span == 0
        ? (maxV.abs() > 0 ? maxV.abs() * 0.05 : (isRate ? 1.0 : 100.0))
        : span * 0.12;
    // "Nice" axis: a 1/2/5×10ⁿ step with labels aligned to it, so ticks are
    // always evenly spaced human-friendly values (3.0/3.1/3.2) instead of the
    // raw min/max fl_chart force-includes — which overlap on small ranges.
    final ticks = NiceAxis.ticks(minV - pad, maxV + pad);
    final axisMin = ticks.ticks.first;
    final axisMax = ticks.ticks.last;
    final longRange = list.length > 250;
    // Axis labels use the step's precision; the tooltip keeps 2 decimals.
    String pctLabel(double pctPoints, int decimals) {
      final rounded = double.parse(pctPoints.toStringAsFixed(decimals));
      final sign = rounded < 0 ? '-' : (rounded > 0 ? '+' : '');
      return '$sign${rounded.abs().toStringAsFixed(decimals)}%';
    }

    String valueText(double v) => isRate
        ? pctLabel(v, ticks.decimals)
        : hideAmounts
        ? Formats.masked()
        : Formats.amountCompact(v);
    const ds = ChartDownsample();
    List<FlSpot> toSpots(List<ChartPoint> pts) => [
      for (final p in pts) FlSpot(p.x, p.y),
    ];
    final points = toSpots(
      ds.downsample([for (final p in rawPoints) (x: p.x, y: p.y)]),
    );
    final benchSeries = <_BenchSeries, List<FlSpot>>{
      for (final entry in benchRaw.entries)
        entry.key: toSpots(
          ds.downsample([for (final p in entry.value) (x: p.x, y: p.y)]),
        ),
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        // Date ticks: roughly one per 80px of plot width, at least 3.
        // plotLeft must stay in sync with the leftTitles reservedSize below.
        // On a phone the Y gutter is sized to the widest tick label (measured
        // with the real font) instead of a fixed 48px, so the plot starts as
        // far left as the labels allow and the display area grows. Desktop
        // keeps a fixed comfortable 48px gutter.
        final isPhone = Responsive.isPhone(context);
        final yLabelSize = isPhone ? 8.0 : 10.0;
        late final double plotLeft;
        if (!isPhone) {
          plotLeft = 48.0;
        } else {
          final labelStyle = context.palette.mono(size: yLabelSize, color: context.palette.text3);
          final tp = TextPainter(textDirection: TextDirection.ltr);
          var widest = 0.0;
          for (final tick in ticks.ticks) {
            tp.text = TextSpan(text: valueText(tick), style: labelStyle);
            tp.layout();
            if (tp.width > widest) widest = tp.width;
          }
          // 22px floor keeps a readable gap even for tiny labels; the 44px
          // cap prevents an oversized tick from eating the whole card.
          plotLeft = (widest + 3.0).clamp(22.0, 44.0);
        }
        const plotBottom = 24.0;
        final plotWidth = (constraints.maxWidth - plotLeft).clamp(
          0.0,
          double.infinity,
        );
        final labelCount = (plotWidth / 110).floor().clamp(
          3,
          list.length.clamp(3, 10),
        );
        final xInterval = (list.length / labelCount).ceilToDouble();
        // 横向优先：趋势图的价值在于横向长度，纵向保持紧凑（扁矩形）。
        // 手机 ~150px、桌面 ~210px 高度，配合窄 Y 刻度让「长」感更突出。
        final chartHeight = isPhone ? 168.0 : 216.0;
        final plotSize = Size(
          (constraints.maxWidth - plotLeft).clamp(0.0, double.infinity),
          (chartHeight - plotBottom).clamp(0.0, double.infinity),
        );
        final lastValue = isRate
            ? (rates.isEmpty ? 0.0 : rates.last - rateBase)
            : list.last.totalValue;

        final selected = list.indexWhere((row) => row.date == _selectedDate);
        // 区间/视图切换时图表渐显（克制：250ms 淡入）。
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSwitcher(
              key: ValueKey(
                '${widget.view.name}-${widget.list.length}-'
                '${widget.list.isEmpty ? 0 : widget.list.last.date}',
              ),
              duration: const Duration(milliseconds: 250),
              switchInCurve: Curves.easeOut,
              child: SizedBox(
                height: chartHeight,
                child: Stack(
                  children: [
                    LineChart(
                      LineChartData(
                        minY: axisMin,
                        maxY: axisMax,
                        gridData: FlGridData(
                          show: true,
                          drawVerticalLine: false,
                          horizontalInterval: ticks.step,
                          getDrawingHorizontalLine: (v) => FlLine(
                            color: palette.borderSoft,
                            strokeWidth: 1,
                            dashArray: const [4, 4],
                          ),
                        ),
                        borderData: FlBorderData(show: false),
                        extraLinesData: isRate && axisMin < 0 && axisMax > 0
                            ? ExtraLinesData(
                                horizontalLines: [
                                  HorizontalLine(
                                    y: 0,
                                    color: palette.text3.withValues(alpha: 0.45),
                                    strokeWidth: 1,
                                    dashArray: const [3, 3],
                                  ),
                                ],
                              )
                            : const ExtraLinesData(),
                        titlesData: FlTitlesData(
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: plotLeft,
                              interval: ticks.step,
                              // Right-align labels inside the reserved gutter so
                              // they sit flush against the plot edge — the first
                              // data point then starts right at the axis instead of
                              // floating in a blank gap. The minimum tick gets extra
                              // bottom padding so it clears the X-axis date label
                              // (左下角 -4% 与 1月 不再贴紧).
                              getTitlesWidget: (v, meta) {
                                final isMin =
                                    (v - axisMin).abs() < ticks.step / 2;
                                return Align(
                                  alignment: Alignment.centerRight,
                                  child: Padding(
                                    padding: EdgeInsets.only(
                                      bottom: isMin ? 10 : 0,
                                    ),
                                    child: Text(
                                      valueText(v),
                                      style: context.palette.mono(
                                        size: yLabelSize,
                                        color: context.palette.text3,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              interval: xInterval,
                              reservedSize: 24,
                              getTitlesWidget: (v, meta) {
                                final i = v.toInt();
                                if (i < 0 || i >= list.length) {
                                  return const SizedBox.shrink();
                                }
                                final d = DateTime.tryParse(list[i].date);
                                if (d == null) return const SizedBox.shrink();
                                // 长区间用「M」或「yy/M」压缩标签，避免标签宽度
                                // 撞到 Y 轴；短区间用「M-d」。
                                final label = longRange
                                    ? (list.length > 600
                                          ? '${d.year % 100}/${d.month}'
                                          : '${d.month}月')
                                    : '${d.month}-${d.day}';
                                // 首/尾标签缩进，避免贴住 Y 轴刻度和右缘。
                                final leftPad = i == 0 ? 8.0 : 0.0;
                                return Padding(
                                  padding: EdgeInsets.only(left: leftPad),
                                  child: Text(
                                    label,
                                    style: context.palette.mono(size: 10, color: context.palette.text3),
                                  ),
                                );
                              },
                            ),
                          ),
                          topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                          rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false),
                          ),
                        ),
                        lineTouchData: LineTouchData(
                          // The custom overlay below owns the crosshair and label.
                          // Keep the touch callback without drawing a second tooltip.
                          handleBuiltInTouches: false,
                          touchCallback: (event, response) {
                            // Lines can be sampled at different dates and sorted
                            // by touch distance. The overlay describes the asset,
                            // so never use a benchmark's point as its date.
                            final idx = trendAssetSpotIndex(
                              response?.lineBarSpots,
                            );
                            final ended =
                                event is FlPanEndEvent ||
                                event is FlPanCancelEvent ||
                                event is FlPointerExitEvent ||
                                event is FlTapCancelEvent;
                            if (!ended &&
                                idx != null &&
                                idx >= 0 &&
                                idx < list.length) {
                              _hoverIndex.value = idx;
                            } else {
                              _hoverIndex.value = null;
                            }

                            if (event is FlTapUpEvent &&
                                idx != null &&
                                idx >= 0 &&
                                idx < list.length) {
                              setState(() => _selectedDate = list[idx].date);
                            }
                          },
                        ),
                        lineBarsData: [
                          LineChartBarData(
                            spots: points,
                            isCurved: false,
                            color: palette.trendFrom,
                            barWidth: 2.0,
                            dotData: const FlDotData(show: false),
                            belowBarData: BarAreaData(
                              show: true,
                              gradient: palette.trendAreaGradient,
                            ),
                          ),
                          for (final entry in benchSeries.entries)
                            LineChartBarData(
                              spots: entry.value,
                              isCurved: false,
                              curveSmoothness: 0.25,
                              color: palette.dataColor(entry.key.color).withValues(alpha: 0.8),
                              barWidth: 1.5,
                              dotData: const FlDotData(show: false),
                            ),
                        ],
                      ),
                    ),
                    if (points.isNotEmpty)
                      Positioned(
                        left: plotLeft,
                        top: 0,
                        width: plotSize.width,
                        height: plotSize.height,
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation: _hoverIndex,
                            builder: (context, _) => CustomPaint(
                              size: plotSize,
                              painter: _TrendOverlayPainter(
                                hoverIndex:
                                    _hoverIndex.value ??
                                    (selected < 0 ? null : selected),
                                list: list,
                                view: view,
                                rates: rates,
                                axisMin: axisMin,
                                axisMax: axisMax,
                                firstX: points.first.x,
                                xSpan: points.last.x - points.first.x,
                                lastX: points.last.x,
                                lastValue: lastValue,
                                hideAmounts: hideAmounts,
                                palette: palette,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            if (widget.onDayTap != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: selected < 0
                      ? null
                      : () => widget.onDayTap!.call(list[selected].date),
                  child: Text(selected < 0 ? '点按曲线选择日期' : '查看当日明细'),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The chart's first line is the portfolio; benchmark spots may sort first.
int? trendAssetSpotIndex(List<LineBarSpot>? spots) {
  if (spots == null) return null;
  for (final spot in spots) {
    if (spot.barIndex == 0) return spot.x.toInt();
  }
  return null;
}

/// 走势图悬停/按压时的信息标签行：[日期, 数值, 较上次快照?]。
/// 数值口径与图表一致：净值模式显示金额（隐私掩码生效），收益率模式
/// 显示区间涨跌幅百分比；资产变化为相邻快照的总资产差额，可能包含资金进出。
List<String> trendHoverLabelLines({
  required List<SnapshotRow> list,
  required bool isRate,
  required List<double> rates,
  required int index,
  required bool hideAmounts,
}) {
  if (index < 0 || index >= list.length) return const [];
  final row = list[index];
  final date = DateTime.tryParse(row.date);
  final lines = <String>[date == null ? row.date : Formats.date(date)];
  if (isRate) {
    final rate = index < rates.length ? rates[index] - rates.first : null;
    lines.add(
      rate == null ? '--' : '${rate >= 0 ? '+' : ''}${Formats.pct(rate / 100)}',
    );
  } else {
    lines.add(hideAmounts ? Formats.masked() : Formats.money(row.totalValue));
  }
  if (index > 0) {
    final delta = isRate
        ? (index < rates.length && index - 1 < rates.length
              ? rates[index] - rates[index - 1]
              : null)
        : (row.totalValue + row.liabilities) -
              (list[index - 1].totalValue + list[index - 1].liabilities);
    if (delta != null) {
      final text = isRate
          ? '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(2)} 个百分点'
          : hideAmounts
          ? Formats.masked()
          : '${delta >= 0 ? '+' : ''}${Formats.money(delta)}';
      lines.add('${isRate ? '较上次' : '资产较上次'} $text');
    }
  }
  return lines;
}

class _TrendOverlayPainter extends CustomPainter {
  const _TrendOverlayPainter({
    required this.hoverIndex,
    required this.list,
    required this.view,
    required this.rates,
    required this.axisMin,
    required this.axisMax,
    required this.firstX,
    required this.xSpan,
    required this.lastX,
    required this.lastValue,
    required this.hideAmounts,
    required this.palette,
  });

  final int? hoverIndex;
  final List<SnapshotRow> list;
  final _TrendView view;
  final List<double> rates;
  final double axisMin;
  final double axisMax;
  final double firstX;
  final double xSpan;
  final double lastX;
  final double lastValue;
  final bool hideAmounts;
  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final ySpan = axisMax - axisMin;
    if (ySpan == 0 || xSpan <= 0) return;

    double xOf(double x) => ((x - firstX) / xSpan).clamp(0.0, 1.0) * size.width;
    double yOf(double value) =>
        (1 - (value - axisMin) / ySpan).clamp(0.0, 1.0) * size.height;

    final lastPoint = Offset(xOf(lastX), yOf(lastValue));
    // Static last observation; crosshairs appear only on interaction.
    canvas.drawCircle(
      lastPoint,
      3,
      Paint()..color = palette.trendTo.withValues(alpha: 0.9),
    );
    final idx = hoverIndex;
    if (idx == null || idx < 0 || idx >= list.length) return;
    final isRate = view == _TrendView.returnRate;
    final rateBase = isRate && rates.isNotEmpty ? rates.first : 0.0;
    final value = isRate ? rates[idx] - rateBase : list[idx].totalValue;

    final paint = Paint()
      ..color = palette.text3.withValues(alpha: 0.5)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    final x = xOf(idx.toDouble());
    final y = yOf(value);
    _dashedLine(canvas, Offset(0, y), Offset(size.width, y), paint);
    _dashedLine(canvas, Offset(x, 0), Offset(x, size.height), paint);

    _drawHoverLabel(
      canvas,
      size,
      lines: trendHoverLabelLines(
        list: list,
        isRate: isRate,
        rates: rates,
        index: idx,
        hideAmounts: hideAmounts,
      ),
      anchorX: x,
      deltaValue: hideAmounts
          ? null
          : isRate
          ? (idx > 0 && idx < rates.length ? rates[idx] - rates[idx - 1] : null)
          : (idx > 0
                ? (list[idx].totalValue + list[idx].liabilities) -
                      (list[idx - 1].totalValue + list[idx - 1].liabilities)
                : null),
    );
  }

  /// 悬停/按压信息块：日期、数值、较上次快照。
  void _drawHoverLabel(
    Canvas canvas,
    Size size, {
    required List<String> lines,
    required double anchorX,
    double? deltaValue,
  }) {
    if (lines.isEmpty) return;
    final painters = <TextPainter>[];
    var widest = 0.0;
    for (final line in lines) {
      final tp = TextPainter(
        text: TextSpan(text: line, style: palette.mono(size: 11)),
        textDirection: TextDirection.ltr,
      )..layout();
      painters.add(tp);
      if (tp.width > widest) widest = tp.width;
    }
    const padX = 8.0;
    const padY = 5.0;
    const lineH = 15.0;
    final boxW = widest + padX * 2;
    final boxH = padY * 2 + lines.length * lineH;
    // 优先放在锚点右侧；放不下则左侧，并夹在绘图区内。
    var left = anchorX + 10;
    if (left + boxW > size.width) left = anchorX - 10 - boxW;
    if (left < 0) left = 2;
    if (left + boxW > size.width) left = size.width - boxW - 2;
    const top = 6.0;
    final rect = Rect.fromLTWH(left, top, boxW, boxH);
    final bg = Paint()..color = palette.surface2.withValues(alpha: 0.96);
    final border = Paint()
      ..color = palette.border
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(8));
    canvas.drawRRect(rr, bg);
    canvas.drawRRect(rr, border);

    var y = top + padY;
    for (var i = 0; i < painters.length; i++) {
      final color = switch (i) {
        0 => palette.text2,
        1 => palette.text1,
        _ => deltaValue == null ? palette.text2 : palette.changeColor(deltaValue),
      };
      painters[i].text = TextSpan(
        text: lines[i],
        style: palette.mono(size: 11, color: color),
      );
      painters[i].layout();
      painters[i].paint(canvas, Offset(left + padX, y));
      y += lineH;
    }
  }

  void _dashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    final delta = b - a;
    final dist = delta.distance;
    if (dist == 0) return;
    final dir = Offset(delta.dx / dist, delta.dy / dist);
    const dash = 4.0;
    const gap = 4.0;
    for (var t = 0.0; t < dist; t += dash + gap) {
      final end = (t + dash).clamp(0.0, dist);
      canvas.drawLine(a + dir * t, a + dir * end, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TrendOverlayPainter old) =>
      old.hoverIndex != hoverIndex ||
      old.list != list ||
      old.view != view ||
      old.rates != rates ||
      old.axisMin != axisMin ||
      old.axisMax != axisMax ||
      old.firstX != firstX ||
      old.xSpan != xSpan ||
      old.lastX != lastX ||
      old.lastValue != lastValue ||
      old.hideAmounts != hideAmounts ||
      old.palette != palette;
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({this.color, this.gradient, required this.label})
    : assert(color != null || gradient != null, '图例需要颜色或渐变');

  /// 纯色图例（指数对比线）用这个；[gradient] 给渐变曲线用（资产）。
  final Color? color;
  final Gradient? gradient;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          size: const Size(14, 3),
          painter: _LinePainter(color: color, gradient: gradient),
        ),
        const SizedBox(width: 5),
        Text(label, style: context.palette.mono(size: 11, color: context.palette.text2)),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter({this.color, this.gradient});

  final Color? color;
  final Gradient? gradient;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color ?? Colors.transparent
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    // 图例小横线也要能表现渐变，否则「资产」只是个纯色点，和曲线对不上。
    final g = gradient;
    if (g != null) paint.shader = g.createShader(Offset.zero & size);
    canvas.drawLine(Offset.zero, Offset(size.width, 0), paint);
  }

  @override
  bool shouldRepaint(covariant _LinePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.gradient != gradient;
}
