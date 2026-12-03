import 'package:flutter/material.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../tokens.dart';

/// Charts use only the frozen local snapshot that accompanied this report.
class ReportCharts extends StatelessWidget {
  const ReportCharts({super.key, required this.metrics, required this.facts});
  final List metrics;
  final List facts;

  // Previous conversations store contributions in this local fact format.
  static final _contribution = RegExp(r'^对区间收益贡献 ([+-]?\d+(?:\.\d+)?) 个百分点$');

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final categories = [
      for (final m in metrics)
        if (m['weight'] is num && m['weight'] > 0)
          (
            category: AssetCategory.fromStorageOrNull(m['id']),
            id: m['id'] as String,
            weight: (m['weight'] as num).toDouble(),
          ),
    ]..sort((a, b) => b.weight.compareTo(a.weight));
    final contributions = <({String label, double value})>[];
    for (final fact in facts) {
      final points = fact['contributionPercentagePoints'];
      final value = points is num
          ? points.toDouble()
          : double.tryParse(_contribution.firstMatch(fact['value'].toString())?[1] ?? '');
      if (value != null && value.isFinite && value != 0) {
        contributions.add((label: fact['label'] as String, value: value));
      }
    }
    contributions.sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    if (categories.isEmpty && contributions.isEmpty) {
      return const SizedBox.shrink();
    }
    final heading = Theme.of(
      context,
    ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);
    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (categories.isNotEmpty) ...[
            Text('资产配置', style: heading),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Row(
                children: [
                  for (final item in categories)
                    Expanded(
                      flex: (item.weight * 100).round().clamp(1, 10000),
                      child: Container(
                        height: 12,
                        color: item.category?.color ?? palette.accent,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                for (final item in categories)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: item.category?.color ?? palette.accent,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${item.category?.label ?? item.id}  ${Formats.smartNum(item.weight)}%',
                      ),
                    ],
                  ),
              ],
            ),
          ],
          if (contributions.isNotEmpty) ...[
            if (categories.isNotEmpty) const Divider(height: 28),
            Text('主要收益贡献', style: heading),
            Text(
              '按影响大小排序 · 单位为百分点',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            for (final item in contributions.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: Text(
                        item.label.trim(),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 5,
                      child: Row(
                        children: [
                          for (final negative in [true, false]) ...[
                            if (!negative)
                              Container(
                                width: 1,
                                height: 16,
                                color: palette.border,
                              ),
                            Expanded(
                              child: Align(
                                alignment: negative
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: negative == (item.value < 0)
                                      ? item.value.abs() /
                                            contributions.first.value.abs()
                                      : 0,
                                  child: Container(
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: palette.changeColor(item.value),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 54,
                      child: Text(
                        '${item.value > 0 ? '+' : ''}${item.value.toStringAsFixed(2)}',
                        textAlign: TextAlign.end,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
