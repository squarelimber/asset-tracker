import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/history_sync.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/holding_cost.dart';
import '../../../domain/performance_metrics.dart';
import '../../../domain/range_stats.dart';
import '../../../domain/target_allocation.dart';
import '../../components/modern_dialog.dart';
import '../../components/overview_app_bar_actions.dart';
import '../../components/rebuild_history_dialog.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../calendar/earnings_calendar_page.dart' show EarningsCalendarCard;
import '../portfolio/portfolio_analysis_page.dart';
import '../portfolio/portfolio_page.dart' show summaryProvider;
import '../portfolio/portfolio_widgets.dart' show NetWorthChart;
import '../portfolio/target_allocation_dialog.dart';

/// Unified Review hub ("复盘") combining:
/// - Tab 0: 收益与绩效 (Net Worth / Return trend + Unified Portfolio Performance +
///   Inline Earnings Calendar + Side-by-side Category & Instrument attribution cards)
/// - Tab 1: 账户健康度 (Concentration, target allocation deviation, debt leverage, cash buffer + alerts)
/// - Tab 2: AI 投顾 (Directly embeds PortfolioAnalysisPage — zero second-level jump)
class ReviewPage extends ConsumerStatefulWidget {
  const ReviewPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends ConsumerState<ReviewPage> {
  late int _tab = widget.initialTab.clamp(0, 2);

  @override
  void didUpdateWidget(covariant ReviewPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _tab = widget.initialTab.clamp(0, 2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('复盘'),
        actions: const [OverviewAppBarActions()],
      ),
      body: ResponsiveShell(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, pad, pad, T.s2),
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment<int>(value: 0, label: Text('收益与绩效')),
                  ButtonSegment<int>(value: 1, label: Text('账户健康度')),
                  ButtonSegment<int>(value: 2, label: Text('AI 投顾')),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() => _tab = s.first),
              ),
            ),
            Expanded(
              child: _tab == 2
                  ? Padding(
                      padding: EdgeInsets.symmetric(horizontal: pad),
                      child: const PortfolioAnalysisPage(embedded: true),
                    )
                  : ListView(
                      padding: EdgeInsets.fromLTRB(pad, T.s1, pad, pad),
                      children: [
                        if (_tab == 0)
                          _PerformanceTab(palette: palette)
                        else
                          const _HealthTab(),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PerformanceTab extends ConsumerStatefulWidget {
  const _PerformanceTab({required this.palette});

  final AppPalette palette;

  @override
  ConsumerState<_PerformanceTab> createState() => _PerformanceTabState();
}

class _PerformanceTabState extends ConsumerState<_PerformanceTab> {
  RangeOption _range = RangeOption.ytd;
  DateTime? _customFrom;
  DateTime? _customTo;

  void _showPerformanceMethodDialog(
    BuildContext context, {
    required double rfRate,
    required String? effectiveStartDate,
  }) {
    final startNote = effectiveStartDate == null
        ? '未设置起始日限制'
        : '已设定从 $effectiveStartDate 起算（更早快照不计入）';
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('组合绩效口径'),
        content: Text(
          '• 统计区间与上方净值趋势图实时联动；$startNote。\n'
          '• 时间加权收益 (TWR)：按每日净值分段复利，剔除充提与余额校准干扰，衡量策略本身表现。\n'
          '• 资金加权年化 (XIRR)：计入资金进出时点与金额权重，反映真实资金年化回报（区间满 30 天展示）。\n'
          '• 最大回撤：基于 TWR 曲线计算区间内高点至低点最大跌幅及修复天数。\n'
          '• 夏普比率与波动率：按 252 个交易日年化波动率，并结合无风险年利率（${Formats.pct(rfRate)}）估算（区间满 30 天展示）。',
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

  Future<void> _openSettings(
    BuildContext context, {
    required String? startDate,
    required double rfRate,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => _PerformanceSettingsDialog(
        currentStartDate: startDate,
        currentRiskFreeRate: rfRate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final allSnapshots =
        ref.watch(snapshotsProvider).valueOrNull ?? const <SnapshotRow>[];
    final rfRate =
        ref.watch(riskFreeRateProvider).valueOrNull ?? defaultRiskFreeRate;
    final effectiveStartDate =
        ref.watch(performanceStartDateProvider).valueOrNull;
    final historyPending =
        !kIsWeb &&
        (ref.watch(historyDirtyFlagProvider).valueOrNull == historyDirtySet ||
            ref.watch(historyFullRebuildFlagProvider).valueOrNull == '1');
    final hidden = ref.watch(hideAmountsProvider);

    final filteredSnapshots = const RangeStatsCalculator().filterForRange(
      allSnapshots,
      range: _range,
      now: DateTime.now(),
      customFrom: _customFrom,
      customTo: _customTo,
      effectiveStartDate: effectiveStartDate,
    );
    final perf = const PerformanceCalculator().compute(
      filteredSnapshots,
      riskFreeRate: rfRate,
    );
    final shortWindow =
        perf.days >= 2 &&
        perf.spanDays < PerformanceCalculator.defaultMinAnnualizeDays;

    String fmtPct(double? v, {bool signed = true}) {
      if (v == null || !v.isFinite) return '--';
      if (hidden) return '****';
      final prefix = signed && v >= 0 ? '+' : '';
      return '$prefix${Formats.pct(v)}';
    }

    final rangeLabel = _range == RangeOption.custom &&
            _customFrom != null &&
            _customTo != null
        ? '自定义'
        : _range.label;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (historyPending) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: palette.warning.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(
                color: palette.warning.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.history_toggle_off,
                  size: 16,
                  color: palette.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '历史流水或持仓已变更，历史曲线与日历待手动同步',
                    style: palette.label(size: 11.5, color: palette.text1),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => showRebuildHistoryDialog(context, ref),
                  child: const Text('立即重建'),
                ),
              ],
            ),
          ),
          const SizedBox(height: T.s3),
        ],
        // 1. Long-term net worth & return trend chart (range-linked with performance below)
        NetWorthChart(
          range: _range,
          customFrom: _customFrom,
          customTo: _customTo,
          effectiveStartDate: effectiveStartDate,
          onRangeChanged: (next, from, to) => setState(() {
            _range = next;
            _customFrom = from;
            _customTo = to;
          }),
        ),
        const SizedBox(height: T.s3),
        // 2. Unified Portfolio Performance card (synced with trend range + persisted start date)
        TerminalCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          margin: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '组合绩效',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: palette.text1,
                    ),
                  ),
                  const SizedBox(width: 4),
                  InkWell(
                    borderRadius: BorderRadius.circular(T.rPill),
                    onTap: () => _showPerformanceMethodDialog(
                      context,
                      rfRate: rfRate,
                      effectiveStartDate: effectiveStartDate,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.info_outline,
                        size: 14,
                        color: palette.text3,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      perf.days > 0 ? '$rangeLabel · ${perf.days}天' : rangeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: palette.mono(size: 11, color: palette.text3),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(T.rPill),
                    onTap: () => _openSettings(
                      context,
                      startDate: effectiveStartDate,
                      rfRate: rfRate,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: effectiveStartDate != null
                            ? palette.accent.withValues(alpha: 0.14)
                            : palette.surface2,
                        borderRadius: BorderRadius.circular(T.rPill),
                        border: Border.all(
                          color: effectiveStartDate != null
                              ? palette.accent.withValues(alpha: 0.45)
                              : palette.borderSoft,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.tune,
                            size: 12,
                            color: effectiveStartDate != null
                                ? palette.accent
                                : palette.text2,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '口径设置',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: effectiveStartDate != null
                                  ? palette.accent
                                  : palette.text2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (effectiveStartDate != null) ...[
                const SizedBox(height: T.s2),
                InkWell(
                  borderRadius: BorderRadius.circular(T.rInput),
                  onTap: () => _openSettings(
                    context,
                    startDate: effectiveStartDate,
                    rfRate: rfRate,
                  ),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: palette.accent.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(T.rInput),
                      border: Border.all(
                        color: palette.accent.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.event_available_outlined,
                          size: 13,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '统计起始日 $effectiveStartDate（更早数据已排除）',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: palette.label(
                              size: 11,
                              color: palette.text2,
                            ),
                          ),
                        ),
                        Text(
                          '修改',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: palette.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: T.s3),
              Row(
                children: [
                  Expanded(
                    child: _PerfBox(
                      label: '时间加权收益 (TWR)',
                      value: fmtPct(perf.twr),
                      sub: '剔除充提与对账干扰',
                      color: perf.twr == null
                          ? palette.text2
                          : palette.changeColor(perf.twr!),
                    ),
                  ),
                  const SizedBox(width: T.s2),
                  Expanded(
                    child: _PerfBox(
                      label: '资金加权年化 (XIRR)',
                      value: fmtPct(perf.xirr),
                      sub: shortWindow ? '不足30天暂不年化' : '计入资金进出时点',
                      color: perf.xirr == null
                          ? palette.text2
                          : palette.changeColor(perf.xirr!),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: T.s2),
              Row(
                children: [
                  Expanded(
                    child: _PerfBox(
                      label: '最大回撤',
                      value: fmtPct(perf.maxDrawdown, signed: false),
                      sub: _drawdownSub(perf),
                      color: perf.maxDrawdown == null
                          ? palette.text2
                          : palette.down,
                    ),
                  ),
                  const SizedBox(width: T.s2),
                  Expanded(
                    child: _PerfBox(
                      label: '夏普比率',
                      value: hidden
                          ? '****'
                          : (perf.sharpeRatio?.toStringAsFixed(2) ?? '--'),
                      sub: shortWindow
                          ? '不足30天暂不年化'
                          : perf.annualizedVolatility == null
                          ? '样本不足'
                          : '波动 ${Formats.pct(perf.annualizedVolatility!)} · 无风险 ${Formats.pct(rfRate)}',
                      color: palette.text1,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: T.s3),
        // 3. Inline Earnings Calendar (month/year heatmap + tap date for daily breakdown)
        const EarningsCalendarCard(),
        const SizedBox(height: T.s3),
        // 4. Side-by-side attribution entry cards: 分类收益 | 标的收益
        Row(
          children: [
            Expanded(
              child: _AttributionEntryCard(
                icon: Icons.pie_chart_outline,
                title: '分类收益',
                subtitle: '按资产大类归因',
                onTap: () => context.push('/category-earnings'),
              ),
            ),
            const SizedBox(width: T.s2),
            Expanded(
              child: _AttributionEntryCard(
                icon: Icons.leaderboard_outlined,
                title: '标的收益',
                subtitle: '单标的红黑排行',
                onTap: () => context.push('/product-earnings'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _drawdownSub(PerformanceSummary p) {
    if (p.maxDrawdownStart == null || p.maxDrawdownEnd == null) {
      return '暂无回撤区间';
    }
    final start = p.maxDrawdownStart!.length >= 10
        ? p.maxDrawdownStart!.substring(5)
        : p.maxDrawdownStart!;
    final end = p.maxDrawdownEnd!.length >= 10
        ? p.maxDrawdownEnd!.substring(5)
        : p.maxDrawdownEnd!;
    final rec = p.recoveryDays == null ? '未修复' : '${p.recoveryDays}天修复';
    return '$start→$end · $rec';
  }
}

class _PerformanceSettingsDialog extends ConsumerStatefulWidget {
  const _PerformanceSettingsDialog({
    required this.currentStartDate,
    required this.currentRiskFreeRate,
  });

  final String? currentStartDate;
  final double currentRiskFreeRate;

  @override
  ConsumerState<_PerformanceSettingsDialog> createState() =>
      _PerformanceSettingsDialogState();
}

class _PerformanceSettingsDialogState
    extends ConsumerState<_PerformanceSettingsDialog> {
  late String? _startDate = widget.currentStartDate;
  late final TextEditingController _rfCtrl = TextEditingController(
    text: Formats.plainNum(widget.currentRiskFreeRate * 100, decimals: 4),
  );
  String? _rfError;
  bool _saving = false;

  @override
  void dispose() {
    _rfCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickStartDate() async {
    final now = DateTime.now();
    final initial =
        (_startDate != null ? DateTime.tryParse(_startDate!) : null) ??
        DateTime(now.year, 1, 1);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(now) ? now : initial,
      firstDate: DateTime(2000),
      lastDate: now,
      helpText: '选择有效统计起始日',
    );
    if (picked == null || !mounted) return;
    setState(() => _startDate = Formats.date(picked));
  }

  Future<void> _save() async {
    final pct = double.tryParse(_rfCtrl.text.trim());
    if (pct == null || !pct.isFinite || pct < -5 || pct > 100) {
      setState(() => _rfError = '请输入 -5 到 100 之间的年利率');
      return;
    }
    setState(() {
      _saving = true;
      _rfError = null;
    });
    try {
      final dao = ref.read(daoProvider);
      await dao.setSetting(performanceStartDateSettingKey, _startDate ?? '');
      await dao.setSetting(riskFreeRateSettingKey, '${pct / 100}');
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _rfError = '保存失败，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final thisYearStart = '${DateTime.now().year}-01-01';
    return ModernDialog(
      icon: Icons.tune,
      iconColor: p.accent,
      title: '绩效口径设置',
      subtitle: '屏蔽早年不完整账本，并调整夏普比率无风险利率',
      closeDisabled: _saving,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DialogSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '有效统计起始日（可选）',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.text2,
                  ),
                ),
                const SizedBox(height: T.s2),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _startDate ?? '未限制（统计全部历史快照）',
                        style: p.mono(
                          size: 13.5,
                          weight: FontWeight.w600,
                          color: _startDate != null ? p.text1 : p.text3,
                        ),
                      ),
                    ),
                    if (_startDate != null)
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => setState(() => _startDate = null),
                        child: const Text('清空'),
                      ),
                  ],
                ),
                const SizedBox(height: T.s2),
                Wrap(
                  spacing: T.s2,
                  runSpacing: T.s1,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _startDate = thisYearStart),
                      icon: const Icon(Icons.today_outlined, size: 15),
                      label: Text('今年初 ($thisYearStart)'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _pickStartDate,
                      icon: const Icon(Icons.calendar_month_outlined, size: 15),
                      label: const Text('自选日期…'),
                    ),
                  ],
                ),
                const SizedBox(height: T.s2),
                Text(
                  '设定后，净值趋势图与组合绩效（含「全部」区间）都会自动过滤该日期之前的快照，跨年仍持续生效。',
                  style: p.label(size: 11, color: p.text3),
                ),
              ],
            ),
          ),
          const SizedBox(height: T.s3),
          DialogSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '夏普比率无风险年利率',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.text2,
                  ),
                ),
                const SizedBox(height: T.s2),
                TextField(
                  controller: _rfCtrl,
                  enabled: !_saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: InputDecoration(
                    labelText: '年利率（%）',
                    suffixText: '%',
                    errorText: _rfError,
                    helperText: '默认 1.0%，可参考国债或货币基金年化收益',
                  ),
                  onSubmitted: (_) {
                    if (!_saving) _save();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    );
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: palette.surface2.withValues(alpha: 0.55),
        border: Border.all(color: palette.borderSoft),
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: palette.label(size: 11, color: palette.text3),
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: palette.mono(
                size: 18,
                weight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: palette.mono(size: 10, color: palette.text3),
          ),
        ],
      ),
    );
  }
}

class _AttributionEntryCard extends StatelessWidget {
  const _AttributionEntryCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TerminalCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
      onTap: onTap,
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: p.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(T.rInput),
            ),
            child: Icon(icon, size: 18, color: p.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: p.text1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: p.label(size: 11, color: p.text3),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, size: 17, color: p.text3),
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
          if (h.archived || h.quantity <= 0) continue;
          final rate = valueRateOfOrNull(h, rates);
          if (rate == null) continue;
          val += nativeHoldingValueOf(h) * rate;
        }
        final pct = val / totalAssets;
        if (pct > topPct) {
          topPct = pct;
          topName = first.name;
        }
      }
    }

    // 2. Max target allocation deviation (shared 0–100 unit formula).
    final worstDev = summary == null
        ? null
        : maxAllocationDeviation(
            categoryValues: {
              for (final b in summary.categoryBreakdown)
                b.category: b.marketValue,
            },
            totalAssets: totalAssets,
            plan: plan,
          );
    final maxDevPp = worstDev?.devPp ?? 0;
    final maxDevCat = worstDev?.category.label ?? '未设目标';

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

    final scoreColor = score >= 80 ? palette.down : palette.warning;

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
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scoreColor.withValues(alpha: 0.14),
                      border: Border.all(
                        color: scoreColor.withValues(alpha: 0.42),
                      ),
                      borderRadius: BorderRadius.circular(T.rPill),
                    ),
                    child: Text(
                      '$score 分 · ${score >= 80 ? '良好' : '建议关注'}',
                      style: palette.mono(
                        size: 11,
                        weight: FontWeight.w600,
                        color: scoreColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: T.s3),
              _HealthItem(
                title: '单一标的集中度（$topName）',
                trailing:
                    '${Formats.pct(topPct)} · ${topPct > 0.25 ? '偏高 (>25%)' : '健康'}',
                ratio: (topPct / 0.40).clamp(0.0, 1.0),
                warn: topPct > 0.25,
              ),
              const SizedBox(height: T.s3),
              InkWell(
                borderRadius: BorderRadius.circular(T.rInput),
                onTap: summary == null
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            TargetAllocationDialog(summary: summary),
                      ),
                child: _HealthItem(
                  title: '品类目标占比最大偏离（$maxDevCat）',
                  trailing: worstDev == null
                      ? '未设目标占比 · 去设置 ›'
                      : '${maxDevPp >= 0 ? '+' : ''}$maxDevPp pp · 调占比 ›',
                  ratio: (maxDevPp.abs() / 15.0).clamp(0.0, 1.0),
                  warn: maxDevPp.abs() >= 5,
                ),
              ),
              const SizedBox(height: T.s3),
              _HealthItem(
                title: '资产负债率（总负债 / 总资产）',
                trailing:
                    '${Formats.pct(debtRatio)} · ${debtRatio > 0.30 ? '偏高' : '健康'}',
                ratio: (debtRatio / 0.50).clamp(0.0, 1.0),
                warn: debtRatio > 0.30,
              ),
              const SizedBox(height: T.s3),
              _HealthItem(
                title: '高流动性现金与活期缓冲',
                trailing:
                    '${Formats.pct(cashRatio)} · ${cashRatio >= 0.10 ? '充裕' : '偏紧'}',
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
                style: TextStyle(fontSize: 12.5, color: palette.text1),
              ),
            ),
            const SizedBox(width: T.s2),
            Text(
              trailing,
              style: palette.mono(size: 11, color: barColor),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(T.rPill),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 6,
            backgroundColor: palette.surface2,
            color: barColor,
          ),
        ),
      ],
    );
  }
}
