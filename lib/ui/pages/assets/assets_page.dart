import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/credit_card_cycle.dart';
import '../../../domain/holding_category.dart';
import '../../../domain/holding_cost.dart';
import '../../components/form_fields.dart';
import '../../components/overview_app_bar_actions.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../holdings/holding_dialogs.dart';
import '../transactions/transactions_page.dart';
import 'instrument_detail_page.dart';

enum _InstrumentSort {
  value('市值'),
  pnl('累计收益'),
  returnPct('收益率'),
  name('名称');

  const _InstrumentSort(this.label);
  final String label;
}

/// Sentinel filter key for liabilities alongside [AssetCategory] storage names.
const _filterAll = '__all__';
const _filterLiability = '__liability__';

/// Unified Assets view combining:
/// - Tab 0 (default): Native Account Management (create/edit/delete accounts,
///   net worth, liabilities, and per-account category allocation bar)
/// - Tab 1: Cross-account merged Instruments view with search, category filter,
///   multi-mode sorting, and collapsible closed/archived rows
/// - Tab 2: Embedded full Transactions ledger
class AssetsPage extends ConsumerStatefulWidget {
  const AssetsPage({super.key, this.initialTab, this.initialQuery});

  static const accountsTab = 0;
  static const instrumentsTab = 1;
  static const transactionsTab = 2;

  final int? initialTab;
  final String? initialQuery;

  int get resolvedInitialTab =>
      (initialTab ??
              ((initialQuery ?? '').trim().isNotEmpty
                  ? instrumentsTab
                  : accountsTab))
          .clamp(0, 2);

  @override
  ConsumerState<AssetsPage> createState() => _AssetsPageState();
}

class _AssetsPageState extends ConsumerState<AssetsPage> {
  late int _tab = widget.resolvedInitialTab;
  bool _showClosed = false;
  _InstrumentSort _sortBy = _InstrumentSort.value;
  bool _sortDesc = true;
  String _categoryFilter = _filterAll;
  late final TextEditingController _searchCtrl = TextEditingController(
    text: widget.initialQuery ?? '',
  );
  late String _query = (widget.initialQuery ?? '').trim();

  @override
  void didUpdateWidget(covariant AssetsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resolvedInitialTab != widget.resolvedInitialTab) {
      _tab = widget.resolvedInitialTab;
    }
    if (oldWidget.initialQuery != widget.initialQuery) {
      final next = widget.initialQuery ?? '';
      _searchCtrl.text = next;
      _query = next.trim();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggleSort(_InstrumentSort target) {
    setState(() {
      if (_sortBy == target) {
        _sortDesc = !_sortDesc;
      } else {
        _sortBy = target;
        _sortDesc = target != _InstrumentSort.name;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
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
    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('资产'),
        actions: const [OverviewAppBarActions()],
      ),
      body: ResponsiveShell(
        padding: EdgeInsets.zero,
        child: ListView(
          padding: EdgeInsets.all(pad),
          children: [
            SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<int>(
                  value: AssetsPage.accountsTab,
                  label: Text('账户'),
                ),
                ButtonSegment<int>(
                  value: AssetsPage.instrumentsTab,
                  label: Text('标的'),
                ),
                ButtonSegment<int>(
                  value: AssetsPage.transactionsTab,
                  label: Text('流水'),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            ),
            const SizedBox(height: T.s3),
            if (_tab == AssetsPage.accountsTab)
              _buildAccountsTab(
                context,
                accounts: accounts,
                holdings: holdings,
                rates: rates,
                hidden: hidden,
              )
            else if (_tab == AssetsPage.instrumentsTab)
              _buildInstrumentsTab(
                context,
                groups: groups,
                accountMap: accountMap,
                rates: rates,
                tradeCosts: tradeCosts,
                hidden: hidden,
              )
            else
              const TransactionsPage(embedded: true),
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

    // Collect categories actually present across holdings so the filter strip
    // stays focused and never shows empty options.
    final presentFilters = <({String key, String label, Color? dotColor})>[];
    final seenCats = <AssetCategory>{};
    var hasLiability = false;
    for (final list in groups.values) {
      final first = list.first;
      final type = AssetType.fromStorage(first.assetType);
      if (type == AssetType.liability) {
        hasLiability = true;
      } else {
        seenCats.add(effectiveCategoryOf(first));
      }
    }
    for (final cat in AssetCategory.values) {
      if (seenCats.contains(cat)) {
        presentFilters.add((
          key: cat.storageName,
          label: cat.label,
          dotColor: cat.color,
        ));
      }
    }
    if (hasLiability) {
      presentFilters.add((
        key: _filterLiability,
        label: '负债',
        dotColor: palette.warning,
      ));
    }
    final effectiveFilter =
        _categoryFilter == _filterAll ||
            presentFilters.any((f) => f.key == _categoryFilter)
        ? _categoryFilter
        : _filterAll;

    final kw = _query.toLowerCase();
    bool matches(List<HoldingRow> rows) {
      final first = rows.first;
      final firstType = AssetType.fromStorage(first.assetType);
      if (effectiveFilter == _filterLiability) {
        if (firstType != AssetType.liability) return false;
      } else if (effectiveFilter != _filterAll) {
        if (firstType == AssetType.liability ||
            effectiveCategoryOf(first).storageName != effectiveFilter) {
          return false;
        }
      }
      if (kw.isEmpty) return true;
      for (final h in rows) {
        final type = AssetType.fromStorage(h.assetType);
        final cat = effectiveCategoryOf(h);
        if (h.name.toLowerCase().contains(kw) ||
            (h.symbol ?? '').toLowerCase().contains(kw) ||
            type.label.toLowerCase().contains(kw) ||
            cat.label.toLowerCase().contains(kw)) {
          return true;
        }
      }
      return false;
    }

    final activeEntries =
        <
          ({
            String key,
            List<HoldingRow> items,
            double valCny,
            double pnlCny,
            double costCny,
            double? pct,
            bool isDebt,
          })
        >[];
    final closedEntries =
        <
          ({
            String key,
            List<HoldingRow> items,
            double valCny,
            double pnlCny,
            double costCny,
            double? pct,
            bool isDebt,
          })
        >[];

    for (final entry in groups.entries) {
      final list = entry.value;
      if (!matches(list)) continue;
      final first = list.first;
      final type = AssetType.fromStorage(first.assetType);
      final isAmount = type.isAmountBased;
      final isDebt = type == AssetType.liability;

      final visible = list.where((h) => !h.archived).toList();
      final aggList = visible.isNotEmpty ? visible : list;
      var valCny = 0.0;
      var costCny = 0.0;
      var hasActive = false;
      for (final h in aggList) {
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
      final pct = (!isDebt && costCny > 0) ? pnlCny / costCny : null;
      final item = (
        key: entry.key,
        items: aggList,
        valCny: valCny,
        pnlCny: pnlCny,
        costCny: costCny,
        pct: pct,
        isDebt: isDebt,
      );
      if (hasActive) {
        activeEntries.add(item);
      } else {
        closedEntries.add(item);
      }
    }

    activeEntries.sort((a, b) {
      int cmp;
      switch (_sortBy) {
        case _InstrumentSort.value:
          cmp = a.valCny.compareTo(b.valCny);
        case _InstrumentSort.pnl:
          cmp = a.pnlCny.compareTo(b.pnlCny);
        case _InstrumentSort.returnPct:
          final ap = a.pct ?? double.negativeInfinity;
          final bp = b.pct ?? double.negativeInfinity;
          cmp = ap.compareTo(bp);
        case _InstrumentSort.name:
          cmp = a.items.first.name.compareTo(b.items.first.name);
      }
      return _sortDesc ? -cmp : cmp;
    });

    final isLiabilityFilter = effectiveFilter == _filterLiability;
    final filteredVal = isLiabilityFilter
        ? activeEntries.where((e) => e.isDebt).fold(0.0, (s, e) => s + e.valCny)
        : activeEntries
              .where((e) => !e.isDebt)
              .fold(0.0, (s, e) => s + e.valCny);
    final filteredPnl = isLiabilityFilter
        ? 0.0
        : activeEntries
              .where((e) => !e.isDebt)
              .fold(0.0, (s, e) => s + e.pnlCny);
    final isFiltering = _query.isNotEmpty || effectiveFilter != _filterAll;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Compact search input
        TextField(
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _query = v.trim()),
          style: TextStyle(fontSize: 13, color: palette.text1),
          decoration: InputDecoration(
            isDense: true,
            hintText: '搜索名称 / 代码 / 类型',
            prefixIcon: const Icon(Icons.search, size: 18),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 38,
              minHeight: 38,
            ),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除搜索',
                    icon: const Icon(Icons.close, size: 17),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
        ),
        if (presentFilters.length > 1) ...[
          const SizedBox(height: T.s2),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _FilterPill(
                  label: '全部',
                  selected: effectiveFilter == _filterAll,
                  onTap: () => setState(() => _categoryFilter = _filterAll),
                ),
                for (final f in presentFilters) ...[
                  const SizedBox(width: 6),
                  _FilterPill(
                    label: f.label,
                    dotColor: f.dotColor,
                    selected: effectiveFilter == f.key,
                    onTap: () => setState(() => _categoryFilter = f.key),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: T.s2),
        // Sort controls + count/filtered summary
        Row(
          children: [
            Expanded(
              child: Text(
                isFiltering
                    ? '${activeEntries.length} 项 · ${isLiabilityFilter ? '负债 ' : ''}${hidden ? '****' : Formats.amountCompact(filteredVal)}'
                          '${filteredPnl.abs() >= 0.01 && !hidden ? ' (${filteredPnl >= 0 ? '+' : ''}${Formats.amountCompact(filteredPnl)})' : ''}'
                    : '持仓标的 (${activeEntries.length})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: palette.mono(size: 11, color: palette.text3),
              ),
            ),
            const SizedBox(width: T.s2),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final s in _InstrumentSort.values)
                    _SortToggle(
                      label: s.label,
                      selected: _sortBy == s,
                      descending: _sortDesc,
                      onTap: () => _toggleSort(s),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: T.s2),
        if (activeEntries.isEmpty && closedEntries.isEmpty && isFiltering)
          TerminalCard(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: T.s4),
              child: Center(
                child: Text(
                  '没有匹配的持仓标的',
                  style: TextStyle(fontSize: 13, color: palette.text3),
                ),
              ),
            ),
          ),
        if (activeEntries.isNotEmpty)
          TerminalCard(
            padding: const EdgeInsets.symmetric(
              horizontal: T.s3,
              vertical: T.s1,
            ),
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
                    onTap: () =>
                        _openInstrumentDetail(context, activeEntries[i].key),
                  ),
                ],
              ],
            ),
          ),
        if (closedEntries.isNotEmpty) ...[
          const SizedBox(height: T.s2),
          TerminalCard(
            padding: const EdgeInsets.symmetric(
              horizontal: T.s3,
              vertical: T.s2,
            ),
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
                            style: palette.label(
                              size: 12,
                              color: palette.text3,
                            ),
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
          padding: const EdgeInsets.symmetric(vertical: T.s5),
          child: Center(
            child: Column(
              children: [
                Icon(
                  Icons.account_balance_outlined,
                  size: 32,
                  color: palette.text3,
                ),
                const SizedBox(height: T.s2),
                Text(
                  '还没有资金账户',
                  style: TextStyle(fontSize: 13, color: palette.text2),
                ),
                const SizedBox(height: T.s3),
                FilledButton.icon(
                  onPressed: () => _showAccountDialog(context, ref),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('新建账户'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    var totalNet = 0.0;
    for (final h in holdings) {
      if (h.archived) continue;
      final type = AssetType.fromStorage(h.assetType);
      final val = nativeHoldingValueOf(h) * valueRateOf(h, rates);
      if (type == AssetType.liability) {
        totalNet -= val;
      } else {
        totalNet += val;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Clean Account Management header strip
        Row(
          children: [
            Expanded(
              child: Text(
                '共 ${accounts.length} 个账户${holdings.isEmpty ? '' : ' · 净资产 ${hidden ? '****' : Formats.amountCompact(totalNet)}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: palette.mono(size: 11, color: palette.text3),
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: () => _showAccountDialog(context, ref),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('新建账户'),
            ),
          ],
        ),
        const SizedBox(height: T.s1),
        for (final account in accounts)
          _AccountManageCard(
            account: account,
            fallbackHoldings: holdings
                .where((h) => h.accountId == account.id && !h.archived)
                .toList(),
            rates: rates,
            hidden: hidden,
            onEdit: () => _showAccountDialog(context, ref, account: account),
            onDelete: () => _confirmDeleteAccount(context, ref, account),
          ),
      ],
    );
  }

  void _openInstrumentDetail(BuildContext context, String key) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push(Uri(path: '/instrument', queryParameters: {'key': key}).toString());
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InstrumentDetailPage(instrumentKey: key),
      ),
    );
  }

  static Future<void> _showAccountDialog(
    BuildContext context,
    WidgetRef ref, {
    AccountRow? account,
  }) async {
    final nameCtrl = TextEditingController(text: account?.name);
    final noteCtrl = TextEditingController(text: account?.note);
    await showDialog<void>(
      context: context,
      builder: (context) {
        final palette = context.palette;
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 24,
          ),
          backgroundColor: Colors.transparent,
          elevation: 0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Material(
              color: palette.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(T.rCard + 4),
                side: BorderSide(color: palette.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 10, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: palette.accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(T.rCard),
                          ),
                          child: Icon(
                            Icons.account_balance_outlined,
                            size: 17,
                            color: palette.accent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            account == null ? '新建账户' : '编辑账户',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: palette.text1,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: () => Navigator.pop(context),
                          icon: Icon(
                            Icons.close,
                            size: 18,
                            color: palette.text3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: palette.borderSoft),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TerminalTextField(
                          controller: nameCtrl,
                          label: '账户名称',
                          hint: '如：招商银行 / 华泰证券 / 支付宝',
                          autofocus: true,
                        ),
                        const SizedBox(height: T.s3),
                        TerminalTextField(
                          controller: noteCtrl,
                          label: '备注（可选）',
                          hint: '如：主卡 / 港美股券商',
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: palette.borderSoft),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            final name = nameCtrl.text.trim();
                            if (name.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('请填写账户名称')),
                              );
                              return;
                            }
                            if (name.length > 64) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('账户名称不能超过 64 个字符'),
                                ),
                              );
                              return;
                            }
                            final dao = ref.read(daoProvider);
                            try {
                              if (account == null) {
                                await dao.createAccount(
                                  AccountsCompanion.insert(
                                    name: name,
                                    type: 'general',
                                    currency: const Value('CNY'),
                                    note: noteCtrl.text.trim().isEmpty
                                        ? const Value.absent()
                                        : Value(noteCtrl.text.trim()),
                                  ),
                                );
                              } else {
                                final note = noteCtrl.text.trim();
                                await dao.updateAccountDetails(
                                  account.id,
                                  name: name,
                                  note: note.isEmpty ? null : note,
                                );
                                ref.invalidate(accountProvider(account.id));
                              }
                            } catch (_) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('保存账户失败，请重试'),
                                  ),
                                );
                              }
                              return;
                            }
                            if (context.mounted) Navigator.pop(context);
                          },
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    nameCtrl.dispose();
    noteCtrl.dispose();
  }

  static Future<void> _confirmDeleteAccount(
    BuildContext context,
    WidgetRef ref,
    AccountRow account,
  ) async {
    final holdings =
        ref.read(holdingsByAccountProvider(account.id)).value ?? const [];
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除账户'),
        content: Text(
          '确定删除账户「${account.name}」吗？'
          '${holdings.isEmpty ? '账户内的持仓及交易流水将一并删除。' : '账户内 ${holdings.length} 项持仓及交易流水将一并删除。'}'
          '此操作无法撤销。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.palette.up),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref.read(daoProvider).deleteAccount(account.id);
    } on ArgumentError catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message.toString())));
      }
    }
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.dotColor,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: selected
          ? palette.accent.withValues(alpha: 0.14)
          : palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rInput),
        side: BorderSide(
          color: selected ? palette.accent : palette.borderSoft,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(T.rInput),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (dotColor != null) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? palette.accent : palette.text2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SortToggle extends StatelessWidget {
  const _SortToggle({
    required this.label,
    required this.selected,
    required this.descending,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool descending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      borderRadius: BorderRadius.circular(T.rInput),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? palette.accent : palette.text3,
              ),
            ),
            if (selected)
              Icon(
                descending ? Icons.arrow_downward : Icons.arrow_upward,
                size: 11,
                color: palette.accent,
              ),
          ],
        ),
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

    final cardCycle = isDebt
        ? parseCreditCardCycle(first.note, name: first.name)
        : null;
    final cardGrace = cardCycle?.interestFreeForToday(DateTime.now());
    final subtitleText = cardCycle != null && cardGrace != null
        ? '账单${cardCycle.statementDay}日 · 还款${cardCycle.repaymentDay}日 · 今日享${cardGrace.days}天免息'
        : (isAmount || isDebt
              ? '${type.label} · $currency'
              : '${first.symbol ?? type.label} · ${hidden ? '****' : Formats.smartNum(totalQty)}份 · 成本 ${hidden ? '****' : Formats.smartNum(avgCost)}');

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
                      _MiniTag(label: badge, accent: items.length > 1),
                      if (currency != 'CNY')
                        _MiniTag(label: '$currency 双归因'),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitleText,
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
                    style: palette.label(size: 11, color: palette.text3),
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

/// First-class account card inside Assets -> 账户, combining net worth,
/// liabilities, category allocation bar, and inline edit/delete management.
class _AccountManageCard extends ConsumerWidget {
  const _AccountManageCard({
    required this.account,
    required this.fallbackHoldings,
    required this.rates,
    required this.hidden,
    required this.onEdit,
    required this.onDelete,
  });

  final AccountRow account;
  final List<HoldingRow> fallbackHoldings;
  final Map<String, double> rates;
  final bool hidden;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final holdingsAsync = ref.watch(holdingsByAccountProvider(account.id));
    final rateState = ref.watch(cnyRatesProvider);
    final list = holdingsAsync.valueOrNull ?? fallbackHoldings;

    final needsRates = list.any(
      (h) =>
          !h.archived &&
          h.quantity != 0 &&
          h.currency.toUpperCase() != 'CNY' &&
          !isFxLinked(h),
    );
    final missing = missingCnyRates(
      list
          .where((h) => !h.archived && h.quantity != 0 && !isFxLinked(h))
          .map((h) => h.currency),
      rates,
    ).toSet().toList();
    final String? status;
    if (needsRates && rateState.isLoading && rateState.valueOrNull == null) {
      status = '汇率加载中…';
    } else if (missing.isNotEmpty) {
      status = '待折算（缺少 ${missing.join('、')} 汇率）';
    } else {
      status = null;
    }

    var assets = 0.0;
    var liabilities = 0.0;
    final byCat = <AssetCategory, double>{};
    if (status == null) {
      for (final h in list) {
        if (h.archived) continue;
        final type = AssetType.fromStorage(h.assetType);
        final val = nativeHoldingValueOf(h) * valueRateOf(h, rates);
        if (type == AssetType.liability) {
          liabilities += val;
        } else {
          assets += val;
          final cat = effectiveCategoryOf(h);
          byCat[cat] = (byCat[cat] ?? 0) + val;
        }
      }
    }
    final catEntries = byCat.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final net = assets - liabilities;

    return TerminalCard(
      onTap: () => context.push('/accounts/${account.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  account.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: palette.text1,
                  ),
                ),
              ),
              const SizedBox(width: T.s2),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  status ??
                      (hidden
                          ? '****'
                          : '${Formats.money(assets)} · ${list.length} 项'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: palette.mono(
                    size: 12,
                    weight: FontWeight.w600,
                    color: status != null ? palette.warning : palette.text1,
                  ),
                  textAlign: TextAlign.end,
                ),
              ),
              const SizedBox(width: 2),
              PopupMenuButton<String>(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 120),
                style: IconButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(24, 28),
                  fixedSize: const Size(24, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(Icons.more_vert, size: 17, color: palette.text3),
                onSelected: (v) {
                  if (v == 'edit') onEdit();
                  if (v == 'delete') onDelete();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('编辑账户')),
                  PopupMenuItem(value: 'delete', child: Text('删除账户')),
                ],
              ),
            ],
          ),
          if (account.note != null && account.note!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              account.note!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: palette.label(size: 11, color: palette.text3),
            ),
          ],
          if (liabilities > 0) ...[
            const SizedBox(height: 3),
            Text(
              hidden
                  ? '负债 **** · 净资产 ****'
                  : '负债 ${Formats.money(liabilities)} · 净资产 ${Formats.money(net)}',
              style: palette.mono(size: 11, color: palette.text2),
            ),
          ],
          if (catEntries.isNotEmpty && assets > 0) ...[
            const SizedBox(height: T.s2),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 6,
                child: Row(
                  children: [
                    for (final e in catEntries)
                      Expanded(
                        flex: (e.value / assets * 1000).round().clamp(1, 1000),
                        child: Container(color: e.key.color),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: T.s3,
              runSpacing: 2,
              children: [
                for (final e in catEntries)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: e.key.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${e.key.label} ${Formats.pct(e.value / assets)}',
                        style: palette.mono(size: 11, color: palette.text2),
                      ),
                      if (!hidden) ...[
                        const SizedBox(width: T.s1),
                        Text(
                          '· ${Formats.amountCompact(e.value)}',
                          style: palette.mono(size: 11, color: palette.text3),
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          ],
        ],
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
