import 'package:drift/drift.dart' show Value;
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
import '../../components/overview_app_bar_actions.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../accounts/accounts_page.dart';
import '../holdings/holding_dialogs.dart';
import 'balance_calibration_sheet.dart';
import 'instrument_detail_page.dart';

/// Unified Assets view combining:
/// - Tab 0: Cross-account merged Instruments view (M3) with collapsible closed/archived rows
/// - Tab 1: Accounts view with inline `日常收支` operating toggle & Solution A batch calibration
class AssetsPage extends ConsumerStatefulWidget {
  const AssetsPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<AssetsPage> createState() => _AssetsPageState();
}

class _AssetsPageState extends ConsumerState<AssetsPage> {
  late int _tab = widget.initialTab.clamp(0, 1);
  bool _showClosed = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hidden = ref.watch(hideAmountsProvider);
    final groups = ref.watch(instrumentGroupsProvider);
    final holdingsAsync = ref.watch(holdingsProvider);
    final accountsAsync = ref.watch(accountsProvider);
    final rates =
        ref.watch(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    final tradeCosts = ref.watch(holdingTradeCostPricesProvider);

    final accounts = accountsAsync.valueOrNull ?? const <AccountRow>[];
    final holdings = holdingsAsync.valueOrNull ?? const <HoldingRow>[];
    final accountMap = {for (final a in accounts) a.id: a};

    return Scaffold(
      appBar: AppBar(
        title: const Text('资产'),
        actions: [
          IconButton(
            tooltip: '余额校准（对账）',
            onPressed: () => showBalanceCalibrationSheet(context),
            icon: const Icon(Icons.tune, size: 20),
          ),
          IconButton(
            tooltip: '新增持仓',
            onPressed: () => showAddHoldingDialog(context, ref),
            icon: const Icon(Icons.add, size: 22),
          ),
          const OverviewAppBarActions(),
        ],
      ),
      body: ResponsiveShell(
        child: ListView(
          padding: EdgeInsets.all(Responsive.isPhone(context) ? T.s3 : T.s4),
          children: [
            // Sub-view switcher + quick calibration CTA
            TerminalCard(
              padding: const EdgeInsets.all(T.s3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<int>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment<int>(
                              value: 0,
                              label: Text('按标的视图'),
                            ),
                            ButtonSegment<int>(
                              value: 1,
                              label: Text('按账户视图'),
                            ),
                          ],
                          selected: {_tab},
                          onSelectionChanged: (s) =>
                              setState(() => _tab = s.first),
                        ),
                      ),
                      const SizedBox(width: T.s2),
                      OutlinedButton.icon(
                        onPressed: () => showBalanceCalibrationSheet(context),
                        icon: const Icon(Icons.tune, size: 15),
                        label: const Text('对账'),
                      ),
                    ],
                  ),
                  const SizedBox(height: T.s2),
                  Text(
                    _tab == 0
                        ? '同代码跨账户标的已自动合并；点击任意标的查看完整详情、外币双归因与 K 线。'
                        : '切换「日常收支」决定余额校准是否同步调整本金；点击账户进入账户明细。',
                    style: palette.label(size: 11, color: palette.text3),
                  ),
                ],
              ),
            ),
            const SizedBox(height: T.s3),
            if (_tab == 0)
              _buildInstrumentsTab(
                context,
                groups: groups,
                accountMap: accountMap,
                rates: rates,
                tradeCosts: tradeCosts,
                hidden: hidden,
              )
            else
              _buildAccountsTab(
                context,
                accounts: accounts,
                holdings: holdings,
                rates: rates,
                hidden: hidden,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildInstrumentsTab(
    BuildContext context, {
    required Map<String, List<HoldingRow>> groups,
    required Map<int, AccountRow> accountMap,
    required Map<String, double> rates,
    required Map<int, double> tradeCosts,
    required bool hidden,
  }) {
    final palette = context.palette;
    if (groups.isEmpty) {
      return TerminalCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: T.s4),
          child: Center(
            child: Column(
              children: [
                Text('暂无持仓资产', style: TextStyle(color: palette.text3)),
                const SizedBox(height: T.s2),
                FilledButton.icon(
                  onPressed: () => showAddHoldingDialog(context, ref),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('新增第一笔持仓'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final activeEntries =
        <({String key, List<HoldingRow> items, double valCny, double pnlCny, double costCny})>[];
    final closedEntries =
        <({String key, List<HoldingRow> items, double valCny, double pnlCny, double costCny})>[];

    for (final entry in groups.entries) {
      final list = entry.value;
      final first = list.first;
      final type = AssetType.fromStorage(first.assetType);
      final isAmount = type.isAmountBased;
      final isDebt = type == AssetType.liability;

      var valCny = 0.0;
      var costCny = 0.0;
      var hasActive = false;
      for (final h in list) {
        if (!h.archived && h.quantity > 1e-9) hasActive = true;
        final vRate = valueRateOf(h, rates);
        final cRate = costRateOf(h, rates);
        if (isAmount || isDebt) {
          valCny += h.quantity * vRate;
          if (!isDebt) costCny += effectiveCostOf(h) * cRate;
        } else {
          final uc = tradeCosts[h.id] ?? h.costPrice;
          final up = h.latestPrice > 0 ? h.latestPrice : uc;
          valCny += h.quantity * up * vRate;
          costCny += h.quantity * uc * cRate;
        }
      }
      final pnlCny = isDebt ? 0.0 : valCny - costCny;
      final item = (
        key: entry.key,
        items: list,
        valCny: valCny,
        pnlCny: pnlCny,
        costCny: costCny,
      );
      if (hasActive) {
        activeEntries.add(item);
      } else {
        closedEntries.add(item);
      }
    }

    activeEntries.sort((a, b) => b.valCny.compareTo(a.valCny));

    return Column(
      children: [
        if (activeEntries.isNotEmpty)
          TerminalCard(
            padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: T.s1),
            child: Column(
              children: [
                for (var i = 0; i < activeEntries.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: palette.borderSoft),
                  _InstrumentGroupTile(
                    instrumentKey: activeEntries[i].key,
                    items: activeEntries[i].items,
                    valCny: activeEntries[i].valCny,
                    pnlCny: activeEntries[i].pnlCny,
                    costCny: activeEntries[i].costCny,
                    accountMap: accountMap,
                    tradeCosts: tradeCosts,
                    hidden: hidden,
                    onTap: () => _openInstrumentDetail(context, activeEntries[i].key),
                  ),
                ],
              ],
            ),
          ),
        if (closedEntries.isNotEmpty) ...[
          const SizedBox(height: T.s3),
          TerminalCard(
            padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: T.s2),
            child: Column(
              children: [
                InkWell(
                  onTap: () => setState(() => _showClosed = !_showClosed),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '已清仓 / 归档 (${closedEntries.length})',
                            style: palette.label(size: 12, color: palette.text3),
                          ),
                        ),
                        Icon(
                          _showClosed
                              ? Icons.keyboard_arrow_up
                              : Icons.keyboard_arrow_down,
                          size: 18,
                          color: palette.text3,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showClosed) ...[
                  Divider(height: 1, color: palette.borderSoft),
                  for (var i = 0; i < closedEntries.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: palette.borderSoft),
                    _InstrumentGroupTile(
                      instrumentKey: closedEntries[i].key,
                      items: closedEntries[i].items,
                      valCny: closedEntries[i].valCny,
                      pnlCny: closedEntries[i].pnlCny,
                      costCny: closedEntries[i].costCny,
                      accountMap: accountMap,
                      tradeCosts: tradeCosts,
                      hidden: hidden,
                      onTap: () =>
                          _openInstrumentDetail(context, closedEntries[i].key),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAccountsTab(
    BuildContext context, {
    required List<AccountRow> accounts,
    required List<HoldingRow> holdings,
    required Map<String, double> rates,
    required bool hidden,
  }) {
    final palette = context.palette;
    if (accounts.isEmpty) {
      return TerminalCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: T.s4),
          child: Center(
            child: Column(
              children: [
                Text('暂无账户', style: TextStyle(color: palette.text3)),
                const SizedBox(height: T.s2),
                FilledButton(
                  onPressed: () => context.push('/accounts'),
                  child: const Text('管理账户'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        TerminalCard(
          padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: T.s1),
          child: Column(
            children: [
              for (var i = 0; i < accounts.length; i++) ...[
                if (i > 0) Divider(height: 1, color: palette.borderSoft),
                _AccountRowTile(
                  account: accounts[i],
                  holdings: holdings
                      .where((h) => h.accountId == accounts[i].id && !h.archived)
                      .toList(),
                  rates: rates,
                  hidden: hidden,
                  onToggleOperating: (val) async {
                    await ref
                        .read(daoProvider)
                        .updateAccount(
                          accounts[i].copyWith(isOperating: Value(val)),
                        );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text(
                              '「${accounts[i].name}」已设为${val ? '日常收支账户（校准动本金）' : '生息/投资账户（校准计收益）'}',
                            ),
                          ),
                        );
                    }
                  },
                  onTap: () => context.push('/accounts/${accounts[i].id}'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: T.s3),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const AccountsPage()),
                ),
                icon: const Icon(Icons.account_balance_outlined, size: 16),
                label: const Text('账户管理 / 新增账户'),
              ),
            ),
            const SizedBox(width: T.s2),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => showBalanceCalibrationSheet(context),
                icon: const Icon(Icons.tune, size: 16),
                label: const Text('批量余额校准'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _openInstrumentDetail(BuildContext context, String key) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InstrumentDetailPage(instrumentKey: key),
      ),
    );
  }
}

class _InstrumentGroupTile extends StatelessWidget {
  const _InstrumentGroupTile({
    required this.instrumentKey,
    required this.items,
    required this.valCny,
    required this.pnlCny,
    required this.costCny,
    required this.accountMap,
    required this.tradeCosts,
    required this.hidden,
    required this.onTap,
  });

  final String instrumentKey;
  final List<HoldingRow> items;
  final double valCny;
  final double pnlCny;
  final double costCny;
  final Map<int, AccountRow> accountMap;
  final Map<int, double> tradeCosts;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final first = items.first;
    final type = AssetType.fromStorage(first.assetType);
    final isAmount = type.isAmountBased;
    final isDebt = type == AssetType.liability;
    final currency = first.currency.toUpperCase();
    final totalQty = items.fold<double>(0, (s, h) => s + h.quantity);
    final avgCost = (!isAmount && !isDebt && totalQty > 0)
        ? items.fold<double>(
                0,
                (s, h) => s + h.quantity * (tradeCosts[h.id] ?? h.costPrice),
              ) /
              totalQty
        : 0.0;
    final pct = (!isDebt && costCny > 0) ? pnlCny / costCny : null;

    final badge = items.length > 1
        ? '${items.length} 账户合并'
        : (accountMap[first.accountId]?.name ?? type.label);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        first.name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.text1,
                        ),
                      ),
                      _MiniTag(
                        label: badge,
                        accent: items.length > 1,
                      ),
                      if (currency != 'CNY')
                        _MiniTag(label: '$currency 双归因'),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    isAmount || isDebt
                        ? '${type.label} · $currency'
                        : '${first.symbol ?? type.label} · ${hidden ? '****' : Formats.smartNum(totalQty)}份 · 成本 ${Formats.smartNum(avgCost)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: palette.mono(size: 11, color: palette.text3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: T.s2),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  hidden ? Formats.masked() : Formats.money(valCny, 'CNY'),
                  style: palette.mono(
                    size: 13,
                    weight: FontWeight.w600,
                    color: isDebt ? palette.text2 : palette.text1,
                  ),
                ),
                const SizedBox(height: 2),
                if (isDebt)
                  Text(
                    '信用负债',
                    style: palette.label(size: 10, color: palette.down),
                  )
                else
                  Text(
                    hidden
                        ? '****'
                        : '${pnlCny >= 0 ? '+' : ''}${Formats.amount(pnlCny)}'
                              '${pct == null ? '' : ' (${pct >= 0 ? '+' : ''}${Formats.pct(pct)})'}',
                    style: palette.mono(
                      size: 11,
                      color: palette.changeColor(pnlCny),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 2),
            Icon(Icons.chevron_right, size: 16, color: palette.text3),
          ],
        ),
      ),
    );
  }
}

class _AccountRowTile extends StatelessWidget {
  const _AccountRowTile({
    required this.account,
    required this.holdings,
    required this.rates,
    required this.hidden,
    required this.onToggleOperating,
    required this.onTap,
  });

  final AccountRow account;
  final List<HoldingRow> holdings;
  final Map<String, double> rates;
  final bool hidden;
  final ValueChanged<bool> onToggleOperating;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    var assets = 0.0;
    var debt = 0.0;
    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      final rate = valueRateOf(h, rates);
      if (type == AssetType.liability) {
        debt += h.quantity * rate;
      } else if (type.isAmountBased) {
        assets += h.quantity * rate;
      } else {
        assets +=
            h.quantity * (h.latestPrice > 0 ? h.latestPrice : h.costPrice) * rate;
      }
    }
    final isOperating = account.isOperating ?? false;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        account.name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.text1,
                        ),
                      ),
                      _MiniTag(
                        label: isOperating ? '日常收支' : '投资/理财',
                        accent: isOperating,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '资产 ${hidden ? '****' : Formats.money(assets, 'CNY')}'
                    '${debt > 0 ? ' · 负债 ${hidden ? '****' : Formats.money(debt, 'CNY')}' : ''}'
                    ' · ${holdings.length} 项',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: palette.mono(size: 11, color: palette.text3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: T.s2),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '日常收支',
                  style: palette.label(size: 10, color: palette.text3),
                ),
                SizedBox(
                  height: 28,
                  child: Switch.adaptive(
                    value: isOperating,
                    onChanged: onToggleOperating,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.label, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: palette.surface2,
        border: Border.all(color: accent ? palette.accent : palette.border),
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: accent ? palette.accent : palette.text2,
        ),
      ),
    );
  }
}
