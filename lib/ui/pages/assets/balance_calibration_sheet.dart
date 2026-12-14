import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../data/database.dart';
import '../../../domain/transaction_service.dart';
import '../../tokens.dart';

/// Opens the Solution A batch balance calibration bottom sheet ("对账模式").
///
/// Returns `true` if at least one holding balance was calibrated.
Future<bool?> showBalanceCalibrationSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _BalanceCalibrationSheet(),
  );
}

class _BalanceCalibrationSheet extends ConsumerStatefulWidget {
  const _BalanceCalibrationSheet();

  @override
  ConsumerState<_BalanceCalibrationSheet> createState() =>
      _BalanceCalibrationSheetState();
}

class _BalanceCalibrationSheetState
    extends ConsumerState<_BalanceCalibrationSheet> {
  final Map<int, TextEditingController> _controllers = {};

  /// Per-transaction attribution override for the current calibration pass:
  /// `true` = 日常收支 (adjusts principal, zero investment P/L),
  /// `false` = 结息/收益 (keeps principal fixed, delta counts as yield).
  final Map<int, bool> _operatingOverride = {};
  bool _submitting = false;

  /// Smart per-transaction default based on asset type and movement direction:
  /// - Liabilities always reconcile debt balance only (no investment P/L).
  /// - Any balance decrease on cash/deposit/MMF defaults to 日常收支 so
  ///   spending or transfers never create fake investment losses.
  /// - Balance increases on liquid wealth / bank deposit default to 结息/收益;
  ///   plain cash increases default to 日常收支 (e.g. income/salary).
  static bool _autoOperatingFor(HoldingRow h, double delta) {
    final type = AssetType.fromStorage(h.assetType);
    if (type == AssetType.liability) return true;
    if (delta < 0) return true;
    return type == AssetType.cash;
  }

  bool _effectiveOperating(HoldingRow h, double delta) =>
      _operatingOverride[h.id] ?? _autoOperatingFor(h, delta);

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  final Map<int, String> _initialText = {};

  TextEditingController _controllerFor(HoldingRow h) =>
      _controllers.putIfAbsent(h.id, () {
        final text = _formatEditable(h.quantity);
        _initialText[h.id] = text;
        return TextEditingController(text: text);
      });

  static String _formatEditable(double v) =>
      v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  bool _isUntouched(HoldingRow h) {
    final controller = _controllers[h.id];
    if (controller == null) return true;
    return controller.text.trim() == _initialText[h.id];
  }

  double _previewNetDelta(List<HoldingRow> items, Map<String, double> rates) {
    var total = 0.0;
    for (final h in items) {
      if (_isUntouched(h)) continue;
      final raw = _controllers[h.id]!.text.trim();
      final parsed = double.tryParse(raw);
      if (parsed == null || !parsed.isFinite || parsed < 0) continue;
      final d = parsed - h.quantity;
      if (d.abs() < 1e-6) continue;
      final type = AssetType.fromStorage(h.assetType);
      final rate = h.currency.toUpperCase() == 'CNY'
          ? 1.0
          : (rates[h.currency.toUpperCase()] ?? 1.0);
      total += (type == AssetType.liability ? -d : d) * rate;
    }
    return total;
  }

  Future<void> _submit(
    List<HoldingRow> items,
    Map<int, AccountRow> accountMap,
  ) async {
    if (_submitting) return;
    final inputs = <BalanceCalibrationInput>[];
    for (final h in items) {
      // Unbuilt off-screen rows and untouched prefills (including >2-decimal
      // holdings rounded only for display) must not fail validation or trigger
      // unintended rounding calibrations.
      if (_isUntouched(h)) continue;
      final raw = _controllers[h.id]!.text.trim();
      final parsed = double.tryParse(raw);
      if (parsed == null || !parsed.isFinite || parsed < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('「${h.name}」的余额格式无效，请填写非负数字')),
        );
        return;
      }
      final delta = parsed - h.quantity;
      if (delta.abs() < 1e-6) continue;
      final isLiability = AssetType.fromStorage(h.assetType) == AssetType.liability;
      final operating = _effectiveOperating(h, delta);
      inputs.add(
        BalanceCalibrationInput(
          holdingId: h.id,
          newBalance: parsed,
          isOperating: isLiability ? true : operating,
          note: isLiability
              ? '负债余额校准'
              : (operating ? '余额校准（日常收支）' : '余额校准（结息/收益）'),
        ),
      );
    }

    if (inputs.isEmpty) {
      Navigator.of(context).pop(false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未检测到余额变动')),
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      final res = await ref
          .read(transactionServiceProvider)
          .calibrateBalances(inputs);
      if (!mounted) return;
      if (!res.ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.message ?? '余额校准失败')),
        );
        return;
      }
      ref.invalidate(historySyncProvider);
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已完成 ${res.calibratedCount} 项余额校准（可在交易流水随时撤销）'),
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final holdings =
        ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final accounts =
        ref.watch(accountsProvider).valueOrNull ?? const <AccountRow>[];
    final rates =
        ref.watch(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    final accountMap = {for (final a in accounts) a.id: a};

    final calibratable = holdings.where((h) {
      if (h.archived) return false;
      final type = AssetType.fromStorage(h.assetType);
      return type.isAmountBased || type == AssetType.liability;
    }).toList();

    final netDelta = _previewNetDelta(calibratable, rates);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s3, T.s2),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '批量余额校准（对账模式）',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: palette.text1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '直接填入最新实际余额，未变动项自动跳过',
                          style: palette.label(size: 11, color: palette.text3),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.borderSoft),
            if (calibratable.isEmpty)
              Padding(
                padding: const EdgeInsets.all(T.s5),
                child: Text(
                  '暂无可校准的现金、存款、活期理财或负债持仓',
                  style: TextStyle(color: palette.text3),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: T.s4,
                    vertical: T.s2,
                  ),
                  itemCount: calibratable.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: palette.borderSoft),
                  itemBuilder: (context, index) {
                    final h = calibratable[index];
                    final type = AssetType.fromStorage(h.assetType);
                    final isLiability = type == AssetType.liability;
                    final controller = _controllerFor(h);
                    final untouched = _isUntouched(h);
                    final parsed = untouched
                        ? h.quantity
                        : double.tryParse(controller.text.trim());
                    final delta = (untouched || parsed == null)
                        ? 0.0
                        : parsed - h.quantity;
                    final changed =
                        !untouched && parsed != null && delta.abs() >= 1e-6;
                    final operating = _effectiveOperating(h, delta);
                    final signedNet = isLiability ? -delta : delta;
                    final hint = isLiability
                        ? '负债校准：仅更新欠款，不影响投资收益'
                        : !changed
                        ? '填写最新余额后自动识别收支或收益，也可按笔切换'
                        : (operating
                              ? '日常收支：同步调本金，不计入投资盈亏'
                              : '结息/收益：本金不变，差额计入投资收益');
                    final accName = accountMap[h.accountId]?.name;

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: T.s3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      accName == null
                                          ? h.name
                                          : '${h.name} · $accName',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: palette.text1,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '当前 ${Formats.money(h.quantity, h.currency)}',
                                      style: palette.mono(
                                        size: 11,
                                        color: palette.text3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: T.s2),
                              SizedBox(
                                width: 120,
                                child: TextField(
                                  controller: controller,
                                  enabled: !_submitting,
                                  textAlign: TextAlign.right,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  style: palette.mono(
                                    size: 13,
                                    color: palette.text1,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 8,
                                    ),
                                    suffixText: h.currency == 'CNY'
                                        ? null
                                        : ' ${h.currency}',
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  hint,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: palette.label(
                                    size: 11,
                                    color: palette.text3,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                changed
                                    ? '${delta >= 0 ? '+' : ''}${Formats.amount(delta)}'
                                    : '无变动',
                                style: palette.mono(
                                  size: 11,
                                  color: changed
                                      ? palette.changeColor(signedNet)
                                      : palette.text3,
                                ),
                              ),
                            ],
                          ),
                          if (changed && !isLiability) ...[
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                _CalibrationModeChip(
                                  label: '日常收支',
                                  selected: operating,
                                  onTap: () => setState(
                                    () => _operatingOverride[h.id] = true,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                _CalibrationModeChip(
                                  label: '结息/收益',
                                  selected: !operating,
                                  onTap: () => setState(
                                    () => _operatingOverride[h.id] = false,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            Divider(height: 1, color: palette.borderSoft),
            Container(
              color: palette.bg,
              padding: const EdgeInsets.symmetric(
                horizontal: T.s4,
                vertical: T.s3,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '预计净资产变动 (CNY)',
                          style: palette.label(size: 11, color: palette.text3),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${netDelta >= 0 ? '+' : ''}${Formats.amount(netDelta)}',
                          style: palette.mono(
                            size: 14,
                            weight: FontWeight.w700,
                            color: netDelta.abs() < 1e-6
                                ? palette.text2
                                : palette.changeColor(netDelta),
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: T.s2),
                  FilledButton(
                    onPressed: _submitting || calibratable.isEmpty
                        ? null
                        : () => _submit(calibratable, accountMap),
                    child: Text(_submitting ? '校准中…' : '确认校准'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CalibrationModeChip extends StatelessWidget {
  const _CalibrationModeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(T.rInput),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? palette.accent.withValues(alpha: 0.16) : palette.bg,
          borderRadius: BorderRadius.circular(T.rInput),
          border: Border.all(
            color: selected ? palette.accent : palette.borderSoft,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? palette.accent : palette.text3,
          ),
        ),
      ),
    );
  }
}
