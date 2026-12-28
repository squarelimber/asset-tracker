import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/formats.dart';
import '../tokens.dart';
import 'modern_dialog.dart';

/// Opens the unified performance-scope and risk-free-rate dialog (shared by
/// ReviewPage and SettingsPage).
Future<void> showPerformanceSettingsDialog(
  BuildContext context, {
  required String? currentStartDate,
  required double currentRiskFreeRate,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => PerformanceSettingsDialog(
      currentStartDate: currentStartDate,
      currentRiskFreeRate: currentRiskFreeRate,
    ),
  );
}

class PerformanceSettingsDialog extends ConsumerStatefulWidget {
  const PerformanceSettingsDialog({
    super.key,
    required this.currentStartDate,
    required this.currentRiskFreeRate,
  });

  final String? currentStartDate;
  final double currentRiskFreeRate;

  @override
  ConsumerState<PerformanceSettingsDialog> createState() =>
      _PerformanceSettingsDialogState();
}

class _PerformanceSettingsDialogState
    extends ConsumerState<PerformanceSettingsDialog> {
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
      title: '复盘口径设置',
      subtitle: '统一控制净值趋势与组合绩效的有效起始日，并调整无风险利率',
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
                  '设定后，复盘页的「净值趋势」与「组合绩效」（含「全部」及各预设区间）都会自动过滤该日期之前的快照，并自动隐藏冗余的长周期选项，跨年仍持续生效；设置页同步联动。',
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
