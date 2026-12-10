import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../core/market_session.dart';
import '../../core/symbols.dart';
import '../../core/ui_prefs.dart';
import '../../data/database.dart';
import '../../domain/daily_earnings.dart';
import '../../domain/earnings_breakdown.dart';
import '../../domain/product_monthly_earnings.dart';
import '../pages/holdings/open_holding_details.dart';
import '../tokens.dart';

/// Compact rolling spotlight strip on the Overview page.
///
/// - Desktop (`>= 960px`): shows all three spotlight items side-by-side.
/// - Compact / Phone: smoothly rolls through the three items with vertical
///   slide+fade transitions, horizontal swipe support, and dot indicators.
/// - Content adapts automatically:
///   - Active market day with movers: 今日最佳 · 今日最差 · 本月最佳
///   - Off-hours / weekend / quiet day: 本月最佳 · 累计最赚 · 最大仓位
class RotatingSpotlightCard extends ConsumerStatefulWidget {
  const RotatingSpotlightCard({super.key});

  @override
  ConsumerState<RotatingSpotlightCard> createState() =>
      _RotatingSpotlightCardState();
}

class _RotatingSpotlightCardState extends ConsumerState<RotatingSpotlightCard> {
  Timer? _timer;
  int _holdMs = defaultSpotlightHoldMs;
  int _index = 0;
  bool _canCycle = false;
  bool _hovering = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _canCycle =
        MediaQuery.sizeOf(context).width < 960 &&
        !MediaQuery.disableAnimationsOf(context);
    _scheduleNext();
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (!_canCycle || _hovering) return;
    _timer = Timer(Duration(milliseconds: _holdMs), () {
      if (!mounted) return;
      setState(() => _index = (_index + 1) % 3);
      _scheduleNext();
    });
  }

  void _step(int delta) {
    setState(() => _index = (_index + delta) % 3);
    _scheduleNext();
  }

  void _selectIndex(int i) {
    setState(() => _index = i % 3);
    _scheduleNext();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayAsync = ref.watch(earningsBreakdownProvider(today));
    final productsAsync = ref.watch(productEarningsProvider(today.year));
    final holdings =
        ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final rates =
        ref.watch(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    const calculator = DailyEarningsCalculator();
    final earnings = ref.watch(dailyEarningsProvider).valueOrNull ?? const [];
    final monthHasGap = calculator
        .monthOf(earnings, today.year, today.month)
        .hasUnallocatedProfit;
    final hidden = ref.watch(hideAmountsProvider);
    final holdMs = ref.watch(spotlightHoldMsProvider).valueOrNull;
    if (holdMs != null && holdMs != _holdMs) {
      _holdMs = holdMs;
      _scheduleNext();
    }

    final items = _buildItems(
      context,
      todayAsync: todayAsync,
      productsAsync: productsAsync,
      holdings: holdings,
      rates: rates,
      today: today,
      hidden: hidden,
      monthHasGap: monthHasGap,
    );
    final activeIdx = _index % items.length;
    final desktop = MediaQuery.sizeOf(context).width >= 960;

    return MouseRegion(
      onEnter: (_) {
        _hovering = true;
        _scheduleNext();
      },
      onExit: (_) {
        _hovering = false;
        _scheduleNext();
      },
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(T.rCard),
          side: BorderSide(color: palette.borderSoft),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: 58,
          child: desktop
              ? Row(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: VerticalDivider(
                            width: 1,
                            color: palette.borderSoft,
                          ),
                        ),
                      Expanded(child: _SpotlightRowContent(data: items[i])),
                    ],
                  ],
                )
              : GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: (details) {
                    final vx = details.primaryVelocity ?? 0;
                    if (vx < -120) {
                      _step(1);
                    } else if (vx > 120) {
                      _step(2); // -1 mod 3
                    }
                  },
                  child: Row(
                    children: [
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) {
                            final offset = Tween<Offset>(
                              begin: const Offset(0, 0.25),
                              end: Offset.zero,
                            ).animate(animation);
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: offset,
                                child: child,
                              ),
                            );
                          },
                          child: KeyedSubtree(
                            key: ValueKey(activeIdx),
                            child: _SpotlightRowContent(data: items[activeIdx]),
                          ),
                        ),
                      ),
                      // Minimal interactive dot indicator replaces clunky skip button.
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < items.length; i++)
                              Tooltip(
                                message: i == (activeIdx + 1) % items.length
                                    ? '下一项'
                                    : items[i].tag,
                                child: Semantics(
                                  button: true,
                                  selected: i == activeIdx,
                                  label: i == (activeIdx + 1) % items.length
                                      ? '下一项'
                                      : items[i].tag,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _selectIndex(i),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 2.5,
                                        vertical: 8,
                                      ),
                                      child: AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 180,
                                        ),
                                        width: i == activeIdx ? 10 : 4,
                                        height: 4,
                                        decoration: BoxDecoration(
                                          color: i == activeIdx
                                              ? items[activeIdx].tagColor
                                              : palette.border,
                                          borderRadius: BorderRadius.circular(
                                            2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  List<_SpotlightData> _buildItems(
    BuildContext context, {
    required AsyncValue<EarningsBreakdown> todayAsync,
    required AsyncValue<List<ProductEarnings>> productsAsync,
    required List<HoldingRow> holdings,
    required Map<String, double> rates,
    required DateTime today,
    required bool hidden,
    required bool monthHasGap,
  }) {
    final palette = context.palette;
    final spot = _todaySpotlight(todayAsync.valueOrNull);
    final monthBest = monthHasGap
        ? null
        : _monthBest(productsAsync.valueOrNull, today);
    final hasTodayMovers = spot.winner != null || spot.loser != null;

    final monthCard = monthBest == null
        ? _SpotlightData(
            tag: '本月最佳',
            tagColor: palette.accent,
            emptyText: productsAsync.hasError || monthHasGap
                ? '历史明细待更新'
                : '本月暂无收益数据',
          )
        : _SpotlightData(
            tag: '本月最佳',
            tagColor: palette.accent,
            name: monthBest.name,
            type: monthBest.type,
            primaryValue: hidden
                ? Formats.masked()
                : _signedAmount(monthBest.delta),
            primaryColor: hidden
                ? palette.text2
                : palette.changeColor(monthBest.delta),
            onTap: monthBest.holdingIds.isEmpty
                ? null
                : () => openProductDetails(context, monthBest.holdingIds),
          );

    if (hasTodayMovers) {
      final emptyToday = _emptyTodayText(
        loading: todayAsync.isLoading,
        unavailable:
            todayAsync.hasError ||
            (todayAsync.valueOrNull?.spansMultipleDays ?? false) ||
            (todayAsync.valueOrNull?.profit != null &&
                todayAsync.valueOrNull?.verified == false),
        today: today,
      );
      return [
        spot.winner == null
            ? _SpotlightData(
                tag: '今日最佳',
                tagColor: palette.up,
                emptyText: emptyToday,
              )
            : _SpotlightData(
                tag: '今日最佳',
                tagColor: palette.up,
                name: spot.winner!.name,
                type: spot.winner!.type,
                primaryValue: hidden
                    ? Formats.masked()
                    : _signedAmount(spot.winner!.delta),
                primaryColor: hidden
                    ? palette.text2
                    : palette.changeColor(spot.winner!.delta),
                onTap: () =>
                    openProductDetails(context, spot.winner!.holdingIds),
              ),
        spot.loser == null
            ? _SpotlightData(
                tag: '今日最差',
                tagColor: palette.down,
                emptyText: emptyToday,
              )
            : _SpotlightData(
                tag: '今日最差',
                tagColor: palette.down,
                name: spot.loser!.name,
                type: spot.loser!.type,
                primaryValue: hidden
                    ? Formats.masked()
                    : _signedAmount(spot.loser!.delta),
                primaryColor: hidden
                    ? palette.text2
                    : palette.changeColor(spot.loser!.delta),
                onTap: () =>
                    openProductDetails(context, spot.loser!.holdingIds),
              ),
        monthCard,
      ];
    }

    // Off-hours / weekend / quiet day fallback: promote evergreen insights.
    final fallback = _evergreenSpotlights(holdings, rates);
    if (fallback.topEarner != null || fallback.largestPosition != null) {
      final earner = fallback.topEarner;
      final largest = fallback.largestPosition;
      return [
        monthCard,
        earner == null
            ? _SpotlightData(
                tag: '累计最赚',
                tagColor: palette.up,
                emptyText: '暂无持仓收益',
              )
            : _SpotlightData(
                tag: '累计最赚',
                tagColor: palette.up,
                name: earner.name,
                type: earner.type,
                primaryValue: hidden
                    ? Formats.masked()
                    : _signedAmount(earner.profit),
                primaryColor: hidden
                    ? palette.text2
                    : palette.changeColor(earner.profit),
                secondaryText: earner.pct == null
                    ? null
                    : '${earner.pct! >= 0 ? '+' : ''}${Formats.pct(earner.pct!)}',
                onTap: () => openProductDetails(context, [earner.holdingId]),
              ),
        largest == null
            ? _SpotlightData(
                tag: '最大仓位',
                tagColor: palette.text2,
                emptyText: '暂无持仓数据',
              )
            : _SpotlightData(
                tag: '最大仓位',
                tagColor: palette.text2,
                name: largest.name,
                type: largest.type,
                primaryValue: hidden
                    ? Formats.masked()
                    : Formats.amountCompact(largest.value),
                primaryColor: palette.text1,
                secondaryText: '占比 ${Formats.pct0(largest.weight)}',
                onTap: () => openProductDetails(context, [largest.holdingId]),
              ),
      ];
    }

    final emptyToday = _emptyTodayText(
      loading: todayAsync.isLoading,
      unavailable:
          todayAsync.hasError ||
          (todayAsync.valueOrNull?.spansMultipleDays ?? false) ||
          (todayAsync.valueOrNull?.profit != null &&
              todayAsync.valueOrNull?.verified == false),
      today: today,
    );
    return [
      _SpotlightData(tag: '今日最佳', tagColor: palette.up, emptyText: emptyToday),
      _SpotlightData(tag: '今日最差', tagColor: palette.down, emptyText: emptyToday),
      monthCard,
    ];
  }

  static String _signedAmount(double v) =>
      v >= 0 ? '+${Formats.amount(v)}' : Formats.amount(v);

  static String _emptyTodayText({
    required bool loading,
    required bool unavailable,
    required DateTime today,
  }) {
    if (loading) return '正在加载今日行情…';
    if (unavailable) return '收益明细待更新';
    if (aShareSession(today) == MarketSession.weekend) {
      return '今日休市';
    }
    return '今日暂无涨跌';
  }

  ({_SpotEntry? winner, _SpotEntry? loser}) _todaySpotlight(
    EarningsBreakdown? today,
  ) {
    if (today == null || !today.verified || today.spansMultipleDays) {
      return (winner: null, loser: null);
    }
    _SpotEntry? winner;
    _SpotEntry? loser;
    for (final t in today.rows) {
      final delta = t.profit;
      if (delta.abs() < 0.01) continue;
      if (winner == null || delta > winner.delta) {
        winner = _SpotEntry(
          holdingIds: [t.holdingId],
          name: t.name,
          type: t.type,
          delta: delta,
        );
      }
      if (loser == null || delta < loser.delta) {
        loser = _SpotEntry(
          holdingIds: [t.holdingId],
          name: t.name,
          type: t.type,
          delta: delta,
        );
      }
    }
    return (winner: winner, loser: loser);
  }

  _SpotEntry? _monthBest(List<ProductEarnings>? products, DateTime now) {
    if (products == null) return null;
    _SpotEntry? best;
    for (final p in products) {
      final month = const ProductEarningsCalculator().monthOf(
        p,
        now.year,
        now.month,
      );
      if (month.days == 0) continue;
      final delta = month.profit;
      if (best == null || delta > best.delta) {
        best = _SpotEntry(
          holdingIds: p.holdingIds,
          name: p.name,
          type: p.type,
          delta: delta,
        );
      }
    }
    return best;
  }

  ({
    ({int holdingId, String name, AssetType type, double profit, double? pct})?
    topEarner,
    ({int holdingId, String name, AssetType type, double value, double weight})?
    largestPosition,
  })
  _evergreenSpotlights(
    List<HoldingRow> holdings,
    Map<String, double> rates,
  ) {
    var totalAssets = 0.0;
    final active =
        <({HoldingRow row, AssetType type, double value, double? cost})>[];
    for (final h in holdings) {
      if (h.archived || h.quantity <= 0) continue;
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) continue;
      final rate =
          valueRateOfOrNull(h, rates) ?? (h.currency == 'CNY' ? 1.0 : null);
      if (rate == null) continue;
      final rawVal = type.isAmountBased ? h.quantity : h.quantity * h.latestPrice;
      final value = rawVal * rate;
      if (!value.isFinite || value <= 0) continue;
      totalAssets += value;
      double? cost;
      if (h.costRecorded) {
        final rawCost =
            type.isAmountBased ? h.costPrice : h.quantity * h.costPrice;
        cost = rawCost * costRateOf(h, rates);
      }
      active.add((row: h, type: type, value: value, cost: cost));
    }
    if (active.isEmpty || totalAssets <= 0) {
      return (topEarner: null, largestPosition: null);
    }

    ({int holdingId, String name, AssetType type, double profit, double? pct})?
    topEarner;
    ({int holdingId, String name, AssetType type, double value, double weight})?
    largestPosition;

    for (final item in active) {
      if (largestPosition == null || item.value > largestPosition.value) {
        largestPosition = (
          holdingId: item.row.id,
          name: item.row.name,
          type: item.type,
          value: item.value,
          weight: item.value / totalAssets,
        );
      }
      if (item.cost != null) {
        final profit = item.value - item.cost!;
        if (profit.abs() >= 0.01 &&
            (topEarner == null || profit > topEarner.profit)) {
          topEarner = (
            holdingId: item.row.id,
            name: item.row.name,
            type: item.type,
            profit: profit,
            pct: item.cost! > 0 ? profit / item.cost! : null,
          );
        }
      }
    }
    return (topEarner: topEarner, largestPosition: largestPosition);
  }
}

class _SpotEntry {
  const _SpotEntry({
    required this.holdingIds,
    required this.name,
    required this.type,
    required this.delta,
  });

  final List<int> holdingIds;
  final String name;
  final AssetType type;
  final double delta;
}

class _SpotlightData {
  const _SpotlightData({
    required this.tag,
    required this.tagColor,
    this.name,
    this.type,
    this.primaryValue,
    this.primaryColor,
    this.secondaryText,
    this.emptyText,
    this.onTap,
  });

  final String tag;
  final Color tagColor;
  final String? name;
  final AssetType? type;
  final String? primaryValue;
  final Color? primaryColor;
  final String? secondaryText;
  final String? emptyText;
  final VoidCallback? onTap;
}

class _SpotlightRowContent extends StatelessWidget {
  const _SpotlightRowContent({required this.data});

  final _SpotlightData data;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasValue = data.name != null;
    return InkWell(
      onTap: data.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: 8),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: data.tagColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(T.rInput),
              ),
              child: Text(
                data.tag,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: data.tagColor,
                ),
              ),
            ),
            const SizedBox(width: T.s2),
            Expanded(
              child: hasValue
                  ? Row(
                      children: [
                        if (data.type != null) ...[
                          Icon(data.type!.icon, size: 14, color: palette.text3),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            data.name!,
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
                    )
                  : Text(
                      data.emptyText ?? '暂无数据',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: palette.text3),
                    ),
            ),
            if (hasValue) ...[
              const SizedBox(width: T.s2),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    data.primaryValue ?? '',
                    style: palette.mono(
                      size: 13,
                      weight: FontWeight.w700,
                      color: data.primaryColor ?? palette.text1,
                    ),
                  ),
                  if (data.secondaryText != null)
                    Text(
                      data.secondaryText!,
                      style: palette.mono(size: 10, color: palette.text3),
                    ),
                ],
              ),
              if (data.onTap != null) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 15, color: palette.text3),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
