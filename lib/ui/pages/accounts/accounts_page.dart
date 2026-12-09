import 'package:drift/drift.dart' hide Column, isNull;
import 'package:flutter/material.dart' hide DataRow;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/holding_cost.dart';
import '../../../domain/holding_category.dart';
import '../../components/empty_state.dart';
import '../../components/error_state.dart';
import '../../components/form_fields.dart';
import '../../components/terminal_card.dart';
import '../../components/terminal_fab.dart';
import '../../tokens.dart';

class AccountsPage extends ConsumerWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('账户'),
        actions: [
          if (!Responsive.isDesktop(context))
            TextButton.icon(
              onPressed: () => context.push('/transactions'),
              icon: const Icon(Icons.receipt_long_outlined),
              label: const Text('全部流水'),
            ),
        ],
      ),
      floatingActionButton: TerminalFab(
        onPressed: () => _showAccountDialog(context, ref),
        icon: Icons.add,
        label: '添加账户',
      ),
      body: accounts.when(
        data: (list) => list.isEmpty
            ? const EmptyState(message: '还没有账户\n点击右下角按钮创建第一个账户')
            : ResponsiveShell(
                child: RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(accountsProvider);
                    ref.invalidate(cnyRatesProvider);
                    for (final account in list) {
                      ref.invalidate(holdingsByAccountProvider(account.id));
                    }
                    await ref.read(accountsProvider.future);
                  },
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      for (final account in list) ...[
                        _AccountCard(account: account),
                        const SizedBox(height: T.s3),
                      ],
                    ],
                  ),
                ),
              ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: '账户数据加载失败，请重试',
          onRetry: () => ref.invalidate(accountsProvider),
        ),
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
      builder: (context) => AlertDialog(
        title: Text(account == null ? '添加账户' : '编辑账户'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TerminalTextField(
                controller: nameCtrl,
                label: '账户名称',
                hint: '如：招商银行 / 华泰证券 / 天天基金',
                autofocus: true,
              ),
              const SizedBox(height: T.s3),
              TerminalTextField(controller: noteCtrl, label: '备注（可选）'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('请填写账户名称')));
                return;
              }
              if (name.length > 64) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('账户名称不能超过 64 个字符')),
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
                }
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('保存账户失败，请重试')),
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
    );
    // Keep controllers alive until the dialog's exit animation completes.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    nameCtrl.dispose();
    noteCtrl.dispose();
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.account});

  final AccountRow account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final holdings = ref.watch(holdingsByAccountProvider(account.id));
    final hide = ref.watch(hideAmountsProvider);
    final rateState = ref.watch(cnyRatesProvider);
    final list = holdings.valueOrNull;
    final needsRates =
        list?.any(
          (h) =>
              h.quantity != 0 &&
              h.currency.toUpperCase() != 'CNY' &&
              !isFxLinked(h),
        ) ??
        false;
    final rates = rateState.valueOrNull ?? const <String, double>{};
    final missing = list == null
        ? <String>[]
        : missingCnyRates(
            list
                .where((h) => h.quantity != 0 && !isFxLinked(h))
                .map((h) => h.currency),
            rates,
          ).toSet().toList();
    final String? status;
    if (list == null) {
      status = holdings.hasError ? '持仓加载失败' : '持仓加载中…';
    } else if (needsRates &&
        rateState.isLoading &&
        rateState.valueOrNull == null) {
      status = '汇率加载中…';
    } else if (missing.isNotEmpty) {
      status = '待折算（缺少 ${missing.join('、')} 汇率）';
    } else {
      status = null;
    }
    return TerminalCard(
      onTap: () => context.push('/accounts/${account.id}'),
      child: Builder(
        builder: (context) {
          final total = status == null ? _accountTotal(list!, rates) : 0.0;
          final liabilities = status == null
              ? list!
                    .where(
                      (h) =>
                          AssetType.fromStorage(h.assetType) ==
                          AssetType.liability,
                    )
                    .fold(0.0, (double sum, h) => sum + _amountValue(h, rates))
              : 0.0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 账户名 + 总市值 + 删除菜单（KPI 大卡已删，紧凑一行为主）。
              Row(
                children: [
                  Expanded(
                    child: Text(
                      account.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: context.palette.text1,
                      ),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      // Formats.money already prefixes the currency symbol —
                      // adding '¥' here printed it twice (¥¥640,109.86).
                      status ??
                          (hide
                              ? '****'
                              : '${Formats.money(total)} · ${list!.length} 项'),
                      style: context.palette.mono(size: 12, color: context.palette.text2),
                      textAlign: TextAlign.end,
                    ),
                  ),
                  const SizedBox(width: T.s1),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'delete') _confirmDelete(context, ref);
                      if (v == 'edit') {
                        AccountsPage._showAccountDialog(
                          context,
                          ref,
                          account: account,
                        );
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('编辑账户')),
                      PopupMenuItem(value: 'delete', child: Text('删除账户')),
                    ],
                  ),
                ],
              ),
              if (account.note != null && account.note!.trim().isNotEmpty)
                Text(account.note!, style: context.palette.label(size: 11, color: context.palette.text3)),
              if (status == null) ...[
                Text('资产市值 · 折合人民币', style: context.palette.label(size: 11, color: context.palette.text3)),
                if (liabilities != 0)
                  Text(
                    hide
                        ? '负债 ****  ·  净资产 ****'
                        : '负债 ${Formats.money(liabilities)}  ·  净资产 ${Formats.money(total - liabilities)}',
                    style: context.palette.mono(size: 11, color: context.palette.text2),
                  ),
              ],
              if (status == null && list!.isNotEmpty) ...[
                const SizedBox(height: T.s2),
                // 资产类型占比条（紧凑一行，替代逐持仓列表）。
                _AccountTypeBar(holdings: list, rates: rates, hide: hide),
              ],
              const SizedBox(height: T.s1),
              // 「账户详情」入口（持仓明细与交易流水都收敛到这里）。
              Padding(
                padding: const EdgeInsets.symmetric(vertical: T.s1),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '账户详情（持仓 · 流水）',
                        style: TextStyle(fontSize: 12, color: context.palette.text3),
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 16, color: context.palette.text3),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) async {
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message.toString())),
        );
      }
    }
  }
}

/// 单行占比条：按归类（`effectiveCategoryOf`）聚合市值，展示每类占比与颜色。
class _AccountTypeBar extends StatelessWidget {
  const _AccountTypeBar({
    required this.holdings,
    required this.rates,
    required this.hide,
  });

  final List<HoldingRow> holdings;
  final Map<String, double> rates;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    // Aggregate by high-level category (权益/黄金/债券/现金/…), following the
    // same rule as the overview page:
    //  * the holding's manual category override wins over the one implied by
    //    its asset type — a 黄金ETF is an 场内基金 with 黄金 exposure, so
    //    reading AssetType.category directly filed it under 权益;
    //  * liabilities are deducted from net worth, never allocated (the
    //    account total above excludes them too, so they must not inflate the
    //    denominator here either).
    final byCat = <AssetCategory, double>{};
    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability) continue;
      final cat = effectiveCategoryOf(h);
      byCat[cat] = (byCat[cat] ?? 0) + _amountValue(h, rates);
    }
    final entries = byCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = entries.fold(0.0, (s, e) => s + e.value);
    if (total <= 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                for (final e in entries)
                  Expanded(
                    flex: (e.value / total * 1000).round().clamp(0, 1000),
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
            for (final e in entries)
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
                    '${e.key.label} '
                    '${Formats.pct(total == 0 ? 0 : e.value / total)}',
                    style: context.palette.mono(size: 11, color: context.palette.text2),
                  ),
                  if (!hide) ...[
                    const SizedBox(width: T.s1),
                    // '·' separator: with only a 2px gap the share and the
                    // amount read as one run ("0.00%0.0万").
                    Text(
                      '· ${Formats.amountCompact(e.value)}',
                      style: context.palette.mono(size: 11, color: context.palette.text3),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// Market value of a single holding in CNY (liabilities excluded by caller).
double _amountValue(HoldingRow h, Map<String, double> rates) {
  final rate = valueRateOf(h, rates);
  return nativeHoldingValueOf(h) * rate;
}

/// Total market value of the account's assets (liabilities excluded),
/// converted to CNY.
double _accountTotal(List<HoldingRow> list, Map<String, double> rates) {
  return list.fold(0.0, (sum, h) {
    final type = AssetType.fromStorage(h.assetType);
    if (type == AssetType.liability) return sum;
    return sum + _amountValue(h, rates);
  });
}
