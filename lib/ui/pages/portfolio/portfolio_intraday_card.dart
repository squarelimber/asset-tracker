import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/formats.dart';
import '../../../core/market_session.dart';
import '../../../core/responsive.dart';
import '../../components/intraday_line_chart.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import 'portfolio_intraday.dart';

/// Keeps the live chart close to the balance sheet during the market session.
class PortfolioIntradayCard extends StatelessWidget {
  const PortfolioIntradayCard({
    super.key,
    required this.day,
    required this.session,
  });

  final String day;
  final MarketSession session;

  @override
  Widget build(BuildContext context) {
    if (!session.showsIntradayTrend) return const SizedBox.shrink();
    return PortfolioIntradayTrend(day: day, session: session);
  }
}

class PortfolioIntradayTrend extends ConsumerWidget {
  const PortfolioIntradayTrend({
    super.key,
    required this.day,
    this.session,
  });

  final String day;
  final MarketSession? session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final history = ref.watch(portfolioIntradayHistoryProvider(day));
    final samples = ref.watch(portfolioIntradayProvider(day));
    final rebuilt = history.valueOrNull;
    final samplePoints = samples.valueOrNull ?? const [];
    final hasHistory = rebuilt != null && rebuilt.points.isNotEmpty;
    final points = hasHistory
        ? [
            ...rebuilt.points,
            if (rebuilt.covered == rebuilt.eligible)
              for (final s in samplePoints)
                if (s.minute > rebuilt.points.last.minute) s,
          ]
        : samplePoints;
    final hidden = ref.watch(hideAmountsProvider);

    final latestProfit = points.isEmpty ? null : points.last.profit;
    final highProfit = points.isEmpty
        ? null
        : points.map((p) => p.profit).reduce(math.max);
    final lowProfit = points.isEmpty
        ? null
        : points.map((p) => p.profit).reduce(math.min);
    final lineColor = latestProfit == null || latestProfit == 0
        ? palette.accent
        : palette.changeColor(latestProfit);
    final isLive = session == MarketSession.open;
    final statusLabel = switch (session) {
      MarketSession.open => '盘中实时',
      MarketSession.lunch => '午间休市',
      MarketSession.closed => '收盘走势',
      _ => '盘中估算',
    };

    return TerminalCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Compact single-line header: title + status on left, latest P&L on right
          Row(
            children: [
              Text(
                '今日盈亏走势',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: palette.text1,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: isLive
                      ? palette.accent.withValues(alpha: 0.14)
                      : palette.surface2,
                  borderRadius: BorderRadius.circular(T.rInput),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isLive)
                      Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.only(right: 4),
                        decoration: BoxDecoration(
                          color: palette.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    Text(
                      statusLabel,
                      style: palette.label(
                        size: 11,
                        color: isLive ? palette.accent : palette.text3,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (latestProfit != null)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    hidden ? Formats.masked() : _signedMoney(latestProfit),
                    style: palette.mono(
                      size: 16,
                      weight: FontWeight.w700,
                      color: hidden
                          ? palette.text2
                          : palette.changeColor(latestProfit),
                    ),
                  ),
                ),
            ],
          ),
          if (points.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                if (!hidden && highProfit != null && lowProfit != null)
                  Expanded(
                    child: Text(
                      '高 ${_compactSigned(highProfit)} · 低 ${_compactSigned(lowProfit)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: palette.mono(size: 11, color: palette.text3),
                    ),
                  )
                else
                  const Spacer(),
                Text(
                  '截至 ${minuteLabel(points.last.minute)}',
                  style: palette.mono(size: 11, color: palette.text3),
                ),
              ],
            ),
          ],
          const SizedBox(height: T.s2),
          if (points.isEmpty)
            if (history.isLoading || samples.isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: T.s4),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: Text(
                      history.hasError || samples.hasError
                          ? '今日分时加载失败'
                          : '暂无可用的今日分时行情',
                      style: palette.label(),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      ref.invalidate(portfolioIntradayHistoryProvider(day));
                      ref.invalidate(portfolioIntradayProvider(day));
                    },
                    child: const Text('重试'),
                  ),
                ],
              )
          else if (hidden)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: T.s4),
              child: Center(
                child: Text('金额已隐藏', style: palette.label()),
              ),
            )
          else ...[
            IntradayLineChart(
              points: [
                for (final p in points) (minute: p.minute, value: p.profit),
              ],
              formatValue: _signedMoney,
              formatAxisValue: (v) =>
                  '${v < 0 ? '-' : ''}¥${Formats.num(v.abs())}',
              color: lineColor,
              gridAtBounds: true,
              showAreaFill: true,
              showZeroBaseline: true,
              highlightLastPoint: true,
              height: Responsive.isPhone(context) ? 148 : 156,
            ),
            const SizedBox(height: 6),
            Text(
              hasHistory
                  ? '覆盖 ${rebuilt.covered}/${rebuilt.eligible} 项场内标的 · A股盘中估算'
                  : '基于本机净值点估算（已扣除外部资金进出）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: palette.label(size: 11, color: palette.text3),
            ),
          ],
        ],
      ),
    );
  }

  static String _signedMoney(double value) {
    if (value == 0) return Formats.money(0);
    return '${value > 0 ? '+' : '-'}${Formats.money(value.abs())}';
  }

  static String _compactSigned(double value) {
    if (value == 0) return '¥0';
    return '${value > 0 ? '+' : '-'}¥${Formats.num(value.abs())}';
  }
}
