import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../core/market_session.dart';
import '../../core/symbols.dart';
import '../../data/database.dart';
import '../../domain/daily_earnings.dart';
import '../../domain/earnings_breakdown.dart';
import '../../domain/product_monthly_earnings.dart';
import '../pages/holdings/open_holding_details.dart';
import '../tokens.dart';

/// Three-card horizontal spotlight strip on the Overview page.
///
/// During active market sessions with daily movers it highlights:
///   今日最佳 · 今日最差 · 本月最佳
/// On weekends, pre-open, or quiet days without daily moves it automatically
/// fills with evergreen portfolio insights:
///   本月最佳 · 累计最赚 · 最大仓位
class RotatingSpotlightCard extends ConsumerWidget {
  const RotatingSpotlightCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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

    final cards = _buildCards(
      context,
      todayAsync: todayAsync,
      productsAsync: productsAsync,
      holdings: holdings,
      rates: rates,
      today: today,
      hidden: hidden,
      monthHasGap: monthHasGap,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 660) {
          return Row(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: T.s2),
                Expanded(child: _SpotlightTile(data: cards[i])),
              ],
            ],
          );
        }
        // Compact phone width: show ~2.2 cards side-by-side so the user sees
        // winners/losers at a glance and naturally discovers the 3rd card.
        final cardWidth = (constraints.maxWidth * 0.45).clamp(152.0, 210.0);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: T.s2),
                SizedBox(width: cardWidth, child: _SpotlightTile(data: cards[i])),
              ],
            ],
          ),
        );
      },
    );
  }

  List<_SpotlightData> _buildCards(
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

    // Off-hours / weekend / quiet day fallback: promote evergreen insights
    // instead of displaying two empty "今日暂无涨跌数据" placeholders.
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

    // No holdings loaded yet (or isolated widget test with empty holdings).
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

  /// 今日最佳/最差沿用收益日历的产品分解，不将本金流入流出当作收益。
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

  /// 本月最佳与产品收益月历使用相同的月度汇总。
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
    final active = <({HoldingRow row, AssetType type, double value, double? cost})>[];
    for (final h in holdings) {
      if (h.archived || h.quantity <= 0) continue;
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) continue;
      final rate = valueRateOfOrNull(h, rates) ?? (h.currency == 'CNY' ? 1.0 : null);
      if (rate == null) continue;
      final rawVal = type.isAmountBased ? h.quantity : h.quantity * h.latestPrice;
      final value = rawVal * rate;
      if (!value.isFinite || value <= 0) continue;
      totalAssets += value;
      double? cost;
      if (h.costRecorded) {
        final rawCost = type.isAmountBased ? h.costPrice : h.quantity * h.costPrice;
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

class _SpotlightTile extends StatelessWidget {
  const _SpotlightTile({required this.data});

  final _SpotlightData data;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasValue = data.name != null;
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rCard),
        side: BorderSide(color: palette.borderSoft),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: data.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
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
                  const Spacer(),
                  if (data.onTap != null)
                    Icon(Icons.chevron_right, size: 15, color: palette.text3),
                ],
              ),
              const SizedBox(height: 8),
              if (hasValue) ...[
                Row(
                  children: [
                    if (data.type != null) ...[
                      Icon(data.type!.icon, size: 13, color: palette.text3),
                      const SizedBox(width: 4),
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
                ),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          data.primaryValue ?? '',
                          style: palette.mono(
                            size: 14,
                            weight: FontWeight.w700,
                            color: data.primaryColor ?? palette.text1,
                          ),
                        ),
                      ),
                    ),
                    if (data.secondaryText != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        data.secondaryText!,
                        style: palette.mono(size: 11, color: palette.text3),
                      ),
                    ],
                  ],
                ),
              ] else ...[
                Text(
                  data.emptyText ?? '暂无数据',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: palette.text3),
                ),
                const SizedBox(height: 6),
                Text(
                  '—',
                  style: palette.mono(size: 13, color: palette.text3),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
