import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/formats.dart';
import '../../domain/tracking_series.dart';
import '../tokens.dart';

/// Display mode for [TrackingCurveChart].
enum TrackingCurveMode {
  /// Cumulative flow-adjusted P&L over the active window.
  cumulativeProfit,

  /// Dual-line chart comparing market value (solid) vs cost basis (dashed).
  valueVsCost,

  /// Account net worth (`assets - liabilities`) over time.
  netWorth,
}

/// Compact pill selector for [TrackingRange].
class TrackingRangeBar extends StatelessWidget {
  const TrackingRangeBar({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final TrackingRange selected;
  final ValueChanged<TrackingRange> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < TrackingRange.values.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            _RangePill(
              label: TrackingRange.values[i].label,
              selected: TrackingRange.values[i] == selected,
              palette: palette,
              onTap: () => onSelected(TrackingRange.values[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _RangePill extends StatelessWidget {
  const _RangePill({
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final AppPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? palette.accent.withValues(alpha: 0.14)
          : palette.surface2.withValues(alpha: 0.6),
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
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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

/// Interactive line/area tracking curve shared by Instrument Detail and Account
/// Detail pages.
class TrackingCurveChart extends StatefulWidget {
  const TrackingCurveChart({
    super.key,
    required this.points,
    required this.mode,
    required this.hidden,
    this.height = 172,
  });

  final List<TrackingPoint> points;
  final TrackingCurveMode mode;
  final bool hidden;
  final double height;

  @override
  State<TrackingCurveChart> createState() => _TrackingCurveChartState();
}

class _TrackingCurveChartState extends State<TrackingCurveChart> {
  int? _touchedIndex;

  @override
  void didUpdateWidget(covariant TrackingCurveChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.points.length != widget.points.length ||
        oldWidget.mode != widget.mode) {
      _touchedIndex = null;
    }
  }

  double _primaryValue(TrackingPoint p) => switch (widget.mode) {
    TrackingCurveMode.cumulativeProfit => p.cumulativeProfit,
    TrackingCurveMode.valueVsCost => p.marketValue,
    TrackingCurveMode.netWorth => p.netWorth,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pts = widget.points;
    if (pts.length < 2) {
      return Container(
        height: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: palette.bg,
          borderRadius: BorderRadius.circular(T.rInput),
          border: Border.all(color: palette.borderSoft),
        ),
        child: Text(
          pts.isEmpty ? '暂无历史快照数据，次日生成快照后自动呈现曲线' : '仅 1 天快照数据，累积 2 天后自动绘制趋势曲线',
          style: palette.label(size: 11.5, color: palette.text3),
        ),
      );
    }

    final activeIdx = (_touchedIndex ?? pts.length - 1).clamp(0, pts.length - 1);
    final active = pts[activeIdx];
    final lastVal = _primaryValue(pts.last);
    final lineColor = switch (widget.mode) {
      TrackingCurveMode.cumulativeProfit =>
        lastVal >= 0 ? palette.up : palette.down,
      TrackingCurveMode.valueVsCost => palette.accent,
      TrackingCurveMode.netWorth => palette.accent,
    };

    final primarySpots = <FlSpot>[
      for (var i = 0; i < pts.length; i++)
        FlSpot(i.toDouble(), _primaryValue(pts[i])),
    ];
    final costSpots = widget.mode == TrackingCurveMode.valueVsCost
        ? <FlSpot>[
            for (var i = 0; i < pts.length; i++)
              FlSpot(i.toDouble(), pts[i].costBasis),
          ]
        : null;

    var minY = primarySpots.first.y;
    var maxY = primarySpots.first.y;
    for (final s in primarySpots) {
      if (s.y < minY) minY = s.y;
      if (s.y > maxY) maxY = s.y;
    }
    if (costSpots != null) {
      for (final s in costSpots) {
        if (s.y < minY) minY = s.y;
        if (s.y > maxY) maxY = s.y;
      }
    }
    if (widget.mode == TrackingCurveMode.cumulativeProfit) {
      if (minY > 0) minY = 0;
      if (maxY < 0) maxY = 0;
    }
    final span = maxY - minY;
    final pad = span < 1e-6 ? math.max(maxY.abs() * 0.1, 1.0) : span * 0.14;
    final chartMinY = minY - pad;
    final chartMaxY = maxY + pad;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildReadout(palette, active, lineColor),
        const SizedBox(height: T.s2),
        SizedBox(
          height: widget.height,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: (pts.length - 1).toDouble(),
              minY: chartMinY,
              maxY: chartMaxY,
              clipData: const FlClipData.all(),
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                horizontalInterval: (chartMaxY - chartMinY) / 3,
                getDrawingHorizontalLine: (value) => FlLine(
                  color: palette.borderSoft,
                  strokeWidth: 0.7,
                  dashArray: const [3, 4],
                ),
              ),
              extraLinesData: widget.mode == TrackingCurveMode.cumulativeProfit
                  ? ExtraLinesData(
                      horizontalLines: [
                        HorizontalLine(
                          y: 0,
                          color: palette.border,
                          strokeWidth: 1,
                          dashArray: const [4, 4],
                        ),
                      ],
                    )
                  : const ExtraLinesData(),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: !widget.hidden,
                    reservedSize: 48,
                    interval: (chartMaxY - chartMinY) / 3,
                    getTitlesWidget: (value, meta) {
                      if ((value - chartMinY).abs() < 1e-6 ||
                          (value - chartMaxY).abs() < 1e-6) {
                        return const SizedBox.shrink();
                      }
                      return SideTitleWidget(
                        meta: meta,
                        space: 4,
                        child: Text(
                          _compactAxisValue(value),
                          style: palette.mono(size: 9.5, color: palette.text3),
                        ),
                      );
                    },
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 20,
                    interval: math.max(1, (pts.length - 1) / 2),
                    getTitlesWidget: (value, meta) {
                      final idx = value.round();
                      if (idx < 0 || idx >= pts.length) {
                        return const SizedBox.shrink();
                      }
                      // Only show first, middle, and last date labels to avoid overlap.
                      final mid = (pts.length - 1) ~/ 2;
                      if (idx != 0 && idx != mid && idx != pts.length - 1) {
                        return const SizedBox.shrink();
                      }
                      final d = pts[idx].date;
                      final short = d.length >= 10 ? d.substring(5) : d;
                      return SideTitleWidget(
                        meta: meta,
                        space: 4,
                        child: Text(
                          short,
                          style: palette.mono(size: 9.5, color: palette.text3),
                        ),
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                handleBuiltInTouches: true,
                touchTooltipData: LineTouchTooltipData(
                  // Readout is rendered cleanly in the anchored header above.
                  getTooltipItems: (spots) => [
                    for (var i = 0; i < spots.length; i++) null,
                  ],
                ),
                getTouchedSpotIndicator: (barData, spotIndexes) => [
                  for (final _ in spotIndexes)
                    TouchedSpotIndicatorData(
                      FlLine(
                        color: palette.text3.withValues(alpha: 0.55),
                        strokeWidth: 1,
                        dashArray: const [3, 3],
                      ),
                      FlDotData(
                        show: true,
                        getDotPainter: (spot, percent, bar, index) =>
                            FlDotCirclePainter(
                              radius: 3.5,
                              color: bar.color ?? lineColor,
                              strokeWidth: 1.5,
                              strokeColor: palette.surface,
                            ),
                      ),
                    ),
                ],
                touchCallback: (event, response) {
                  if (!event.isInterestedForInteractions ||
                      response == null ||
                      response.lineBarSpots == null ||
                      response.lineBarSpots!.isEmpty) {
                    if (_touchedIndex != null) {
                      setState(() => _touchedIndex = null);
                    }
                    return;
                  }
                  final idx = response.lineBarSpots!.first.x.round();
                  if (idx != _touchedIndex) {
                    setState(() => _touchedIndex = idx);
                  }
                },
              ),
              lineBarsData: [
                if (costSpots != null)
                  LineChartBarData(
                    spots: costSpots,
                    isCurved: false,
                    color: palette.text3.withValues(alpha: 0.75),
                    barWidth: 1.4,
                    dashArray: const [5, 4],
                    dotData: const FlDotData(show: false),
                  ),
                LineChartBarData(
                  spots: primarySpots,
                  isCurved: true,
                  preventCurveOverShooting: true,
                  curveSmoothness: 0.18,
                  color: lineColor,
                  barWidth: 2,
                  dotData: const FlDotData(show: false),
                  belowBarData: BarAreaData(
                    show: widget.mode != TrackingCurveMode.valueVsCost,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        lineColor.withValues(alpha: 0.18),
                        lineColor.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            duration: Duration.zero,
          ),
        ),
      ],
    );
  }

  Widget _buildReadout(
    AppPalette palette,
    TrackingPoint p,
    Color primaryColor,
  ) {
    final hidden = widget.hidden;
    switch (widget.mode) {
      case TrackingCurveMode.cumulativeProfit:
        final cum = p.cumulativeProfit;
        final daily = p.dailyProfit;
        return Wrap(
          spacing: T.s3,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              p.date,
              style: palette.mono(size: 11, color: palette.text3),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '区间收益 ',
                  style: palette.label(size: 11, color: palette.text3),
                ),
                Text(
                  hidden
                      ? Formats.masked()
                      : '${cum >= 0 ? '+' : '-'}${Formats.money(cum.abs(), 'CNY')}',
                  style: palette.mono(
                    size: 13,
                    weight: FontWeight.w700,
                    color: hidden ? palette.text2 : palette.changeColor(cum),
                  ),
                ),
              ],
            ),
            if (_touchedIndex != null)
              Text(
                hidden
                    ? '当日 ****'
                    : '当日 ${daily >= 0 ? '+' : '-'}${Formats.money(daily.abs(), 'CNY')}',
                style: palette.mono(
                  size: 11,
                  color: hidden ? palette.text3 : palette.changeColor(daily),
                ),
              ),
          ],
        );
      case TrackingCurveMode.valueVsCost:
        return Wrap(
          spacing: T.s3,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              p.date,
              style: palette.mono(size: 11, color: palette.text3),
            ),
            _LegendValue(
              color: primaryColor,
              dashed: false,
              label: '市值',
              value: hidden
                  ? Formats.masked()
                  : Formats.money(p.marketValue, 'CNY'),
            ),
            _LegendValue(
              color: palette.text3,
              dashed: true,
              label: '成本',
              value: hidden
                  ? Formats.masked()
                  : Formats.money(p.costBasis, 'CNY'),
            ),
          ],
        );
      case TrackingCurveMode.netWorth:
        return Wrap(
          spacing: T.s3,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              p.date,
              style: palette.mono(size: 11, color: palette.text3),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '净值 ',
                  style: palette.label(size: 11, color: palette.text3),
                ),
                Text(
                  hidden
                      ? Formats.masked()
                      : Formats.money(p.netWorth, 'CNY'),
                  style: palette.mono(
                    size: 13,
                    weight: FontWeight.w700,
                    color: palette.text1,
                  ),
                ),
              ],
            ),
            if (p.liabilities > 0)
              Text(
                hidden
                    ? '负债 ****'
                    : '负债 ${Formats.money(p.liabilities, 'CNY')}',
                style: palette.mono(size: 11, color: palette.warning),
              ),
          ],
        );
    }
  }

  static String _compactAxisValue(double v) {
    final abs = v.abs();
    final sign = v < 0 ? '-' : '';
    if (abs >= 1e8) return '$sign${(abs / 1e8).toStringAsFixed(1)}亿';
    if (abs >= 1e4) return '$sign${(abs / 1e4).toStringAsFixed(1)}万';
    if (abs >= 1000) return '$sign${abs.toStringAsFixed(0)}';
    return '$sign${abs.toStringAsFixed(abs >= 10 ? 0 : 1)}';
  }
}

class _LegendValue extends StatelessWidget {
  const _LegendValue({
    required this.color,
    required this.dashed,
    required this.label,
    required this.value,
  });

  final Color color;
  final bool dashed;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: dashed ? 1.5 : 2.5,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '$label ',
          style: palette.label(size: 11, color: palette.text3),
        ),
        Text(
          value,
          style: palette.mono(
            size: 12,
            weight: FontWeight.w600,
            color: palette.text1,
          ),
        ),
      ],
    );
  }
}

/// Interactive 12-month red/green profit bar chart replacing the clunky
/// horizontal table for single-instrument monthly tracking.
class MonthlyProfitBarChart extends StatefulWidget {
  const MonthlyProfitBarChart({
    super.key,
    required this.bars,
    required this.year,
    required this.availableYears,
    required this.onYearChanged,
    required this.hidden,
  });

  final List<MonthlyBarPoint> bars;
  final int year;
  final List<int> availableYears;
  final ValueChanged<int> onYearChanged;
  final bool hidden;

  @override
  State<MonthlyProfitBarChart> createState() => _MonthlyProfitBarChartState();
}

class _MonthlyProfitBarChartState extends State<MonthlyProfitBarChart> {
  int? _selectedMonth;

  @override
  void didUpdateWidget(covariant MonthlyProfitBarChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.year != widget.year) {
      _selectedMonth = null;
    }
  }

  MonthlyBarPoint? _effectiveSelected() {
    if (widget.bars.isEmpty) return null;
    if (_selectedMonth != null) {
      for (final b in widget.bars) {
        if (b.month == _selectedMonth) return b;
      }
    }
    for (var i = widget.bars.length - 1; i >= 0; i--) {
      if (widget.bars[i].days > 0) return widget.bars[i];
    }
    return widget.bars.first;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasData = widget.bars.any((b) => b.days > 0);
    final yearProfit = widget.bars.fold(0.0, (s, b) => s + b.profit);
    final years = widget.availableYears;
    final yearIndex = years.indexOf(widget.year);
    final prevYear = yearIndex > 0
        ? years[yearIndex - 1]
        : (years.isNotEmpty && widget.year > years.first
              ? years.lastWhere((y) => y < widget.year, orElse: () => years.first)
              : null);
    final nextYear = (yearIndex >= 0 && yearIndex < years.length - 1)
        ? years[yearIndex + 1]
        : (years.isNotEmpty && widget.year < years.last
              ? years.firstWhere((y) => y > widget.year, orElse: () => years.last)
              : null);
    final canPrev = prevYear != null;
    final canNext = nextYear != null;
    final active = _effectiveSelected();

    var maxAbs = 0.0;
    for (final b in widget.bars) {
      if (b.days > 0 && b.profit.abs() > maxAbs) {
        maxAbs = b.profit.abs();
      }
    }
    if (maxAbs < 1e-6) maxAbs = 1.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header row: year stepper + annual summary
        Row(
          children: [
            IconButton(
              tooltip: '上一年',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: canPrev ? () => widget.onYearChanged(prevYear) : null,
              icon: const Icon(Icons.chevron_left, size: 18),
            ),
            Text(
              '${widget.year}年',
              style: palette.mono(
                size: 13,
                weight: FontWeight.w600,
                color: palette.text1,
              ),
            ),
            IconButton(
              tooltip: '下一年',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: canNext ? () => widget.onYearChanged(nextYear) : null,
              icon: const Icon(Icons.chevron_right, size: 18),
            ),
            const Spacer(),
            Text(
              '全年 ',
              style: palette.label(size: 11, color: palette.text3),
            ),
            Text(
              !hasData
                  ? '--'
                  : widget.hidden
                  ? Formats.masked()
                  : '${yearProfit >= 0 ? '+' : '-'}${Formats.money(yearProfit.abs(), 'CNY')}',
              style: palette.mono(
                size: 12.5,
                weight: FontWeight.w700,
                color: !hasData || widget.hidden
                    ? palette.text2
                    : palette.changeColor(yearProfit),
              ),
            ),
          ],
        ),
        const SizedBox(height: T.s2),
        if (!hasData)
          Container(
            height: 96,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.bg,
              borderRadius: BorderRadius.circular(T.rInput),
              border: Border.all(color: palette.borderSoft),
            ),
            child: Text(
              '${widget.year}年暂无该标的的月度快照数据',
              style: palette.label(size: 11.5, color: palette.text3),
            ),
          )
        else ...[
          if (active != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: palette.bg,
                borderRadius: BorderRadius.circular(T.rInput),
                border: Border.all(color: palette.borderSoft),
              ),
              child: Wrap(
                spacing: T.s3,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${active.year}年${active.month}月',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.text1,
                    ),
                  ),
                  if (active.days == 0)
                    Text(
                      '暂无数据',
                      style: palette.label(size: 11.5, color: palette.text3),
                    )
                  else ...[
                    Text(
                      widget.hidden
                          ? '收益 ${Formats.masked()}'
                          : '收益 ${active.profit >= 0 ? '+' : '-'}${Formats.money(active.profit.abs(), 'CNY')}',
                      style: palette.mono(
                        size: 12,
                        weight: FontWeight.w600,
                        color: widget.hidden
                            ? palette.text2
                            : palette.changeColor(active.profit),
                      ),
                    ),
                    if (active.rate != null)
                      Text(
                        '${active.rate! >= 0 ? '+' : ''}${Formats.pct(active.rate!)}',
                        style: palette.mono(
                          size: 11.5,
                          color: palette.changeColor(active.rate!),
                        ),
                      ),
                    Text(
                      '${active.days}天',
                      style: palette.label(size: 11, color: palette.text3),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: T.s2),
          SizedBox(
            height: 136,
            child: LayoutBuilder(
              builder: (context, constraints) {
                const halfBarH = 50.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final b in widget.bars)
                      Expanded(
                        child: _MonthBarColumn(
                          bar: b,
                          maxAbs: maxAbs,
                          halfBarHeight: halfBarH,
                          selected: active?.month == b.month,
                          onTap: () => setState(() => _selectedMonth = b.month),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _MonthBarColumn extends StatelessWidget {
  const _MonthBarColumn({
    required this.bar,
    required this.maxAbs,
    required this.halfBarHeight,
    required this.selected,
    required this.onTap,
  });

  final MonthlyBarPoint bar;
  final double maxAbs;
  final double halfBarHeight;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasData = bar.days > 0;
    final positive = bar.profit >= 0;
    final rawRatio = hasData ? (bar.profit.abs() / maxAbs).clamp(0.0, 1.0) : 0.0;
    final barH = hasData
        ? math.max(3.0, rawRatio * (halfBarHeight - 4))
        : 0.0;
    final barColor = !hasData
        ? palette.borderSoft
        : (positive ? palette.up : palette.down).withValues(
            alpha: selected ? 1.0 : 0.68,
          );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        decoration: selected
            ? BoxDecoration(
                color: palette.accent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(6),
              )
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Column(
          children: [
            // Positive half (above zero line)
            SizedBox(
              height: halfBarHeight,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: hasData && positive
                    ? Container(
                        width: 10,
                        height: barH,
                        decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
            // Zero baseline
            Container(height: 1, color: palette.border),
            // Negative half (below zero line)
            SizedBox(
              height: halfBarHeight,
              child: Align(
                alignment: Alignment.topCenter,
                child: hasData && !positive
                    ? Container(
                        width: 10,
                        height: barH,
                        decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(3),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${bar.month}',
              style: palette.mono(
                size: 10,
                weight: selected ? FontWeight.w700 : FontWeight.w400,
                color: selected
                    ? palette.accent
                    : (hasData ? palette.text2 : palette.text3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
