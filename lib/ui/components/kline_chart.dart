import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../data/database.dart';
import '../../services/market/kline_source.dart';
import '../tokens.dart';

enum KlineTradeMarkerType { buy, sell, t }

/// Transactions for one recorded calendar day, grouped for one chart marker.
class KlineTradeMarker {
  const KlineTradeMarker({
    required this.date,
    required this.type,
    required this.transactions,
  });

  final DateTime date;
  final KlineTradeMarkerType type;
  final List<TransactionRow> transactions;
}

/// Groups only trades in which the holding is the subject. Cash-counterparty
/// transactions are deliberately excluded. Dates follow the app's existing
/// local-date convention, including manually selected historical dates.
List<KlineTradeMarker> buildKlineTradeMarkers(
  List<TransactionRow> transactions,
  int holdingId,
) => buildKlineTradeMarkersForHoldings(transactions, {holdingId});

/// Groups trades across one or more holdings (e.g. the same security held in
/// multiple accounts) into calendar-day B / S / T chart markers.
List<KlineTradeMarker> buildKlineTradeMarkersForHoldings(
  List<TransactionRow> transactions,
  Set<int> holdingIds,
) {
  if (holdingIds.isEmpty) return const [];
  final byDay = <DateTime, List<TransactionRow>>{};
  for (final transaction in transactions) {
    if (!holdingIds.contains(transaction.holdingId)) continue;
    final type = TransactionType.fromStorage(transaction.type);
    if (type != TransactionType.buy && type != TransactionType.sell) continue;
    final local = transaction.occurredAt.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    (byDay[day] ??= []).add(transaction);
  }
  final days = byDay.keys.toList()..sort();
  return [
    for (final day in days)
      KlineTradeMarker(
        date: day,
        type:
            byDay[day]!.any((t) => t.type == TransactionType.buy.storageName) &&
                byDay[day]!.any(
                  (t) => t.type == TransactionType.sell.storageName,
                )
            ? KlineTradeMarkerType.t
            : byDay[day]!.first.type == TransactionType.buy.storageName
            ? KlineTradeMarkerType.buy
            : KlineTradeMarkerType.sell,
        transactions: byDay[day]!
          ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt)),
      ),
  ];
}

/// Associates markers with a candle in the same calendar day, week or month.
/// Missing periods are never substituted with a neighbouring candle.
Map<int, List<KlineTradeMarker>> mapKlineMarkersToBars(
  List<CandleBar> bars,
  List<KlineTradeMarker> markers,
  KlinePeriod period,
) {
  DateTime periodKey(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return switch (period) {
      KlinePeriod.day => day,
      KlinePeriod.week => day.subtract(Duration(days: day.weekday - 1)),
      KlinePeriod.month => DateTime(day.year, day.month),
    };
  }

  final indexes = <DateTime, int>{
    for (var index = 0; index < bars.length; index++)
      periodKey(bars[index].date): index,
  };
  final result = <int, List<KlineTradeMarker>>{};
  for (final marker in markers) {
    final index = indexes[periodKey(marker.date)];
    if (index != null) (result[index] ??= []).add(marker);
  }
  return result;
}

class _TradePricePoint {
  const _TradePricePoint(this.index, this.price, this.marker, this.transaction);

  final int index;
  final double price;
  final KlineTradeMarker marker;
  final TransactionRow transaction;
}

class _PlacedPricePoint {
  const _PlacedPricePoint(this.trade, this.position);

  final _TradePricePoint trade;
  final Offset position;
}

class _TradePriceCluster {
  _TradePriceCluster(this.points, this.bounds);

  final List<_PlacedPricePoint> points;
  Rect bounds;
}

/// Interactive OHLC and optional volume chart. The newest candles appear on the right.
class KlineChart extends StatefulWidget {
  const KlineChart({
    super.key,
    required this.bars,
    this.markers = const [],
    this.period = KlinePeriod.day,
    this.onMarkerTap,
    this.hideTradePrices = false,
    this.decimals,
    this.costPrice,
  });

  final List<CandleBar> bars;
  final List<KlineTradeMarker> markers;
  final KlinePeriod period;
  final ValueChanged<List<KlineTradeMarker>>? onMarkerTap;

  /// Keeps transaction prices private while retaining date-only markers.
  final bool hideTradePrices;

  /// Optional explicit price decimal precision (e.g. 4 for FX quotes).
  final int? decimals;

  /// Optional average holding cost price rendered as a horizontal dashed
  /// reference line when within the visible chart range and not masked.
  final double? costPrice;

  @override
  State<KlineChart> createState() => _KlineChartState();
}

class _KlineChartState extends State<KlineChart> {
  int _visible = 60;
  int _end = 0;
  int? _selected;
  int _gestureEnd = 0;
  int _gestureVisible = 60;
  Offset _gestureStart = Offset.zero;

  static const _chartHeight = 328.0;

  @override
  void initState() {
    super.initState();
    _end = widget.bars.length;
  }

  @override
  void didUpdateWidget(covariant KlineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bars != widget.bars) {
      _end = widget.bars.length;
      _selected = null;
    }
  }

  int get _count => math.min(_visible, widget.bars.length);
  int get _start => math.max(0, _end - _count);

  int _resolveDecimals(double high, double low) {
    if (widget.decimals != null) return widget.decimals!.clamp(0, 6);
    if (high < 2) return 4;
    if (high < 10) return 3;
    return 2;
  }

  String _formatPrice(double value, int decimals, {bool grouping = false}) {
    if (decimals <= 2 && grouping) {
      return Formats.amount(value);
    }
    if (decimals == 2) return value.toStringAsFixed(2);
    return value.toStringAsFixed(decimals);
  }

  double? _maAt(int index, int period) {
    if (index + 1 < period || index >= widget.bars.length) return null;
    var sum = 0.0;
    for (var i = index - period + 1; i <= index; i++) {
      sum += widget.bars[i].close;
    }
    return sum / period;
  }

  void _select(Offset local, double chartWidth) {
    if (widget.bars.isEmpty || chartWidth <= 1) return;
    final x = local.dx.clamp(0.0, chartWidth - 0.001);
    final index = (_start + (x / chartWidth * (_end - _start)).floor()).clamp(
      _start,
      _end - 1,
    );
    if (_selected != index) setState(() => _selected = index);
  }

  void _zoom(double factor) {
    if (widget.bars.isEmpty) return;
    setState(() {
      _visible = (_visible * factor).round().clamp(20, 180);
      _end = _end.clamp(
        math.min(_visible, widget.bars.length),
        widget.bars.length,
      );
      _selected = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.bars.isEmpty) return const SizedBox.shrink();
    final p = context.palette;
    final visible = widget.bars.sublist(_start, _end);
    final hasVolume = visible.any((b) => b.volume > 0);
    var low = visible.map((bar) => bar.low).reduce(math.min);
    var high = visible.map((bar) => bar.high).reduce(math.max);
    final decimals = _resolveDecimals(high, low);

    final activeIdx = (_selected ?? (_end - 1)).clamp(0, widget.bars.length - 1);
    final bar = widget.bars[activeIdx];
    final prevClose = activeIdx > 0
        ? widget.bars[activeIdx - 1].close
        : bar.open;
    final change = bar.close - prevClose;
    final changePct = prevClose > 0 ? change / prevClose : 0.0;
    final changeColor = p.changeColor(change);

    final markersByBar = mapKlineMarkersToBars(
      widget.bars,
      widget.markers,
      widget.period,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Compact OHLC + Change% strip
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: p.surface2.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(T.rInput),
            border: Border.all(color: p.borderSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    Formats.date(bar.date),
                    style: p.mono(
                      size: 11,
                      weight: FontWeight.w600,
                      color: p.text2,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: changeColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '${changePct >= 0 ? '+' : ''}${Formats.pct(changePct)}',
                      style: p.mono(
                        size: 11,
                        weight: FontWeight.w600,
                        color: changeColor,
                      ),
                    ),
                  ),
                  if (hasVolume) ...[
                    const Spacer(),
                    Text(
                      '量 ${Formats.amountCompact(bar.volume)}',
                      style: p.mono(size: 11, color: p.text3),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: 12,
                runSpacing: 3,
                children: [
                  Text(
                    '开 ${_formatPrice(bar.open, decimals, grouping: true)}',
                    style: p.mono(size: 11, color: p.text2),
                  ),
                  Text(
                    '高 ${_formatPrice(bar.high, decimals, grouping: true)}',
                    style: p.mono(size: 11, color: p.text2),
                  ),
                  Text(
                    '低 ${_formatPrice(bar.low, decimals, grouping: true)}',
                    style: p.mono(size: 11, color: p.text2),
                  ),
                  Text(
                    '收 ${_formatPrice(bar.close, decimals, grouping: true)}',
                    style: p.mono(
                      size: 11,
                      weight: FontWeight.w600,
                      color: changeColor,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: T.s2),
        // Live MA5 / MA10 / MA20 legend with values for the active bar
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final (index, period) in [5, 10, 20].indexed)
              _MaLegendItem(
                label: 'MA$period',
                value: _maAt(activeIdx, period) == null
                    ? '--'
                    : _formatPrice(_maAt(activeIdx, period)!, decimals),
                color: p.dataColor(_maColors[index]),
              ),
          ],
        ),
        const SizedBox(height: T.s1),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final chartWidth = math.max(1.0, width);
            final slots = math.max(1, (chartWidth / 64).floor());
            final slotWidth = chartWidth / slots;
            final dateClusters = <int, List<KlineTradeMarker>>{};
            final dateMarkerIndexes = <int>[];
            final pricedTrades = <_TradePricePoint>[];
            var plotLow = low;
            var plotHigh = high;
            final tolerance = math.max((plotHigh - plotLow) * 0.25, plotHigh * 0.03);
            final allowedLow = plotLow - tolerance;
            final allowedHigh = plotHigh + tolerance;
            final plottedCostPrice =
                (!widget.hideTradePrices &&
                    widget.costPrice != null &&
                    widget.costPrice!.isFinite &&
                    widget.costPrice! > 0 &&
                    widget.costPrice! >= allowedLow &&
                    widget.costPrice! <= allowedHigh)
                ? widget.costPrice!
                : null;
            if (plottedCostPrice != null) {
              plotLow = math.min(plotLow, plottedCostPrice);
              plotHigh = math.max(plotHigh, plottedCostPrice);
            }
            var hasUnplottedPrices = false;
            for (final entry in markersByBar.entries) {
              if (entry.key < _start || entry.key >= _end) continue;
              for (final marker in entry.value) {
                var needsDateMarker = widget.hideTradePrices;
                if (!widget.hideTradePrices) {
                  for (final transaction in marker.transactions) {
                    final price = transaction.price;
                    if (price == null ||
                        !price.isFinite ||
                        price <= 0 ||
                        price < allowedLow ||
                        price > allowedHigh) {
                      needsDateMarker = true;
                      hasUnplottedPrices = true;
                      continue;
                    }
                    pricedTrades.add(
                      _TradePricePoint(entry.key, price, marker, transaction),
                    );
                    plotLow = math.min(plotLow, price);
                    plotHigh = math.max(plotHigh, price);
                  }
                }
                if (needsDateMarker) {
                  final x =
                      (entry.key - _start + 0.5) / (_end - _start) * chartWidth;
                  final slot = (x / slotWidth).floor().clamp(0, slots - 1);
                  (dateClusters[slot] ??= []).add(marker);
                  dateMarkerIndexes.add(entry.key);
                }
              }
            }
            final top = dateMarkerIndexes.isNotEmpty ? 48.0 : 12.0;
            final chartBottom = hasVolume
                ? _chartHeight * 0.70
                : _chartHeight - 24.0;
            final span = plotHigh - plotLow;
            final padding = math.max(span * 0.09, plotHigh * 0.002);
            final maximum = plotHigh + padding;
            final minimum = plotLow - padding;
            final placed = <_PlacedPricePoint>[];
            for (final trade in pricedTrades) {
              final x =
                  (trade.index - _start + 0.5) / (_end - _start) * chartWidth;
              final y =
                  top +
                  (maximum - trade.price) /
                      (maximum - minimum) *
                      (chartBottom - top);
              placed.add(_PlacedPricePoint(trade, Offset(x, y)));
            }
            final priceClusters = _clusterPriceMarkers(
              placed,
              chartWidth,
              top,
              chartBottom,
            );
            final priceHitAreas = priceClusters
                .map((cluster) => cluster.bounds)
                .toList();
            bool isMarkerArea(Offset position) =>
                (dateMarkerIndexes.isNotEmpty && position.dy < 48) ||
                priceHitAreas.any((rect) => rect.contains(position));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Listener(
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      _zoom(event.scrollDelta.dy < 0 ? 0.8 : 1.25);
                    }
                  },
                  child: MouseRegion(
                    onHover: (event) {
                      if (!isMarkerArea(event.localPosition)) {
                        _select(event.localPosition, chartWidth);
                      }
                    },
                    onExit: (_) {
                      if (_selected != null) setState(() => _selected = null);
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) {
                        if (!isMarkerArea(details.localPosition)) {
                          _select(details.localPosition, chartWidth);
                        }
                      },
                      onLongPressStart: (details) {
                        if (!isMarkerArea(details.localPosition)) {
                          _select(details.localPosition, chartWidth);
                        }
                      },
                      onLongPressMoveUpdate: (details) {
                        _select(details.localPosition, chartWidth);
                      },
                      onScaleStart: (details) {
                        _gestureStart = details.localFocalPoint;
                        _gestureEnd = _end;
                        _gestureVisible = _visible;
                      },
                      onScaleUpdate: (details) {
                        setState(() {
                          final scale = details.scale.isFinite && details.scale > 0
                              ? details.scale
                              : 1.0;
                          _visible = (_gestureVisible / scale)
                              .clamp(20.0, 180.0)
                              .round();
                          final count = math.min(_visible, widget.bars.length);
                          final offset =
                              ((details.localFocalPoint.dx - _gestureStart.dx) /
                                      chartWidth *
                                      count)
                                  .round();
                          _end = (_gestureEnd - offset).clamp(
                            count,
                            widget.bars.length,
                          );
                          _selected = null;
                        });
                      },
                      child: SizedBox(
                        height: _chartHeight,
                        width: double.infinity,
                        child: Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _KlinePainter(
                                  widget.bars,
                                  _start,
                                  _end,
                                  _selected,
                                  dateMarkerIndexes,
                                  placed,
                                  priceClusters,
                                  minimum,
                                  maximum,
                                  decimals,
                                  hasVolume,
                                  p,
                                  plottedCostPrice,
                                ),
                              ),
                            ),
                            if (widget.onMarkerTap != null)
                              for (final entry in dateClusters.entries)
                                _markerButton(
                                  entry.key,
                                  entry.value,
                                  slotWidth,
                                ),
                            if (widget.onMarkerTap != null)
                              for (final cluster in priceClusters)
                                _priceMarkerButton(cluster),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (hasUnplottedPrices)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '部分交易缺少有效价格或超出图表范围，按日期显示在图上方。',
                      style: p.label(size: 11),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: T.s1),
        Text(
          '长按滑动查值 · 拖动浏览历史 · 双指或滚轮缩放',
          style: p.label(size: 11, color: p.text3),
        ),
      ],
    );
  }

  List<_TradePriceCluster> _clusterPriceMarkers(
    List<_PlacedPricePoint> points,
    double chartWidth,
    double top,
    double bottom,
  ) {
    final clusters = <_TradePriceCluster>[];
    final buttonWidth = math.min(84.0, chartWidth);
    Rect boundsFor(List<_PlacedPricePoint> points) {
      final centerX =
          points.map((point) => point.position.dx).reduce((a, b) => a + b) /
          points.length;
      final centerY =
          points.map((point) => point.position.dy).reduce((a, b) => a + b) /
          points.length;
      final left = (centerX - buttonWidth / 2).clamp(
        0.0,
        chartWidth - buttonWidth,
      );
      final y = (centerY - 44).clamp(top, bottom - 44);
      return Rect.fromLTWH(left, y, buttonWidth, 44);
    }

    for (final point in points) {
      final members = <_PlacedPricePoint>[point];
      var bounds = boundsFor(members);
      var index = 0;
      while (index < clusters.length) {
        if (bounds.overlaps(clusters[index].bounds)) {
          members.addAll(clusters.removeAt(index).points);
          bounds = boundsFor(members);
          index = 0;
        } else {
          index++;
        }
      }
      members.sort(
        (a, b) => a.trade.transaction.occurredAt.compareTo(
          b.trade.transaction.occurredAt,
        ),
      );
      clusters.add(_TradePriceCluster(members, bounds));
    }
    return clusters;
  }

  Widget _priceMarkerButton(_TradePriceCluster cluster) {
    final labels = <String>{
      for (final point in cluster.points)
        point.trade.transaction.type == TransactionType.buy.storageName
            ? 'B'
            : 'S',
    };
    final hasT = cluster.points.any(
      (point) => point.trade.marker.type == KlineTradeMarkerType.t,
    );
    final count = cluster.points.length > 1 ? '·${cluster.points.length}' : '';
    final prices = cluster.points.map((point) => point.trade.price).toSet();
    final price = prices.length == 1
        ? ' ${Formats.plainNum(prices.single, decimals: 4)}'
        : '';
    final days = cluster.points
        .map((point) => Formats.date(point.trade.marker.date))
        .toSet();
    final date = days.length == 1
        ? days.single.substring(5)
        : '${days.length}个交易日';
    final label = '${labels.join('/')}${hasT ? '·T' : ''}$count$price\n$date';
    final markers = <KlineTradeMarker>{
      for (final point in cluster.points) point.trade.marker,
    }.toList();
    return Positioned.fromRect(
      rect: cluster.bounds,
      child: Tooltip(
        message: '${cluster.points.length} 笔交易',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey(
              'price-marker-${cluster.points.map((point) => point.trade.transaction.id).join('-')}',
            ),
            onTap: () => widget.onMarkerTap!(markers),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                decoration: BoxDecoration(
                  color: context.palette.surface2,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: context.palette.accent),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: context.palette.mono(
                      size: 11,
                      color: context.palette.accent,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _markerButton(
    int slot,
    List<KlineTradeMarker> markers,
    double slotWidth,
  ) {
    final labels = <String>{
      for (final marker in markers)
        switch (marker.type) {
          KlineTradeMarkerType.buy => 'B',
          KlineTradeMarkerType.sell => 'S',
          KlineTradeMarkerType.t => 'T',
        },
    };
    final count = markers.fold<int>(
      0,
      (sum, marker) => sum + marker.transactions.length,
    );
    final label = '${labels.join('/')}·$count';
    return Positioned(
      left: slot * slotWidth + (slotWidth - 64) / 2,
      top: 0,
      width: 64,
      height: 44,
      child: Tooltip(
        message: '${markers.length} 个交易日 · $count 笔交易',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => widget.onMarkerTap!(markers),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                decoration: BoxDecoration(
                  color: context.palette.surface2,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: context.palette.accent),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: context.palette.mono(
                      size: 11,
                      color: context.palette.accent,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MaLegendItem extends StatelessWidget {
  const _MaLegendItem({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          '$label $value',
          style: p.mono(size: 11, color: color, weight: FontWeight.w500),
        ),
      ],
    );
  }
}

const _maColors = [Color(0xFFD9A754), Color(0xFF6FA8DC), Color(0xFFB48AE2)];

class _KlinePainter extends CustomPainter {
  const _KlinePainter(
    this.bars,
    this.start,
    this.end,
    this.selected,
    this.markerIndexes,
    this.pricedTrades,
    this.priceClusters,
    this.minimum,
    this.maximum,
    this.decimals,
    this.hasVolume,
    this.palette,
    this.costPrice,
  );

  final List<CandleBar> bars;
  final int start;
  final int end;
  final int? selected;
  final List<int> markerIndexes;
  final List<_PlacedPricePoint> pricedTrades;
  final List<_TradePriceCluster> priceClusters;
  final double minimum;
  final double maximum;
  final int decimals;
  final bool hasVolume;
  final AppPalette palette;
  final double? costPrice;

  TextPainter _layoutText(
    String text, {
    Color? color,
    double size = 10,
    FontWeight weight = FontWeight.w400,
  }) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: palette.mono(
          size: size,
          color: color ?? palette.text3,
          weight: weight,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    double dash = 3.5,
    double gap = 3.5,
  }) {
    final total = (end - start).distance;
    if (total <= 0) return;
    final dir = (end - start) / total;
    var dist = 0.0;
    while (dist < total) {
      final next = math.min(dist + dash, total);
      canvas.drawLine(start + dir * dist, start + dir * next, paint);
      dist += dash + gap;
    }
  }

  void _drawTag(
    Canvas canvas,
    String text,
    Offset topLeft, {
    required Color bg,
    required Color fg,
    Color? border,
    double fontSize = 10,
  }) {
    final tp = _layoutText(
      text,
      color: fg,
      size: fontSize,
      weight: FontWeight.w600,
    );
    const padX = 5.0;
    const padY = 2.0;
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        topLeft.dx,
        topLeft.dy,
        tp.width + padX * 2,
        tp.height + padY * 2,
      ),
      const Radius.circular(3.5),
    );
    canvas.drawRRect(rect, Paint()..color = bg);
    if (border != null) {
      canvas.drawRRect(
        rect,
        Paint()
          ..color = border
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
    }
    tp.paint(canvas, Offset(topLeft.dx + padX, topLeft.dy + padY));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final width = math.max(1.0, size.width);
    final top = markerIndexes.isNotEmpty ? 48.0 : 12.0;
    final chartBottom = hasVolume ? size.height * 0.70 : size.height - 24.0;
    final volumeTop = chartBottom + 18.0;
    final volumeBottom = size.height - 22.0;
    final visible = bars.sublist(start, end);
    final volumeMax = hasVolume
        ? visible.map((b) => b.volume).reduce(math.max)
        : 0.0;
    final priceRange = math.max(1e-9, maximum - minimum);
    double y(double value) =>
        top + (maximum - value) / priceRange * (chartBottom - top);

    // Subtle dashed horizontal grid lines + right-aligned inside price labels
    final gridPaint = Paint()
      ..color = palette.borderSoft.withValues(alpha: 0.75)
      ..strokeWidth = 0.8;
    const gridSteps = 4;
    for (var i = 0; i <= gridSteps; i++) {
      final gridY = top + (chartBottom - top) * i / gridSteps;
      _drawDashedLine(canvas, Offset(0, gridY), Offset(width, gridY), gridPaint);
      final priceVal = maximum - priceRange * i / gridSteps;
      final label = priceVal.toStringAsFixed(decimals);
      final tp = _layoutText(
        label,
        color: palette.text3.withValues(alpha: 0.85),
        size: 9.5,
      );
      final labelY = i == 0
          ? gridY + 2
          : (i == gridSteps ? gridY - tp.height - 2 : gridY - tp.height - 2);
      // Soft scrim behind right-aligned Y label so overlapping candles remain legible
      final labelX = math.max(0.0, width - tp.width - 3);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(labelX - 2, labelY - 1, tp.width + 4, tp.height + 2),
          const Radius.circular(2),
        ),
        Paint()..color = palette.surface.withValues(alpha: 0.78),
      );
      tp.paint(canvas, Offset(labelX, labelY));
    }

    // Holding average cost dashed reference line (tag drawn after candles/MAs)
    if (costPrice != null && costPrice!.isFinite && costPrice! > 0) {
      final costY = y(costPrice!).clamp(top, chartBottom);
      final costColor = palette.warning;
      final costPaint = Paint()
        ..color = costColor.withValues(alpha: 0.85)
        ..strokeWidth = 1.15;
      _drawDashedLine(
        canvas,
        Offset(0, costY),
        Offset(width, costY),
        costPaint,
        dash: 5,
        gap: 3.5,
      );
    }

    // Volume section separator & header
    if (hasVolume) {
      canvas.drawLine(
        Offset(0, volumeTop - 2),
        Offset(width, volumeTop - 2),
        Paint()
          ..color = palette.borderSoft
          ..strokeWidth = 0.8,
      );
      final volTitle = _layoutText('VOL', color: palette.text3, size: 9.5);
      volTitle.paint(canvas, Offset(2, chartBottom + 3));
      if (volumeMax > 0) {
        final maxLabel = _layoutText(
          Formats.amountCompact(volumeMax),
          color: palette.text3.withValues(alpha: 0.85),
          size: 9.5,
        );
        maxLabel.paint(
          canvas,
          Offset(math.max(0.0, width - maxLabel.width - 2), chartBottom + 3),
        );
      }
    }

    final step = width / visible.length;
    final markerLine = Paint()
      ..color = palette.accent
      ..strokeWidth = 1;
    for (final index in markerIndexes) {
      final x = (index - start + 0.5) * step;
      canvas.drawLine(Offset(x, top - 6), Offset(x, top), markerLine);
    }

    // Modern solid candlesticks (rounded corners, crisp wicks)
    final candleWidth = (step * 0.66).clamp(1.6, 11.5);
    final cornerRadius = candleWidth >= 4.0
        ? const Radius.circular(1.2)
        : Radius.zero;

    var highIdx = 0;
    var lowIdx = 0;
    for (var i = 0; i < visible.length; i++) {
      final b = visible[i];
      if (b.high > visible[highIdx].high) highIdx = i;
      if (b.low < visible[lowIdx].low) lowIdx = i;

      final x = (i + 0.5) * step;
      final color = b.close >= b.open ? palette.up : palette.down;
      final wickPaint = Paint()
        ..color = color
        ..strokeWidth = candleWidth >= 5 ? 1.15 : 1.0
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, y(b.high)), Offset(x, y(b.low)), wickPaint);

      final bodyTop = y(math.max(b.open, b.close));
      final bodyBottom = y(math.min(b.open, b.close));
      final bodyHeight = math.max(1.5, bodyBottom - bodyTop);
      final bodyRect = Rect.fromLTWH(
        x - candleWidth / 2,
        bodyTop,
        candleWidth,
        bodyHeight,
      );
      final bodyPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill;
      if (cornerRadius == Radius.zero || bodyHeight < 2.5) {
        canvas.drawRect(bodyRect, bodyPaint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(bodyRect, cornerRadius),
          bodyPaint,
        );
      }

      if (hasVolume && volumeMax > 0) {
        final volH = math.max(
          1.0,
          b.volume / volumeMax * (volumeBottom - volumeTop),
        );
        final volRect = Rect.fromLTWH(
          x - candleWidth / 2,
          volumeBottom - volH,
          candleWidth,
          volH,
        );
        final volPaint = Paint()..color = color.withValues(alpha: 0.58);
        if (cornerRadius == Radius.zero || volH < 2.5) {
          canvas.drawRect(volRect, volPaint);
        } else {
          canvas.drawRRect(
            RRect.fromRectAndCorners(
              volRect,
              topLeft: cornerRadius,
              topRight: cornerRadius,
            ),
            volPaint,
          );
        }
      }
    }

    // Moving average lines (MA5 / MA10 / MA20)
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, top, width, chartBottom - top));
    for (final (colorIndex, period) in [5, 10, 20].indexed) {
      final path = Path();
      var started = false;
      for (var index = start; index < end; index++) {
        if (index + 1 < period) continue;
        var sum = 0.0;
        for (var day = index - period + 1; day <= index; day++) {
          sum += bars[day].close;
        }
        final point = Offset((index - start + 0.5) * step, y(sum / period));
        if (started) {
          path.lineTo(point.dx, point.dy);
        } else {
          path.moveTo(point.dx, point.dy);
          started = true;
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.dataColor(_maColors[colorIndex])
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();

    // Visible period High / Low pointers (visual anchors)
    if (visible.length >= 3) {
      void drawExtreme(int relIdx, double priceVal, {required bool isHigh}) {
        final px = (relIdx + 0.5) * step;
        final py = y(priceVal);
        final pointRight = px < width * 0.55;
        final label = pointRight
            ? '← ${priceVal.toStringAsFixed(decimals)}'
            : '${priceVal.toStringAsFixed(decimals)} →';
        final tp = _layoutText(
          label,
          color: palette.text2,
          size: 9.5,
          weight: FontWeight.w500,
        );
        final tx = pointRight
            ? math.min(width - tp.width - 2, px + 3)
            : math.max(2.0, px - tp.width - 3);
        final ty = (isHigh ? py - tp.height * 0.6 : py - tp.height * 0.4).clamp(
          top + 1,
          chartBottom - tp.height - 1,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(tx - 2, ty - 1, tp.width + 4, tp.height + 2),
            const Radius.circular(2),
          ),
          Paint()..color = palette.surface.withValues(alpha: 0.78),
        );
        tp.paint(canvas, Offset(tx, ty));
      }

      drawExtreme(highIdx, visible[highIdx].high, isHigh: true);
      if (lowIdx != highIdx) {
        drawExtreme(lowIdx, visible[lowIdx].low, isHigh: false);
      }
    }

    // Draw holding cost tag above candlesticks and MA lines for clear legibility
    if (costPrice != null && costPrice!.isFinite && costPrice! > 0) {
      final costY = y(costPrice!).clamp(top, chartBottom);
      final costColor = palette.warning;
      final costText = '成本 ${costPrice!.toStringAsFixed(decimals)}';
      final costTp = _layoutText(costText, size: 9.5, weight: FontWeight.w600);
      final tagH = costTp.height + 4;
      _drawTag(
        canvas,
        costText,
        Offset(2, (costY - tagH / 2).clamp(top, chartBottom - tagH)),
        bg: palette.surface.withValues(alpha: 0.92),
        fg: costColor,
        border: costColor.withValues(alpha: 0.65),
        fontSize: 9.5,
      );
    }

    // Latest close reference dashed line + right-axis live price pill
    if (selected == null) {
      final latest = visible.last;
      final latestY = y(latest.close).clamp(top + 8, chartBottom - 8);
      final latestColor = latest.close >= latest.open
          ? palette.up
          : palette.down;
      _drawDashedLine(
        canvas,
        Offset(0, latestY),
        Offset(width, latestY),
        Paint()
          ..color = latestColor.withValues(alpha: 0.55)
          ..strokeWidth = 0.9,
        dash: 3,
        gap: 3,
      );
      final priceText = latest.close.toStringAsFixed(decimals);
      final tp = _layoutText(
        priceText,
        color: Colors.white,
        size: 9.5,
        weight: FontWeight.w600,
      );
      final tagWidth = tp.width + 10;
      final tagHeight = tp.height + 4;
      _drawTag(
        canvas,
        priceText,
        Offset(
          math.max(0.0, width - tagWidth),
          (latestY - tagHeight / 2).clamp(top, chartBottom - tagHeight),
        ),
        bg: latestColor,
        fg: Colors.white,
        fontSize: 9.5,
      );
    }

    // Trade markers connectors & price dots
    final connector = Paint()
      ..color = palette.accent.withValues(alpha: 0.8)
      ..strokeWidth = 1;
    for (final cluster in priceClusters) {
      for (final point in cluster.points) {
        canvas.drawLine(cluster.bounds.bottomCenter, point.position, connector);
      }
    }
    for (final point in pricedTrades) {
      canvas.drawCircle(point.position, 3, Paint()..color = palette.accent);
    }

    // X-axis dates (start, optional middle, end)
    final dateY = size.height - 15;
    final firstDate = _layoutText(Formats.date(visible.first.date), size: 9.5);
    firstDate.paint(canvas, Offset(2, dateY));

    final lastDate = _layoutText(Formats.date(visible.last.date), size: 9.5);
    final lastX = math.max(firstDate.width + 8, width - lastDate.width - 2);
    lastDate.paint(canvas, Offset(lastX, dateY));

    if (visible.length >= 6 && width >= 240) {
      final midBar = visible[visible.length ~/ 2];
      final midDate = _layoutText(Formats.date(midBar.date), size: 9.5);
      final midX = (width - midDate.width) / 2;
      if (midX > firstDate.width + 10 && midX + midDate.width < lastX - 10) {
        midDate.paint(canvas, Offset(midX, dateY));
      }
    }

    // Interactive crosshair + axis callout pills
    if (selected != null && selected! >= start && selected! < end) {
      final selBar = bars[selected!];
      final x = (selected! - start + 0.5) * step;
      final selectedY = y(selBar.close);
      final crossBottom = hasVolume ? volumeBottom : chartBottom;
      final crosshair = Paint()
        ..color = palette.text2.withValues(alpha: 0.72)
        ..strokeWidth = 0.9;
      _drawDashedLine(
        canvas,
        Offset(x, top),
        Offset(x, crossBottom),
        crosshair,
        dash: 3,
        gap: 3,
      );
      _drawDashedLine(
        canvas,
        Offset(0, selectedY),
        Offset(width, selectedY),
        crosshair,
        dash: 3,
        gap: 3,
      );
      final dotColor = selBar.close >= selBar.open ? palette.up : palette.down;
      canvas.drawCircle(Offset(x, selectedY), 4.0, Paint()..color = palette.surface);
      canvas.drawCircle(Offset(x, selectedY), 2.8, Paint()..color = dotColor);

      // Right-axis price pill
      final priceText = selBar.close.toStringAsFixed(decimals);
      final priceTp = _layoutText(priceText, size: 9.5, weight: FontWeight.w600);
      final pTagW = priceTp.width + 10;
      final pTagH = priceTp.height + 4;
      _drawTag(
        canvas,
        priceText,
        Offset(
          math.max(0.0, width - pTagW),
          (selectedY - pTagH / 2).clamp(top, chartBottom - pTagH),
        ),
        bg: palette.surface2,
        fg: palette.text1,
        border: palette.border,
        fontSize: 9.5,
      );

      // Bottom-axis date pill
      final dateText = Formats.date(selBar.date);
      final dateTp = _layoutText(dateText, size: 9.5, weight: FontWeight.w600);
      final dTagW = dateTp.width + 10;
      final dTagH = dateTp.height + 4;
      _drawTag(
        canvas,
        dateText,
        Offset(
          (x - dTagW / 2).clamp(0.0, math.max(0.0, width - dTagW)),
          size.height - dTagH - 1,
        ),
        bg: palette.surface2,
        fg: palette.text1,
        border: palette.border,
        fontSize: 9.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _KlinePainter old) =>
      old.bars != bars ||
      old.start != start ||
      old.end != end ||
      old.selected != selected ||
      !listEquals(old.markerIndexes, markerIndexes) ||
      old.pricedTrades != pricedTrades ||
      old.priceClusters != priceClusters ||
      old.minimum != minimum ||
      old.maximum != maximum ||
      old.decimals != decimals ||
      old.hasVolume != hasVolume ||
      old.palette != palette ||
      old.costPrice != costPrice;
}
