import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../domain/portfolio_calculator.dart';
import '../../../domain/target_allocation.dart';
import '../../tokens.dart';

/// Edit the same allocation plan displayed in the overview card.
class TargetAllocationDialog extends ConsumerStatefulWidget {
  const TargetAllocationDialog({super.key, required this.summary});

  final PortfolioSummary summary;

  @override
  ConsumerState<TargetAllocationDialog> createState() =>
      _TargetAllocationDialogState();
}

class _TargetAllocationDialogState
    extends ConsumerState<TargetAllocationDialog> {
  final _controllers = <AssetCategory, TextEditingController>{};
  final _original = <AssetCategory, double>{};
  final _initialText = <AssetCategory, String>{};
  bool _loading = true;
  bool _saving = false;
  bool _defaultPlan = false;
  String? _loadedRaw;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(daoProvider).getSetting(targetAllocationKey);
      final plan = parseTargetAllocation(raw);
      if (!mounted) return;
      for (final category in AssetCategory.values) {
        _original[category] = plan[category] ?? 0;
        _initialText[category] = _format(plan[category] ?? 0);
        _controllers[category] = TextEditingController(
          text: _initialText[category],
        );
      }
      setState(() {
        _loadedRaw = raw;
        _defaultPlan = raw == null || raw.isEmpty;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '无法读取目标配置，请关闭后重试';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _format(double value) => value.toStringAsFixed(2);

  double? _value(AssetCategory category) {
    final input = _controllers[category]!.text.trim();
    if (!RegExp(r'^(?:\d{1,3}(?:\.\d{0,8})?|\.\d{1,8})$').hasMatch(input)) {
      return null;
    }
    final value = double.tryParse(input);
    if (value == null || !value.isFinite || value < 0 || value > 100) {
      return null;
    }
    return input == _initialText[category] ? _original[category] : value;
  }

  @override
  Widget build(BuildContext context) {
    final values = <AssetCategory, double?>{
      if (!_loading && _controllers.isNotEmpty)
        for (final category in AssetCategory.values) category: _value(category),
    };
    final valid =
        values.length == AssetCategory.values.length &&
        values.values.every((value) => value != null);
    final dirty =
        values.isNotEmpty &&
        values.entries.any(
          (entry) =>
              entry.value == null ||
              (entry.value! - _original[entry.key]!).abs() > 1e-9,
        );
    final total = values.values.fold<double>(
      0,
      (sum, value) => sum + (value ?? 0),
    );
    final canSave = valid && total <= 100.000000001 && !_saving;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      actionsPadding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      title: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: context.palette.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(T.rInput),
            ),
            child: Icon(Icons.tune_rounded, color: context.palette.accent, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '资产品类目标占比',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 1),
                Text(
                  '设定各类资产目标占比，用于总览偏离提醒与健康度评估',
                  style: context.palette.label(size: 11),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _controllers.isEmpty
            ? Text(_error ?? '加载失败')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _planSummary(total: total, valid: valid, dirty: dirty),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_defaultPlan)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text(
                                '当前为默认参考配置，请按自己的计划调整。',
                                style: context.palette.label(color: context.palette.accent),
                              ),
                            ),
                          for (final category in AssetCategory.values)
                            _categoryRow(category, values[category]),
                          Padding(
                            padding: const EdgeInsets.only(top: 4, bottom: 8),
                            child: Text(
                              '实际占比按总资产计算，不包含负债。目标仅保存在本机，可通过备份转移，不随设备同步。',
                              style: context.palette.label(color: context.palette.text3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_error!, style: context.palette.label(color: context.palette.warning)),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: !canSave
              ? null
              : () async {
                  setState(() {
                    _saving = true;
                    _error = null;
                  });
                  try {
                    final dao = ref.read(daoProvider);
                    await dao.transaction(() async {
                      // A restore or another local edit must not be silently
                      // overwritten by a dialog that was already open.
                      final current = await dao.getSetting(targetAllocationKey);
                      if (current != _loadedRaw) throw const _PlanChanged();
                      await saveExactTargetAllocation(dao, {
                        for (final entry in values.entries)
                          entry.key: entry.value!,
                      });
                    });
                    ref.invalidate(targetAllocationProvider);
                    if (context.mounted) Navigator.pop(context);
                  } on _PlanChanged {
                    if (mounted) {
                      setState(() {
                        _saving = false;
                        _error = '目标配置已被其他操作更改，请关闭后重新打开';
                      });
                    }
                  } catch (_) {
                    if (mounted) {
                      setState(() {
                        _saving = false;
                        _error = '保存失败，请重试';
                      });
                    }
                  }
                },
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    );
  }

  Widget _planSummary({
    required double total,
    required bool valid,
    required bool dirty,
  }) {
    final overLimit = total > 100.000000001;
    final color = valid && !overLimit ? context.palette.accent : context.palette.warning;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.palette.surface2,
        border: Border.all(color: context.palette.borderSoft),
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('目标合计', style: context.palette.label(size: 11))),
              Text(
                valid ? '${_format(total)}%' : '--',
                style: context.palette.mono(size: 14, weight: FontWeight.w600, color: color),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (total / 100).clamp(0.0, 1.0),
              minHeight: 5,
              backgroundColor: context.palette.border,
              valueColor: AlwaysStoppedAnimation(color),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            !valid
                ? '请输入 0–100 之间的数字，最多八位小数'
                : overLimit
                ? '合计 ${_format(total)}% · 目标总和不能超过 100%'
                : '合计 ${_format(total)}% · 剩余可分配 ${_format((100 - total).clamp(0.0, 100.0))}%',
            style: context.palette.label(
              size: 11,
              color: valid && !overLimit ? context.palette.text2 : context.palette.warning,
            ),
          ),
          if (dirty) ...[
            const SizedBox(height: 3),
            Text('修改尚未保存', style: context.palette.label(size: 11, color: context.palette.warning)),
          ],
        ],
      ),
    );
  }

  Widget _categoryRow(AssetCategory category, double? target) {
    final total = widget.summary.totalAssets;
    final matches = widget.summary.categoryBreakdown.where(
      (item) => item.category == category,
    );
    final amount = matches.isEmpty ? 0.0 : matches.first.marketValue;
    final actual = total > 0 ? amount / total * 100 : null;
    final deviation = actual != null && target != null ? actual - target : null;
    final signed = deviation == null
        ? '--'
        : '${deviation >= 0 ? '+' : ''}${_format(deviation)} pp';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
      decoration: BoxDecoration(
        color: context.palette.surface2.withValues(alpha: 0.60),
        border: Border.all(color: context.palette.borderSoft),
        borderRadius: BorderRadius.circular(T.rInput),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: category.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(category.icon, color: context.palette.dataColor(category.color), size: 14),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  category.label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text('目标', style: context.palette.label(size: 11)),
              const SizedBox(width: 6),
              SizedBox(
                width: 76,
                child: Semantics(
                  label: '${category.label}目标占比',
                  child: TextField(
                    key: ValueKey('target-${category.storageName}'),
                    controller: _controllers[category],
                    enabled: !_saving,
                    textAlign: TextAlign.right,
                    style: context.palette.mono(size: 12),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      suffixText: '%',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 7,
                      ),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              Text(
                '当前 ${actual == null ? '--' : '${_format(actual)}%'}',
                style: context.palette.label(size: 11),
              ),
              Text('偏离 $signed', style: context.palette.label(size: 11, color: context.palette.text3)),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              inactiveTrackColor: context.palette.border,
            ),
            child: Slider(
              value: (target ?? 0).clamp(0.0, 100.0),
              min: 0,
              max: 100,
              activeColor: context.palette.dataColor(category.color),
              semanticFormatterCallback: (value) =>
                  '${category.label}目标 ${_format(value)}%',
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _controllers[category]!.text = _format(value);
                    }),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanChanged implements Exception {
  const _PlanChanged();
}
