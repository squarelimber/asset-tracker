import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../data/database.dart';
import '../../../domain/holding_cost.dart';
import '../../../core/symbols.dart';
import '../../../domain/performance_metrics.dart';
import '../../../domain/target_allocation.dart';
import '../../components/overview_app_bar_actions.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../portfolio/portfolio_page.dart' show summaryProvider;
import '../portfolio/portfolio_widgets.dart' show NetWorthChart;
import '../stats/risk_metrics_card.dart';

/// Unified Review hub ("复盘") combining:
/// - Tab 0: 收益与绩效 (Long-term Net Worth / TWR trend + M2 Performance metrics + Earnings Calendar links)
/// - Tab 1: 账户健康度 (Concentration, target allocation deviation, debt leverage, cash buffer + alerts)
/// - Tab 2: AI 投顾 (Links directly into PortfolioAnalysisPage & interactive diagnosis)
class ReviewPage extends ConsumerStatefulWidget {
  const ReviewPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends ConsumerState<ReviewPage> {
  late int _tab = widget.initialTab.clamp(0, 2);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      appBar: AppBar(
        title: const Text('复盘'),
        actions: [
          IconButton(
            tooltip: '收益日历',
            onPressed: () => context.push(
              Uri(
                path: '/earnings-calendar',
                queryParameters: {'date': Formats.date(DateTime.now())},
              ).toString(),
            ),
            icon: const Icon(Icons.calendar_month_outlined, size: 20),
          ),
          const OverviewAppBarActions(),
        ],
      ),
      body: ResponsiveShell(
        child: ListView(
          padding: EdgeInsets.all(Responsive.isPhone(context) ? T.s3 : T.s4),
          children: [
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<int>(value: 0, label: Text('收益与绩效')),
                ButtonSegment<int>(value: 1, label: Text('账户健康度')),
                ButtonSegment<int>(value: 2, label: Text('AI 投顾')),
              ],
              selected: {_tab},
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            ),
            const SizedBox(height: T.s3),
            if (_tab == 0)
              _PerformanceTab(palette: palette)
            else if (_tab == 1)
              const _HealthTab()
            else
              const _AiAdvisorTab(),
          ],
        ),
      ),
    );
  }
}

class _PerformanceTab extends ConsumerWidget {
  const _PerformanceTab({required this.palette});

  final AppPalette palette;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perfAsync = ref.watch(performanceSummaryProvider);
    final hidden = ref.watch(hideAmountsProvider);
    final perf = perfAsync.valueOrNull;

    String fmtPct(double? v, {bool signed = true}) {
      if (v == null || !v.isFinite) return '--';
      if (hidden) return '****';
      final prefix = signed && v >= 0 ? '+' : '';
      return '$prefix${Formats.pct(v)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Long-term asset trend chart (moved cleanly from Overview -> Review)
        NetWorthChart(),
        const SizedBox(height: T.s3),
        // M2 Performance summary card (TWR, XIRR, Max Drawdown, Volatility, Sharpe)
        TerminalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: SectionHeader(label: '组合绩效引擎')),
                  if (perf != null && perf.days > 0)
                    Text(
                      '样本 ${perf.days} 天',
                      style: palette.mono(size: 11, color: palette.text3),
                    ),
                ],
              ),
              const SizedBox(height: T.s2),
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 680 ? 4 : 2;
                  return GridView.count(
                    crossAxisCount: cols,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: T.s2,
                    crossAxisSpacing: T.s2,
                    childAspectRatio: cols == 4 ? 1.85 : 1.75,
                    children: [
                      _PerfBox(
                        label: '时间加权收益 (TWR)',
                        value: fmtPct(perf?.twr),
                        sub: '剔除充提与对账干扰',
                        color: perf?.twr == null
                            ? palette.text2
                            : palette.changeColor(perf!.twr!),
                      ),
                      _PerfBox(
                        label: '资金加权年化 (XIRR)',
                        value: fmtPct(perf?.xirr),
                        sub: '计入资金进出时点权重',
                        color: perf?.xirr == null
                            ? palette.text2
                            : palette.changeColor(perf!.xirr!),
                      ),
                      _PerfBox(
                        label: '最大回撤',
                        value: fmtPct(perf?.maxDrawdown, signed: false),
                        sub: _drawdownSub(perf),
                        color: perf?.maxDrawdown == null
                            ? palette.text2
                            : palette.down,
                      ),
                      _PerfBox(
                        label: '夏普比率 / 波动',
                        value: hidden
                            ? '****'
                            : (perf?.sharpeRatio?.toStringAsFixed(2) ?? '--'),
                        sub: perf?.annualizedVolatility == null
                            ? '样本不足'
                            : '年化波动 ${Formats.pct(perf!.annualizedVolatility!)}',
                        color: palette.text1,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: T.s3),
        // Preserve existing RiskMetricsCard (with customizable risk-free rate)
        const RiskMetricsCard(),
        const SizedBox(height: T.s3),
        // Quick links to detailed earnings views
        TerminalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(label: '收益明细与统计'),
              const SizedBox(height: T.s2),
              Wrap(
                spacing: T.s2,
                runSpacing: T.s2,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => context.push('/earnings-calendar'),
                    icon: const Icon(Icons.calendar_month_outlined, size: 16),
                    label: const Text('每日收益日历'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.push('/product-earnings'),
                    icon: const Icon(Icons.bar_chart_outlined, size: 16),
                    label: const Text('单品月度收益'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.push('/category-earnings'),
                    icon: const Icon(Icons.pie_chart_outline, size: 16),
                    label: const Text('分类收益归因'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.push('/stats'),
                    icon: const Icon(Icons.assessment_outlined, size: 16),
                    label: const Text('交易统计报表'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _drawdownSub(PerformanceSummary? p) {
    if (p == null || p.maxDrawdownStart == null || p.maxDrawdownEnd == null) {
      return '暂无回撤区间';
    }
    final start = p.maxDrawdownStart!.length >= 10
        ? p.maxDrawdownStart!.substring(5)
        : p.maxDrawdownStart!;
    final end = p.maxDrawdownEnd!.length >= 10
        ? p.maxDrawdownEnd!.substring(5)
        : p.maxDrawdownEnd!;
    final rec = p.recoveryDays == null ? '未完全修复' : '${p.recoveryDays}天修复';
    return '$start→$end · $rec';
  }
}

class _PerfBox extends StatelessWidget {
  const _PerfBox({
    required this.label,
    required this.value,
    required this.sub,
    required this.color,
  });

  final String label;
  final String value;
  final String sub;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: palette.bg,
        border: Border.all(color: palette.borderSoft),
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: palette.label(size: 10, color: palette.text3),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: palette.mono(
                size: 16,
                weight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: palette.mono(size: 9, color: palette.text3),
          ),
        ],
      ),
    );
  }
}

class _HealthTab extends ConsumerWidget {
  const _HealthTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final summary = ref.watch(summaryProvider).valueOrNull;
    final groups = ref.watch(instrumentGroupsProvider);
    final rates =
        ref.watch(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    final plan =
        ref.watch(targetAllocationProvider).valueOrNull ??
        const <AssetCategory, double>{};
    final events =
        ref.watch(alertEventsProvider).valueOrNull ?? const <AlertEventRow>[];

    final totalAssets = summary?.totalAssets ?? 0;
    final totalDebt = summary?.totalLiabilities ?? 0;

    // 1. Top merged-instrument concentration
    String topName = '--';
    var topPct = 0.0;
    if (totalAssets > 0) {
      for (final list in groups.values) {
        final first = list.first;
        final type = AssetType.fromStorage(first.assetType);
        if (type == AssetType.liability || type.isAmountBased) continue;
        var val = 0.0;
        for (final h in list) {
          final p = h.latestPrice > 0 ? h.latestPrice : effectiveCostOf(h);
          val += h.quantity * p * valueRateOf(h, rates);
        }
        final pct = val / totalAssets;
        if (pct > topPct) {
          topPct = pct;
          topName = first.name;
        }
      }
    }

    // 2. Max target allocation deviation
    var maxDevPp = 0;
    String maxDevCat = '未设目标';
    if (summary != null && totalAssets > 0 && plan.isNotEmpty) {
      for (final b in summary.categoryBreakdown) {
        final actual = b.marketValue / totalAssets;
        final target = plan[b.category] ?? 0;
        if (target <= 0) continue;
        final pp = ((actual - target) * 100).round();
        if (pp.abs() >= maxDevPp.abs()) {
          maxDevPp = pp;
          maxDevCat = b.category.label;
        }
      }
    }

    // 3. Debt ratio
    final debtRatio = totalAssets > 0 ? totalDebt / totalAssets : 0.0;

    // 4. Cash / liquid buffer
    var liquidAssets = 0.0;
    if (summary != null) {
      for (final b in summary.breakdown) {
        if (b.type.isAmountBased) liquidAssets += b.marketValue;
      }
    }
    final cashRatio = totalAssets > 0 ? liquidAssets / totalAssets : 0.0;

    var score = 100;
    if (topPct > 0.25) score -= 12;
    if (maxDevPp.abs() >= 5) score -= 8;
    if (debtRatio > 0.30) score -= 15;
    if (cashRatio < 0.05 && totalAssets > 0) score -= 10;
    score = score.clamp(0, 100);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TerminalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: SectionHeader(label: '账户健康度体检')),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surface2,
                      border: Border.all(
                        color: score >= 80 ? palette.down : palette.warning,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Text(
                      '$score 分 · ${score >= 80 ? '良好' : '建议关注'}',
                      style: palette.mono(
                        size: 11,
                        weight: FontWeight.w600,
                        color: score >= 80 ? palette.down : palette.warning,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: T.s3),
              _HealthItem(
                title: '单一标的集中度（$topName）',
                trailing: '${Formats.pct(topPct)} · ${topPct > 0.25 ? '偏高 (>25%)' : '健康'}',
                ratio: (topPct / 0.40).clamp(0.0, 1.0),
                warn: topPct > 0.25,
              ),
              const SizedBox(height: T.s3),
              _HealthItem(
                title: '目标配比最大偏离（$maxDevCat）',
                trailing: plan.isEmpty
                    ? '未设置目标'
                    : '${maxDevPp >= 0 ? '+' : ''}$maxDevPp pp',
                ratio: (maxDevPp.abs() / 15.0).clamp(0.0, 1.0),
                warn: maxDevPp.abs() >= 5,
              ),
              const SizedBox(height: T.s3),
              _HealthItem(
                title: '资产负债率（总负债 / 总资产）',
                trailing: '${Formats.pct(debtRatio)} · ${debtRatio > 0.30 ? '偏高' : '健康'}',
                ratio: (debtRatio / 0.50).clamp(0.0, 1.0),
                warn: debtRatio > 0.30,
              ),
              const SizedBox(height: T.s3),
              _HealthItem(
                title: '高流动性现金与活期缓冲',
                trailing: '${Formats.pct(cashRatio)} · ${cashRatio >= 0.10 ? '充裕' : '偏紧'}',
                ratio: (cashRatio / 0.30).clamp(0.0, 1.0),
                warn: cashRatio < 0.05 && totalAssets > 0,
              ),
            ],
          ),
        ),
        const SizedBox(height: T.s3),
        TerminalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SectionHeader(label: '规则提醒与告警 (${events.length})'),
                  ),
                  TextButton(
                    onPressed: () => context.push('/alerts'),
                    child: const Text('管理规则 ›'),
                  ),
                ],
              ),
              if (events.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: T.s2),
                  child: Text(
                    '当前暂无触发中的风险告警',
                    style: TextStyle(color: palette.text3, fontSize: 12),
                  ),
                )
              else
                for (final e in events.take(5))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(
                          Icons.notifications_active_outlined,
                          size: 16,
                          color: palette.warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.title,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: palette.text1,
                                ),
                              ),
                              Text(
                                e.message,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: palette.label(
                                  size: 11,
                                  color: palette.text3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HealthItem extends StatelessWidget {
  const _HealthItem({
    required this.title,
    required this.trailing,
    required this.ratio,
    required this.warn,
  });

  final String title;
  final String trailing;
  final double ratio;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final barColor = warn ? palette.warning : palette.down;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: palette.text1),
              ),
            ),
            const SizedBox(width: T.s2),
            Text(
              trailing,
              style: palette.mono(size: 11, color: barColor),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 5,
            backgroundColor: palette.bg,
            color: barColor,
          ),
        ),
      ],
    );
  }
}

class _AiAdvisorTab extends ConsumerWidget {
  const _AiAdvisorTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final perf = ref.watch(performanceSummaryProvider).valueOrNull;
    return TerminalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(label: 'AI 组合诊断与投顾'),
          const SizedBox(height: T.s2),
          Text(
            '结合最新持仓结构、TWR/XIRR 绩效、最大回撤与健康度体检，生成结构化投研报告并支持多轮对话追问。',
            style: TextStyle(fontSize: 12, color: palette.text2, height: 1.5),
          ),
          if (perf != null && perf.twr != null) ...[
            const SizedBox(height: T.s3),
            Container(
              padding: const EdgeInsets.all(T.s3),
              decoration: BoxDecoration(
                color: palette.bg,
                border: Border.all(color: palette.borderSoft),
                borderRadius: BorderRadius.circular(T.rInput),
              ),
              child: Text(
                '当前组合参考上下文：样本 ${perf.days} 天 · '
                'TWR ${perf.twr! >= 0 ? '+' : ''}${Formats.pct(perf.twr!)}'
                '${perf.maxDrawdown == null ? '' : ' · 最大回撤 ${Formats.pct(perf.maxDrawdown!)}'}'
                '${perf.sharpeRatio == null ? '' : ' · 夏普 ${perf.sharpeRatio!.toStringAsFixed(2)}'}',
                style: palette.mono(size: 11, color: palette.text2),
              ),
            ),
          ],
          const SizedBox(height: T.s3),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => context.push('/portfolio-analysis'),
              icon: const Icon(Icons.analytics_outlined, size: 18),
              label: const Text('进入 AI 投资分析与对话'),
            ),
          ),
        ],
      ),
    );
  }
}
