import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../domain/rebalance_calculator.dart';
import '../../domain/target_allocation.dart';
import '../pages/portfolio/portfolio_page.dart' show summaryProvider;
import '../pages/portfolio/target_allocation_dialog.dart';
import '../tokens.dart';

/// Opens a lightweight rebalance simulator sheet based on the user's current
/// asset allocation and saved target allocation percentages.
Future<void> showRebalanceCalculatorSheet(
  BuildContext context,
  WidgetRef ref,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _RebalanceCalculatorSheet(),
  );
}

class _RebalanceCalculatorSheet extends ConsumerStatefulWidget {
  const _RebalanceCalculatorSheet();

  @override
  ConsumerState<_RebalanceCalculatorSheet> createState() =>
      _RebalanceCalculatorSheetState();
}

class _RebalanceCalculatorSheetState
    extends ConsumerState<_RebalanceCalculatorSheet> {
  bool _buyOnly = true;
  final _amountCtrl = TextEditingController(text: '10000');

  @override
  void dispose() {
    _amountCtrl.dispose();
    super.dispose();
  }

  double get _contribution {
    final parsed = double.tryParse(_amountCtrl.text.trim());
    if (parsed == null || !parsed.isFinite || parsed < 0) return 0.0;
    return parsed;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hidden = ref.watch(hideAmountsProvider);
    final summaryAsync = ref.watch(summaryProvider);
    final summary = summaryAsync.valueOrNull;
    final loadingSummary = summaryAsync.isLoading && !summaryAsync.hasValue;
    final planTargets =
        ref.watch(targetAllocationProvider).valueOrNull ??
        const <AssetCategory, double>{};
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    final hasTargets = planTargets.values.any((v) => v > 0);
    final currentByCategory = <AssetCategory, double>{
      for (final b in summary?.categoryBreakdown ?? const [])
        b.category: b.marketValue,
    };
    final plan = (hasTargets && !loadingSummary)
        ? computeRebalancePlan(
            currentByCategory: currentByCategory,
            targetPctByCategory: planTargets,
            newContribution: _buyOnly ? _contribution : 0.0,
            buyOnly: _buyOnly,
          )
        : null;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '品类调仓试算',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: p.text1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '根据当前持仓与目标占比，计算各品类建议买卖金额',
                          style: p.label(size: 11, color: p.text3),
                        ),
                      ],
                    ),
                  ),
                  if (summary != null)
                    TextButton(
                      onPressed: () async {
                        await showDialog<void>(
                          context: context,
                          builder: (_) =>
                              TargetAllocationDialog(summary: summary),
                        );
                      },
                      child: const Text('调目标占比'),
                    ),
                ],
              ),
              const SizedBox(height: T.s3),
              if (loadingSummary)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: T.s5),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (!hasTargets) ...[
                Container(
                  padding: const EdgeInsets.all(T.s4),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(T.rCard),
                    border: Border.all(color: p.borderSoft),
                  ),
                  child: Column(
                    children: [
                      Text(
                        '尚未设置资产品类目标占比',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: p.text1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '先为权益、固收、现金、黄金等品类设定目标比例，即可试算新增资金投放与再平衡方案。',
                        textAlign: TextAlign.center,
                        style: p.label(size: 12, color: p.text3),
                      ),
                      if (summary != null) ...[
                        const SizedBox(height: T.s3),
                        FilledButton.tonalIcon(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) =>
                                TargetAllocationDialog(summary: summary),
                          ),
                          icon: const Icon(Icons.pie_chart_outline, size: 17),
                          label: const Text('去设置品类目标占比'),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else if (plan != null) ...[
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment<bool>(
                      value: true,
                      label: Text('新增投入（只买不卖）'),
                    ),
                    ButtonSegment<bool>(
                      value: false,
                      label: Text('存量再平衡'),
                    ),
                  ],
                  selected: {_buyOnly},
                  onSelectionChanged: (s) => setState(() => _buyOnly = s.first),
                ),
                if (_buyOnly) ...[
                  const SizedBox(height: T.s3),
                  TextField(
                    controller: _amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: '计划新增投入金额 (CNY)',
                      prefixText: '¥ ',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: T.s2),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final preset in [5000, 10000, 30000, 50000, 100000])
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '¥${Formats.amountCompact(preset.toDouble())}',
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () {
                            _amountCtrl.text = '$preset';
                            setState(() {});
                          },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: T.s3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: T.s3,
                    vertical: T.s2,
                  ),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(T.rInput),
                    border: Border.all(color: p.borderSoft),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _buyOnly
                              ? '试算后总资产 ${hidden ? '****' : Formats.money(plan.postTotal, 'CNY')}'
                              : '当前总资产 ${hidden ? '****' : Formats.money(plan.currentTotal, 'CNY')}',
                          style: p.mono(size: 11.5, color: p.text2),
                        ),
                      ),
                      Text(
                        _buyOnly
                            ? '共投 ${hidden ? '****' : Formats.money(plan.totalBuy, 'CNY')}'
                            : '调仓量 ${hidden ? '****' : Formats.money(plan.totalBuy, 'CNY')}',
                        style: p.mono(
                          size: 11.5,
                          weight: FontWeight.w600,
                          color: p.accent,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: T.s2),
                for (final a in plan.actions) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: p.dataColor(a.category.color),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.category.label,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: p.text1,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                '当前 ${a.currentPct.toStringAsFixed(1)}% → 试算 ${a.afterPct.toStringAsFixed(1)}%（目标 ${a.targetPct.toStringAsFixed(0)}%）',
                                style: p.label(size: 10.5, color: p.text3),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: T.s2),
                        _ActionPill(delta: a.suggestedDelta, hidden: hidden),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: p.borderSoft),
                ],
                const SizedBox(height: T.s2),
                Text(
                  _buyOnly
                      ? '仅向低配品类分配新增资金，不产生卖出摩擦成本；试算结果仅供参考，不会改动账本。'
                      : '按目标比例计算存量再平衡参考金额；试算结果仅供参考，不会改动账本。',
                  style: p.label(size: 11, color: p.text3),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({required this.delta, required this.hidden});

  final double delta;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (delta.abs() < 1) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(T.rInput),
        ),
        child: Text(
          '维持不动',
          style: p.label(size: 11, color: p.text3),
        ),
      );
    }
    final isBuy = delta > 0;
    final color = isBuy ? p.up : p.down;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Text(
        '${isBuy ? '买入' : '卖出'} ${hidden ? '****' : Formats.money(delta.abs(), 'CNY')}',
        style: p.mono(size: 11.5, weight: FontWeight.w600, color: color),
      ),
    );
  }
}
