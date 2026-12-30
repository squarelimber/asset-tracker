import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/nav_history.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/closed_holding.dart';
import '../../../domain/transaction_service.dart';
import '../../../services/market/history_lookup.dart';
import '../../tokens.dart';

/// Opens the batch reconciliation bottom sheet ("对账模式"), supporting both:
/// - Tab 0 (`余额校准`): cash / deposit / liquid wealth / liability balances
/// - Tab 1 (`净值更新`): batch NAV & manual unit-price updates for bank wealth
///   and manually-priced holdings
///
/// Returns `true` if at least one holding balance or NAV was saved.
Future<bool?> showBalanceCalibrationSheet(
  BuildContext context, {
  int initialTab = 0,
  int? accountId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) =>
        _BalanceCalibrationSheet(initialTab: initialTab, accountId: accountId),
  );
}

class _BalanceCalibrationSheet extends ConsumerStatefulWidget {
  const _BalanceCalibrationSheet({this.initialTab = 0, this.accountId});

  final int initialTab;
  final int? accountId;

  @override
  ConsumerState<_BalanceCalibrationSheet> createState() =>
      _BalanceCalibrationSheetState();
}

class _BalanceCalibrationSheetState
    extends ConsumerState<_BalanceCalibrationSheet> {
  late int _tab = widget.initialTab.clamp(0, 1);

  // ── Tab 0: Balance calibration state ───────────────────────────────────────
  final Map<int, TextEditingController> _controllers = {};
  final Map<int, String> _initialText = {};
  final Map<int, bool> _operatingOverride = {};
  bool _submitting = false;

  // ── Tab 1: Batch manual NAV / price update state ───────────────────────────
  final Map<int, TextEditingController> _navControllers = {};
  final Map<int, String> _navInitialText = {};
  late DateTime _navDate = DateUtils.dateOnly(DateTime.now());
  bool _syncLatestForPastDate = true;
  bool _submittingNav = false;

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
    for (final c in _navControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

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

  // ── NAV helpers ────────────────────────────────────────────────────────────

  String _navPrefill(HoldingRow h, DateTime date) {
    final today = DateUtils.dateOnly(DateTime.now());
    if (hasManualNav(h)) {
      final history = HistoryPriceLookup(decodeNavHistory(h.manualNavHistory));
      final recorded = history.priceOnOrBefore(todayKey(date));
      if (recorded != null) return recorded.toString();
      if (date == today && h.latestPrice.isFinite && h.latestPrice > 0) {
        return h.latestPrice.toString();
      }
      return '';
    }
    if (h.latestPrice.isFinite && h.latestPrice > 0) {
      return h.latestPrice.toString();
    }
    return '';
  }

  TextEditingController _navControllerFor(HoldingRow h) =>
      _navControllers.putIfAbsent(h.id, () {
        final text = _navPrefill(h, _navDate);
        _navInitialText[h.id] = text;
        return TextEditingController(text: text);
      });

  bool _isNavUntouched(HoldingRow h) {
    final controller = _navControllers[h.id];
    if (controller == null) return true;
    return controller.text.trim() == _navInitialText[h.id];
  }

  void _changeNavDate(DateTime next, List<HoldingRow> navItems) {
    final today = DateUtils.dateOnly(DateTime.now());
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    setState(() {
      _navDate = next;
      // T+1 yesterday bank wealth NAVs usually represent the latest published
      // quote, so default to syncing latestPrice; older dates default off so
      // historical backfills don't accidentally overwrite today's quote.
      _syncLatestForPastDate = next == yesterday;
      for (final h in navItems) {
        final text = _navPrefill(h, next);
        _navInitialText[h.id] = text;
        final ctrl = _navControllers[h.id];
        if (ctrl != null) {
          ctrl.text = text;
        }
      }
    });
  }

  ({int count, double valueDeltaCny}) _previewNavChanges(
    List<HoldingRow> items,
    Map<String, double> rates,
  ) {
    final today = DateUtils.dateOnly(DateTime.now());
    final updateLatest = _navDate == today || _syncLatestForPastDate;
    var count = 0;
    var deltaCny = 0.0;
    for (final h in items) {
      if (!hasManualNav(h) && !updateLatest) continue;
      if (_isNavUntouched(h)) continue;
      final parsed = double.tryParse(_navControllers[h.id]!.text.trim());
      if (parsed == null || !parsed.isFinite || parsed <= 0) continue;
      count++;
      if (updateLatest && h.latestPrice > 0) {
        final rate = valueRateOf(h, rates);
        deltaCny += (parsed - h.latestPrice) * h.quantity * rate;
      }
    }
    return (count: count, valueDeltaCny: deltaCny);
  }

  Future<void> _submitBalance(
    List<HoldingRow> items,
    Map<int, AccountRow> accountMap,
  ) async {
    if (_submitting) return;
    final inputs = <BalanceCalibrationInput>[];
    for (final h in items) {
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
      final isLiability =
          AssetType.fromStorage(h.assetType) == AssetType.liability;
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
      await ref
          .read(snapshotServiceProvider)
          .ensureTodaySnapshot(force: true)
          .catchError((_) {});
      if (!mounted) return;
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

  Future<void> _submitNav(List<HoldingRow> items) async {
    if (_submittingNav) return;
    final today = DateUtils.dateOnly(DateTime.now());
    final updateLatest = _navDate == today || _syncLatestForPastDate;
    final updates = <({HoldingRow holding, double price})>[];
    for (final h in items) {
      if (!hasManualNav(h) && !updateLatest) continue;
      if (_isNavUntouched(h)) continue;
      final raw = _navControllers[h.id]!.text.trim();
      final parsed = double.tryParse(raw);
      if (parsed == null || !parsed.isFinite || parsed <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('「${h.name}」的净值/单价无效，请填写大于 0 的数字')),
        );
        return;
      }
      updates.add((holding: h, price: parsed));
    }

    if (updates.isEmpty) {
      Navigator.of(context).pop(false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未检测到净值变动')),
      );
      return;
    }

    setState(() => _submittingNav = true);
    try {
      final dao = ref.read(daoProvider);
      var anyLatestPriceUpdated = false;
      await dao.transaction(() async {
        for (final item in updates) {
          if (hasManualNav(item.holding)) {
            await dao.recordManualNav(
              item.holding.id,
              _navDate,
              item.price,
              updateLatestPrice: updateLatest,
            );
            if (updateLatest) anyLatestPriceUpdated = true;
          } else {
            await dao.updateHoldingPrice(
              item.holding.id,
              item.price,
              bumpUpdatedAt: true,
            );
            anyLatestPriceUpdated = true;
          }
        }
      });
      if (anyLatestPriceUpdated) {
        await ref
            .read(snapshotServiceProvider)
            .ensureTodaySnapshot(force: true)
            .catchError((_) {});
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已完成 ${updates.length} 项净值更新')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('净值更新失败，请重试')),
        );
      }
    } finally {
      if (mounted) setState(() => _submittingNav = false);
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

    final scopedAccount = widget.accountId != null
        ? accountMap[widget.accountId!]
        : null;

    final calibratable = holdings.where((h) {
      if (h.archived) return false;
      if (widget.accountId != null && h.accountId != widget.accountId) {
        return false;
      }
      final type = AssetType.fromStorage(h.assetType);
      return type.isAmountBased || type == AssetType.liability;
    }).toList();

    final navItems = holdings
        .where(
          (h) =>
              (widget.accountId == null || h.accountId == widget.accountId) &&
              supportsManualPriceUpdate(h) &&
              !isHoldingClosed(h),
        )
        .toList()
      ..sort((a, b) {
        final ma = hasManualNav(a) ? 0 : 1;
        final mb = hasManualNav(b) ? 0 : 1;
        if (ma != mb) return ma.compareTo(mb);
        return (b.quantity * b.latestPrice).compareTo(a.quantity * a.latestPrice);
      });

    final showTabs = navItems.isNotEmpty || _tab == 1;
    final isNavTab = _tab == 1;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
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
                          scopedAccount != null
                              ? '${scopedAccount.name} · ${isNavTab ? '净值更新' : '余额校准'}'
                              : isNavTab
                              ? '批量净值更新'
                              : '批量余额校准（对账模式）',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: palette.text1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isNavTab
                              ? '一次填写所有手动净值/报价产品，未修改项自动跳过'
                              : '直接填入最新实际余额，未变动项自动跳过',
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
            if (showTabs)
              Padding(
                padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s2),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      const ButtonSegment<int>(
                        value: 0,
                        label: Text('余额校准'),
                      ),
                      ButtonSegment<int>(
                        value: 1,
                        label: Text(
                          navItems.isEmpty
                              ? '净值更新'
                              : '净值更新 (${navItems.length})',
                        ),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (_submitting || _submittingNav)
                        ? null
                        : (s) => setState(() => _tab = s.first),
                  ),
                ),
              ),
            Divider(height: 1, color: palette.borderSoft),
            if (!isNavTab)
              ..._buildBalanceTab(
                context,
                calibratable,
                accountMap,
                rates,
              )
            else
              ..._buildNavTab(
                context,
                navItems,
                accountMap,
                rates,
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildBalanceTab(
    BuildContext context,
    List<HoldingRow> calibratable,
    Map<int, AccountRow> accountMap,
    Map<String, double> rates,
  ) {
    final palette = context.palette;
    final netDelta = _previewNetDelta(calibratable, rates);
    return [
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
                        : '结息/交易摩擦：本金不变，差额计入收益或手续费损耗');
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
                            keyboardType: const TextInputType.numberWithOptions(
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
                            label: '结息/摩擦',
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
                  : () => _submitBalance(calibratable, accountMap),
              child: Text(_submitting ? '校准中…' : '确认校准'),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildNavTab(
    BuildContext context,
    List<HoldingRow> navItems,
    Map<int, AccountRow> accountMap,
    Map<String, double> rates,
  ) {
    final palette = context.palette;
    final hidden = ref.watch(hideAmountsProvider);
    final today = DateUtils.dateOnly(DateTime.now());
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final hasAnyManualNav = navItems.any(hasManualNav);
    final preview = _previewNavChanges(navItems, rates);

    return [
      if (hasAnyManualNav)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: T.s4, vertical: 8),
          color: palette.surface2.withValues(alpha: 0.45),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '净值日期',
                    style: palette.label(size: 11.5, color: palette.text2),
                  ),
                  const SizedBox(width: 8),
                  _CalibrationModeChip(
                    label: '今天',
                    selected: _navDate == today,
                    onTap: _submittingNav
                        ? () {}
                        : () => _changeNavDate(today, navItems),
                  ),
                  const SizedBox(width: 6),
                  _CalibrationModeChip(
                    label: '昨天',
                    selected: _navDate == yesterday,
                    onTap: _submittingNav
                        ? () {}
                        : () => _changeNavDate(yesterday, navItems),
                  ),
                  const Spacer(),
                  InkWell(
                    borderRadius: BorderRadius.circular(T.rInput),
                    onTap: _submittingNav
                        ? null
                        : () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _navDate,
                              firstDate: DateTime(1990),
                              lastDate: today,
                            );
                            if (picked != null && mounted) {
                              _changeNavDate(
                                DateUtils.dateOnly(picked),
                                navItems,
                              );
                            }
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 13,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            Formats.date(_navDate),
                            style: palette.mono(
                              size: 11.5,
                              weight: FontWeight.w600,
                              color: palette.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (_navDate != today) ...[
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: _submittingNav
                      ? null
                      : () => setState(
                          () => _syncLatestForPastDate = !_syncLatestForPastDate,
                        ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: Checkbox(
                          value: _syncLatestForPastDate,
                          onChanged: _submittingNav
                              ? null
                              : (v) => setState(
                                  () => _syncLatestForPastDate = v ?? false,
                                ),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '同步更新为当前最新单价（适合 T+1 公布昨日净值）',
                          style: palette.label(size: 11, color: palette.text2),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      if (hasAnyManualNav) Divider(height: 1, color: palette.borderSoft),
      if (navItems.isEmpty)
        Padding(
          padding: const EdgeInsets.all(T.s5),
          child: Text(
            '暂无需要手动更新净值或单价的持仓',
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
            itemCount: navItems.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, color: palette.borderSoft),
            itemBuilder: (context, index) {
              final h = navItems[index];
              final controller = _navControllerFor(h);
              final isBankNav = hasManualNav(h);
              final updateLatest = _navDate == today || _syncLatestForPastDate;
              final editable = isBankNav || updateLatest;
              final untouched = _isNavUntouched(h);
              final parsed = double.tryParse(controller.text.trim());
              final changed = editable && !untouched && parsed != null && parsed > 0;
              final accName = accountMap[h.accountId]?.name;

              String lastMeta;
              if (isBankNav) {
                final hist = decodeNavHistory(h.manualNavHistory);
                if (hist.isNotEmpty) {
                  final latestDay = hist.keys.reduce(
                    (a, b) => a.compareTo(b) >= 0 ? a : b,
                  );
                  final latestVal = hist[latestDay]!;
                  lastMeta =
                      '上次 $latestDay · ${Formats.plainNum(latestVal, decimals: 6)}';
                } else {
                  lastMeta = h.latestPrice > 0
                      ? '当前 ${Formats.plainNum(h.latestPrice, decimals: 6)} · 尚未记录净值'
                      : '尚未记录净值';
                }
              } else {
                lastMeta = editable
                    ? '手工报价 · 当前 ${Formats.plainNum(h.latestPrice, decimals: 4)}'
                    : '手工报价仅支持更新最新单价（历史补录自动跳过）';
              }

              final double? pctDelta =
                  changed && updateLatest && h.latestPrice > 0
                      ? (parsed - h.latestPrice) / h.latestPrice
                      : null;
              final double? valDelta =
                  changed && updateLatest && h.latestPrice > 0
                      ? (parsed - h.latestPrice) * h.quantity
                      : null;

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
                                  color: editable
                                      ? palette.text1
                                      : palette.text3,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                lastMeta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                            enabled: !_submittingNav && editable,
                            textAlign: TextAlign.right,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            style: palette.mono(
                              size: 13,
                              color: editable ? palette.text1 : palette.text3,
                            ),
                            decoration: const InputDecoration(
                              isDense: true,
                              hintText: '输入净值',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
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
                            hidden
                                ? '持有 **** 份${h.currency == 'CNY' ? '' : ' · ${h.currency}'}'
                                : '持有 ${Formats.smartNum(h.quantity)} 份${h.currency == 'CNY' ? '' : ' · ${h.currency}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: palette.label(
                              size: 11,
                              color: palette.text3,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (changed && valDelta != null)
                          Text(
                            '${pctDelta != null ? '${pctDelta >= 0 ? '+' : ''}${Formats.pct(pctDelta)} · ' : ''}'
                            '${hidden ? Formats.masked() : '${valDelta >= 0 ? '+' : ''}${Formats.amount(valDelta)}'}',
                            style: palette.mono(
                              size: 11,
                              color: palette.changeColor(valDelta),
                            ),
                          )
                        else if (changed && !updateLatest)
                          Text(
                            '补录历史净值（不改当前市值）',
                            style: palette.label(
                              size: 11,
                              color: palette.accent,
                            ),
                          )
                        else
                          Text(
                            changed ? '待保存' : '无变动',
                            style: palette.mono(
                              size: 11,
                              color: changed ? palette.accent : palette.text3,
                            ),
                          ),
                      ],
                    ),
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
                    preview.count > 0
                        ? '预计市值变动 · 已改 ${preview.count} 项'
                        : '预计市值变动 (CNY)',
                    style: palette.label(size: 11, color: palette.text3),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hidden
                        ? Formats.masked()
                        : '${preview.valueDeltaCny >= 0 ? '+' : ''}${Formats.amount(preview.valueDeltaCny)}',
                    style: palette.mono(
                      size: 14,
                      weight: FontWeight.w700,
                      color: hidden || preview.valueDeltaCny.abs() < 1e-6
                          ? palette.text2
                          : palette.changeColor(preview.valueDeltaCny),
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: _submittingNav
                  ? null
                  : () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            const SizedBox(width: T.s2),
            FilledButton(
              onPressed: _submittingNav || navItems.isEmpty
                  ? null
                  : () => _submitNav(navItems),
              child: Text(
                _submittingNav
                    ? '保存中…'
                    : preview.count > 0
                    ? '保存 ${preview.count} 项净值'
                    : '保存净值',
              ),
            ),
          ],
        ),
      ),
    ];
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
