import 'package:drift/drift.dart' hide Column, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/history_sync.dart';
import '../../../core/nav_history.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/credit_card_cycle.dart';
import '../../../domain/holding_type_conversion.dart';
import '../../../services/market/history_lookup.dart';
import '../../components/form_fields.dart';
import '../../components/modern_dialog.dart';
import '../../tokens.dart';
import 'holding_identity_fields.dart';
import 'invested_profit_field.dart';
import 'purchase_date_field.dart';

/// Plain number for a text field, without thousands separators, so it stays
/// directly parseable by double.tryParse.
///
/// Used by the type-switch conversion, which WRITES the numbers it produces
/// (4 decimals is the conversion's own precision) — hence the explicit
/// `decimals: 4` rather than the display default of 3. Same rule and same
/// trailing-zero stripping as [Formats.plainNum]; kept as a thin alias only
/// so the conversion's intent (write back) stays readable at the call sites.
String _plainNum(double v) => Formats.plainNum(v, decimals: 4);

/// Reads an edited numeric field, keeping the EXACT stored value when the
/// text was never touched.
///
/// Dialogs prefill with the rounded [Formats.plainNum] form, so without this
/// a plain "open + save" would rewrite a full-precision value (e.g. a unit
/// cost that divides out to 16 digits) into its rounded display form —
/// silently changing the number. Untouched fields must round-trip unchanged.
double? _parseFinite(String text) {
  final value = double.tryParse(text.trim());
  return value?.isFinite == true ? value : null;
}

double? _parseEditable(String text, String prefill, double original) {
  final t = text.trim();
  final value = t == prefill ? original : double.tryParse(t);
  return value?.isFinite == true ? value : null;
}

/// Caps an AlertDialog's total height so the dialog always fits on screen
/// (long forms + keyboard open via viewInsets): pass as `constraints:` to
/// the AlertDialog. Title and actions stay visible; the content's own
/// SingleChildScrollView scrolls within the remaining space. Without this,
/// a tall dialog grows past the viewport and its top (title + first rows)
/// is pushed off screen unreachable by any scroll.
BoxConstraints _dialogConstraints(BuildContext context) {
  final view = MediaQuery.viewInsetsOf(context);
  final available =
      MediaQuery.sizeOf(context).height - view.vertical - 48.0; // insetPadding ×2
  return BoxConstraints(maxHeight: available.clamp(240.0, double.infinity));
}

/// The cost_fx_rate value for `holding.copyWith` in the edit dialog: the parsed
/// rate when the currency is foreign, or `Value(null)` otherwise so clearing
/// the field or switching back to CNY clears any previously stored rate.
Value<double?> _editFxRateValue(
  TextEditingController fxRateCtrl,
  TextEditingController currencyCtrl,
  bool autoCny,
  HoldingRow holding,
  String prefill,
) {
  final ccy = autoCny ? 'CNY' : currencyCtrl.text.trim().toUpperCase();
  if (ccy.isEmpty || ccy == 'CNY') return const Value<double?>(null);
  // Untouched field: keep the exact stored rate (see _parseEditable).
  if (holding.costFxRate?.isFinite == true && fxRateCtrl.text.trim() == prefill) {
    return Value<double?>(holding.costFxRate);
  }
  final fx = double.tryParse(fxRateCtrl.text.trim());
  if (fx != null && fx.isFinite && fx > 0) return Value<double?>(fx);
  return const Value<double?>(null);
}

/// Label for a funding-source option: available balance / market value.
String _fundingSourceLabel(HoldingRow h, {required bool hidden}) {
  final t = AssetType.fromStorage(h.assetType);
  // Mirror the save-time deduction check: latestPrice -> costPrice -> 1.0, so
  // the label never shows "可用 0" while the save would move the balance.
  final unit = h.latestPrice > 0
      ? h.latestPrice
      : (h.costPrice > 0 ? h.costPrice : 1.0);
  final available = t.isAmountBased ? h.quantity : h.quantity * unit;
  return '${h.name} (${t.label}) · 可用 ${hidden ? '****' : Formats.amount(available)}';
}

/// Asset types offered for one category in the add-holding picker. The two
/// fund types collapse into a single "基金" entry (resolved to 场内/场外 by
/// the symbol at save time). [AssetType.liability] is a special entry
/// outside the plan categories.
///
/// 「基金」is appended to every category that can be held through a fund,
/// because a fund's *product* type and its *exposure* are different things:
/// a 黄金ETF / 豆粕ETF is an 场内基金 (share-based, quoted by Sina) whose
/// exposure is 黄金 / 商品. Picking the category here sets the exposure and
/// typing a 6-digit code makes the product an ETF — without this entry the
/// category could only be picked by mislabelling the product as 期货.
/// Categories where a fund makes no sense (现金/房产/银行理财) stay as-is.
List<AssetType> _typesOfCategory(AssetCategory category) {
  switch (category) {
    case AssetCategory.bond:
      return const [AssetType.bond, AssetType.mutualFund];
    case AssetCategory.equity:
      return const [AssetType.stock, AssetType.mutualFund];
    case AssetCategory.gold:
      return const [AssetType.gold, AssetType.mutualFund];
    case AssetCategory.commodity:
      return const [AssetType.crypto, AssetType.futures, AssetType.mutualFund];
    case AssetCategory.cash:
      return const [
        AssetType.cash,
        AssetType.bankDeposit,
        AssetType.liquidWealth,
      ];
    case AssetCategory.property:
      return const [AssetType.property];
    case AssetCategory.bankWealth:
      return const [AssetType.bankWealth];
  }
}

/// Picker label for an asset type in the add dialog; 场内基金/场外基金 merge
/// into a single "基金" entry so the type list stays short.
String _typePickerLabel(AssetType t) =>
    (t == AssetType.etf || t == AssetType.mutualFund) ? '基金' : t.label;

Future<void> showAddHoldingDialog(
  BuildContext context,
  WidgetRef ref, {
  int? initialAccountId,
}) async {
  final accounts = await ref.read(accountsProvider.future);
  if (accounts.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在"账户"页创建一个账户')),
      );
    }
    return;
  }
  if (!context.mounted) return;

  // Current FX rates for pre-filling the purchase-rate field.
  final fxRates = await ref.read(cnyRatesProvider.future);

  var accountId =
      initialAccountId != null &&
          accounts.any((a) => a.id == initialAccountId)
      ? initialAccountId
      : accounts.first.id;
  final assetType = ValueNotifier<AssetType>(AssetType.stock);
  // Manual allocation-category override; null = follow the asset type.
  final categoryOverride = ValueNotifier<AssetCategory?>(null);
  final riskLevel = ValueNotifier<String?>(null);
  final nameCtrl = TextEditingController();
  final symbolCtrl = TextEditingController();
  final quantityCtrl = TextEditingController();
  final balanceCtrl = TextEditingController();
  final costPriceCtrl = TextEditingController();
  final latestPriceCtrl = TextEditingController();
  final currencyCtrl = TextEditingController(text: 'CNY');
  final fxRateCtrl = TextEditingController();
  final statementDayCtrl = TextEditingController();
  final repaymentDayCtrl = TextEditingController();
  final purchaseDate = ValueNotifier<DateTime?>(DateTime.now());
  final amount = ValueNotifier<double>(0);
  double? investedResult;

  // Existing holdings usable as the funding source for this new one
  // (e.g. redeem a money-market fund to buy a new product). Liabilities
  // are excluded; share-based holdings need a positive balance.
  final holdings = ref.read(holdingsProvider).value ?? const [];
  final fundSources = holdings
      .where((h) {
        if (h.archived || h.quantity <= 0) return false;
        final t = AssetType.fromStorage(h.assetType);
        return t != AssetType.liability;
      })
      .toList();
  final fundingSourceId = ValueNotifier<int?>(null);
  final saving = ValueNotifier(false);

  Widget latestPriceField(AssetType type) => TerminalTextField(
    controller: latestPriceCtrl,
    label: '最新净值（可选）',
    hint: type.isMarketLinked ? '有行情代码时可自动获取' : '填写当前净值以计算市值',
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
  );

  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final searchSource = ref.read(securitySearchSourceProvider);
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => ValueListenableBuilder<bool>(
      valueListenable: saving,
      builder: (context, isSaving, _) {
        final palette = context.palette;
        final maxH = _dialogConstraints(context).maxHeight;
        return PopScope(
          canPop: !isSaving,
          child: Dialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 20,
            ),
            backgroundColor: Colors.transparent,
            elevation: 0,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 480, maxHeight: maxH),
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
                    // Modern dynamic header reflecting the selected category/type.
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        assetType,
                        categoryOverride,
                      ]),
                      builder: (context, _) {
                        final type = assetType.value;
                        final isDebt = type == AssetType.liability;
                        final cat = categoryOverride.value ?? type.category;
                        final iconColor = isDebt
                            ? palette.warning
                            : palette.dataColor(cat.color);
                        final icon = isDebt
                            ? Icons.credit_card_outlined
                            : cat.icon;
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: iconColor.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(T.rCard),
                                ),
                                child: Icon(icon, size: 18, color: iconColor),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '添加持仓',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: palette.text1,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      isDebt
                                          ? '记录信用卡或贷款，自动推算免息期与还款提醒'
                                          : '选定品类后填写代码可自动匹配名称与行情',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: palette.label(
                                        size: 11,
                                        color: palette.text3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '关闭',
                                onPressed: isSaving
                                    ? null
                                    : () => Navigator.pop(context),
                                icon: Icon(
                                  Icons.close,
                                  size: 18,
                                  color: palette.text3,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    Divider(height: 1, color: palette.borderSoft),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Section 1: Account & Category selection
                            _DialogSectionCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (accounts.length == 1)
                                    Row(
                                      children: [
                                        Text(
                                          '所属账户',
                                          style: palette.label(
                                            size: 11,
                                            color: palette.text3,
                                          ),
                                        ),
                                        const Spacer(),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: palette.surface,
                                            borderRadius: BorderRadius.circular(
                                              T.rInput,
                                            ),
                                            border: Border.all(
                                              color: palette.borderSoft,
                                            ),
                                          ),
                                          child: Text(
                                            accounts.single.name,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color: palette.text1,
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  else
                                    DropdownButtonFormField<int>(
                                      initialValue: accountId,
                                      isExpanded: true,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: palette.text1,
                                      ),
                                      decoration: terminalDecoration('所属账户'),
                                      items: [
                                        for (final a in accounts)
                                          DropdownMenuItem(
                                            value: a.id,
                                            child: Text(
                                              a.name,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                      ],
                                      onChanged: (v) {
                                        if (v != null) accountId = v;
                                      },
                                    ),
                                  const SizedBox(height: 12),
                                  Text(
                                    '选择品类',
                                    style: palette.label(
                                      size: 11,
                                      color: palette.text3,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  ListenableBuilder(
                                    listenable: Listenable.merge([
                                      assetType,
                                      categoryOverride,
                                    ]),
                                    builder: (context, _) {
                                      final value = assetType.value;
                                      final category =
                                          categoryOverride.value ??
                                          value.category;
                                      final candidates = _typesOfCategory(
                                        category,
                                      );
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              for (final c
                                                  in AssetCategory.values)
                                                ChoiceChip(
                                                  label: Text(
                                                    c.label,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                  showCheckmark: false,
                                                  selected:
                                                      value !=
                                                          AssetType.liability &&
                                                      category == c,
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  onSelected: (_) {
                                                    categoryOverride.value = c;
                                                    final next =
                                                        _typesOfCategory(c);
                                                    if (!next.contains(
                                                      assetType.value,
                                                    )) {
                                                      assetType.value =
                                                          next.first;
                                                    }
                                                  },
                                                ),
                                              ChoiceChip(
                                                label: const Text(
                                                  '负债',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                  ),
                                                ),
                                                showCheckmark: false,
                                                selected:
                                                    value ==
                                                    AssetType.liability,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                onSelected: (_) {
                                                  categoryOverride.value = null;
                                                  assetType.value =
                                                      AssetType.liability;
                                                },
                                              ),
                                            ],
                                          ),
                                          if (value == AssetType.liability) ...[
                                            const SizedBox(height: 8),
                                            Text(
                                              '负债持仓：信用卡、贷款等欠款（净资产中扣除）',
                                              style: palette.label(
                                                size: 11,
                                                color: palette.text3,
                                              ),
                                            ),
                                          ] else if (candidates.length > 1) ...[
                                            const SizedBox(height: 10),
                                            DropdownButtonFormField<AssetType>(
                                              initialValue:
                                                  candidates.contains(value)
                                                  ? value
                                                  : candidates.first,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: palette.text1,
                                              ),
                                              decoration: terminalDecoration(
                                                '具体类型',
                                              ),
                                              items: [
                                                for (final t in candidates)
                                                  DropdownMenuItem(
                                                    value: t,
                                                    child: Text(
                                                      _typePickerLabel(t),
                                                    ),
                                                  ),
                                              ],
                                              onChanged: (v) =>
                                                  assetType.value = v ?? value,
                                            ),
                                            if (category != value.category)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 6,
                                                ),
                                                child: Text(
                                                  '归类为「${category.label}」，产品类型为「${_typePickerLabel(value)}」',
                                                  style: palette.label(
                                                    size: 11,
                                                    color: palette.text3,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ],
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            // Section 2: Identity & Amount / Position
                            _DialogSectionCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ValueListenableBuilder<AssetType>(
                                    valueListenable: assetType,
                                    builder: (context, type, _) =>
                                        HoldingIdentityFields(
                                          type: type,
                                          name: nameCtrl,
                                          symbol: symbolCtrl,
                                          source: searchSource,
                                        ),
                                  ),
                                  const SizedBox(height: 12),
                                  ValueListenableBuilder<AssetType>(
                                    valueListenable: assetType,
                                    builder: (context, type, _) {
                                      if (type.isAmountBased ||
                                          type == AssetType.liability) {
                                        final isLiability =
                                            type == AssetType.liability;
                                        return Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            TerminalTextField(
                                              controller: balanceCtrl,
                                              label: isLiability
                                                  ? '当前欠款金额'
                                                  : '当前金额',
                                              hint: isLiability
                                                  ? '如 3000'
                                                  : '如 50000',
                                              keyboardType:
                                                  const TextInputType.numberWithOptions(
                                                    decimal: true,
                                                  ),
                                              onChanged: (v) => amount.value =
                                                  double.tryParse(v.trim()) ??
                                                  0,
                                            ),
                                            if (isLiability) ...[
                                              const SizedBox(height: 12),
                                              _CreditCardCycleFields(
                                                statementCtrl: statementDayCtrl,
                                                repaymentCtrl: repaymentDayCtrl,
                                              ),
                                            ],
                                          ],
                                        );
                                      }
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: TerminalTextField(
                                                  controller: quantityCtrl,
                                                  label: switch (type) {
                                                    AssetType.stock => '持有股数',
                                                    AssetType.mutualFund ||
                                                    AssetType.etf ||
                                                    AssetType.bankWealth =>
                                                      '持有份额',
                                                    AssetType.gold => '持有克数',
                                                    _ => '持有数量',
                                                  },
                                                  keyboardType:
                                                      const TextInputType.numberWithOptions(
                                                        decimal: true,
                                                      ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: TerminalTextField(
                                                  controller: costPriceCtrl,
                                                  label: '成本单价',
                                                  keyboardType:
                                                      const TextInputType.numberWithOptions(
                                                        decimal: true,
                                                      ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          ListenableBuilder(
                                            listenable: Listenable.merge([
                                              quantityCtrl,
                                              costPriceCtrl,
                                              currencyCtrl,
                                            ]),
                                            builder: (context, _) {
                                              final q = double.tryParse(
                                                quantityCtrl.text.trim(),
                                              );
                                              final p = double.tryParse(
                                                costPriceCtrl.text.trim(),
                                              );
                                              if (q == null ||
                                                  p == null ||
                                                  q <= 0 ||
                                                  p <= 0) {
                                                return const SizedBox.shrink();
                                              }
                                              final ccy = currencyCtrl.text
                                                  .trim()
                                                  .toUpperCase();
                                              return Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 6,
                                                ),
                                                child: Text(
                                                  '初始投入合计 ${Formats.money(q * p, ccy.isEmpty ? 'CNY' : ccy)}',
                                                  style: palette.mono(
                                                    size: 11,
                                                    color: palette.accent,
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                          if (!type.isMarketLinked) ...[
                                            const SizedBox(height: 12),
                                            latestPriceField(type),
                                          ],
                                        ],
                                      );
                                    },
                                  ),
                                  ValueListenableBuilder<AssetType>(
                                    valueListenable: assetType,
                                    builder: (context, type, _) {
                                      if (type == AssetType.liability ||
                                          fundSources.isEmpty) {
                                        return const SizedBox.shrink();
                                      }
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          const SizedBox(height: 12),
                                          ValueListenableBuilder<int?>(
                                            valueListenable: fundingSourceId,
                                            builder: (context, value, _) =>
                                                DropdownButtonFormField<int?>(
                                                  initialValue: value,
                                                  isExpanded: true,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    color: palette.text1,
                                                  ),
                                                  decoration:
                                                      terminalDecoration(
                                                        '资金来源（可选）',
                                                      ),
                                                  items: [
                                                    const DropdownMenuItem<
                                                      int?
                                                    >(
                                                      value: null,
                                                      child: Text(
                                                        '不选（资金已在该产品中）',
                                                      ),
                                                    ),
                                                    for (final h in fundSources)
                                                      DropdownMenuItem(
                                                        value: h.id,
                                                        child: Text(
                                                          _fundingSourceLabel(
                                                            h,
                                                            hidden: ref.read(
                                                              hideAmountsProvider,
                                                            ),
                                                          ),
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                  ],
                                                  onChanged: (v) =>
                                                      fundingSourceId.value = v,
                                                ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '选择后保存时将自动从该来源赎回对应金额',
                                            style: palette.label(
                                              size: 11,
                                              color: palette.text3,
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            // Section 3: Collapsible More Options without harsh Material borders
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.surface2.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(T.rCard),
                                border: Border.all(color: palette.borderSoft),
                              ),
                              child: ExpansionTile(
                                shape: const Border(),
                                collapsedShape: const Border(),
                                tilePadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                childrenPadding: const EdgeInsets.fromLTRB(
                                  12,
                                  0,
                                  12,
                                  12,
                                ),
                                title: Text(
                                  '更多选项',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: palette.text1,
                                  ),
                                ),
                                maintainState: true,
                                subtitle: ListenableBuilder(
                                  listenable: Listenable.merge([
                                    purchaseDate,
                                    currencyCtrl,
                                    assetType,
                                  ]),
                                  builder: (context, _) {
                                    final date = purchaseDate.value;
                                    final currency = currencyCtrl.text
                                        .trim()
                                        .toUpperCase();
                                    final label =
                                        assetType.value == AssetType.liability
                                        ? '开卡'
                                        : '买入';
                                    return Text(
                                      '${currency.isEmpty ? 'CNY' : currency} · $label ${date == null ? '未设置' : Formats.date(date)}',
                                      style: palette.mono(
                                        size: 11,
                                        color: palette.text3,
                                      ),
                                    );
                                  },
                                ),
                                children: [
                                  ValueListenableBuilder<AssetType>(
                                    valueListenable: assetType,
                                    builder: (context, type, _) =>
                                        type.isMarketLinked
                                        ? latestPriceField(type)
                                        : const SizedBox.shrink(),
                                  ),
                                  ValueListenableBuilder<AssetType>(
                                    valueListenable: assetType,
                                    builder: (context, type, child) =>
                                        Visibility(
                                          visible: type.isAmountBased,
                                          maintainState: true,
                                          child: child!,
                                        ),
                                    child: InvestedProfitField(
                                      amount: amount,
                                      onChanged: (v) => investedResult = v,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  ValueListenableBuilder<AssetType>(
                                    valueListenable: assetType,
                                    builder: (context, type, _) =>
                                        PurchaseDateField(
                                          value: purchaseDate,
                                          label: type == AssetType.liability
                                              ? '开卡日期'
                                              : '买入日期',
                                          daysLabel: type == AssetType.liability
                                              ? '开卡天数（选填，与日期二选一）'
                                              : '持有天数（选填，与日期二选一）',
                                          daysHint: type == AssetType.liability
                                              ? '如 400 = 400 天前开卡'
                                              : '如 400 = 400 天前买入',
                                        ),
                                  ),
                                  const SizedBox(height: 10),
                                  ListenableBuilder(
                                    listenable: Listenable.merge([
                                      assetType,
                                      symbolCtrl,
                                    ]),
                                    builder: (context, _) {
                                      final forexLinked =
                                          assetType.value ==
                                              AssetType.bankWealth &&
                                          isFxCurrencyCode(symbolCtrl.text);
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          TerminalTextField(
                                            controller: currencyCtrl,
                                            label: forexLinked
                                                ? '币种 (ISO 代码) · 汇率联动'
                                                : '币种 (ISO 代码)',
                                            hint: forexLinked
                                                ? '单价将随汇率自动更新（单价=汇率）；币种为标记，市值=数量×汇率'
                                                : '默认人民币 CNY；外币请填 ISO 代码（如 USD），市值将按汇率折算',
                                            onChanged: (v) {
                                              final ccy = v
                                                  .trim()
                                                  .toUpperCase();
                                              final rate = fxRates[ccy];
                                              fxRateCtrl.text =
                                                  (rate == null || rate <= 0)
                                                  ? ''
                                                  : Formats.plainNum(
                                                      rate,
                                                      decimals: 4,
                                                    );
                                            },
                                          ),
                                          ValueListenableBuilder<
                                            TextEditingValue
                                          >(
                                            valueListenable: currencyCtrl,
                                            builder: (context, value, _) {
                                              final ccy = value.text
                                                  .trim()
                                                  .toUpperCase();
                                              if (forexLinked ||
                                                  ccy.isEmpty ||
                                                  ccy == 'CNY') {
                                                return const SizedBox.shrink();
                                              }
                                              return Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 10,
                                                ),
                                                child: TerminalTextField(
                                                  controller: fxRateCtrl,
                                                  label: '买入时汇率（$ccy/CNY）',
                                                  hint:
                                                      (fxRates[ccy] == null ||
                                                          (fxRates[ccy] ?? 0) <=
                                                              0)
                                                      ? '该币种暂无自动汇率，市值将按 1:1 折算；请填写买入时汇率'
                                                      : '默认已填当前汇率，可改为真实买入汇率',
                                                  keyboardType:
                                                      const TextInputType.numberWithOptions(
                                                        decimal: true,
                                                      ),
                                                ),
                                              );
                                            },
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                  const SizedBox(height: 10),
                                  DropdownButtonFormField<String>(
                                    initialValue: riskLevel.value ?? 'auto',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.text1,
                                    ),
                                    decoration: terminalDecoration('风险等级'),
                                    items: [
                                      const DropdownMenuItem(
                                        value: 'auto',
                                        child: Text('自动（按资产类型）'),
                                      ),
                                      for (final r in RiskLevel.values)
                                        DropdownMenuItem(
                                          value: r.storageName,
                                          child: Text(r.label),
                                        ),
                                    ],
                                    onChanged: (v) => riskLevel.value =
                                        v == 'auto' ? null : v,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Divider(height: 1, color: palette.borderSoft),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving
                                ? null
                                : () => Navigator.pop(context),
                            child: const Text('取消'),
                          ),
                          const SizedBox(width: 8),
                          ValueListenableBuilder<bool>(
                            valueListenable: saving,
                            builder: (context, isSaving, _) => FilledButton(
                              onPressed: isSaving
                                  ? null
                                  : () async {
            if (saving.value) return;
            final name = nameCtrl.text.trim();
            var type = assetType.value;
            final isAmount = type.isAmountBased || type == AssetType.liability;
            final qty = double.tryParse((isAmount ? balanceCtrl : quantityCtrl).text.trim());
            final invested = isAmount ? null : double.tryParse(costPriceCtrl.text.trim());
            if (name.isEmpty ||
                qty == null ||
                !qty.isFinite ||
                qty < 0 ||
                (!isAmount &&
                    (invested == null || !invested.isFinite || invested < 0))) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(isAmount
                      ? '请填写名称和非负当前金额'
                      : '请填写名称、非负数量和非负成本单价'),
                ),
              );
              return;
            }
            if (name.length > 64) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('持仓名称不能超过 64 个字符')),
              );
              return;
            }
            CreditCardCycle? cardCycle;
            if (type == AssetType.liability) {
              final stmtDay = int.tryParse(statementDayCtrl.text.trim());
              final repayDay = int.tryParse(repaymentDayCtrl.text.trim());
              if (stmtDay == null ||
                  stmtDay < 1 ||
                  stmtDay > 31 ||
                  repayDay == null ||
                  repayDay < 1 ||
                  repayDay > 31) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('请填写有效的账单日和还款日（1–31）'),
                  ),
                );
                return;
              }
              cardCycle = CreditCardCycle(
                statementDay: stmtDay,
                repaymentDay: repayDay,
              );
            }
            final dao = ref.read(daoProvider);
            var symbol = !isAmount && symbolCtrl.text.trim().isNotEmpty
                ? symbolCtrl.text.trim()
                : type.defaultSymbol;
            // Auto-prefix bare 6-digit A-share/ETF codes (5/6 -> sh, 0/1/3 -> sz).
            if (type == AssetType.stock || type == AssetType.etf) {
              symbol = symbol == null ? null : stockSymbolForEntry(symbol);
            }
            if (type == AssetType.mutualFund && symbol != null) {
              final exchangeSymbol = exchangeFundSymbol(symbol);
              if (exchangeSymbol != null) {
                type = AssetType.etf;
                symbol = exchangeSymbol;
              }
            }
            final hasSymbol = symbol != null && symbol.isNotEmpty;
            // Only persist the category when it differs from the type's
            // natural one: an override equal to the default is noise, and
            // storing it would pin the category against a later type change.
            final pickedCategory = categoryOverride.value;
            final Value<String?> categoryOverrideValue =
                (type == AssetType.liability ||
                        pickedCategory == null ||
                        pickedCategory == type.category)
                    ? const Value<String?>.absent()
                    : Value(pickedCategory.storageName);
            // `forex` means "priced by a currency rate" — only a
            // 银行理财 whose *code* is a currency (e.g. USD) qualifies.
            // A product code (Y05A9W10006A) has no live quote: it is a
            // manual holding that converts by FX like any other foreign one.
            final marketSource = switch (type) {
              AssetType.stock || AssetType.etf => 'sina',
              AssetType.mutualFund => 'eastmoney',
              AssetType.gold => 'sge',
              AssetType.crypto => 'coingecko',
              AssetType.bankWealth when isFxCurrencyCode(symbol) => 'forex',
              _ => 'manual',
            };
            final rateLinked =
                marketSource == 'forex' && isFxCurrencyCode(symbol);
            final userPrice = isAmount ? null : double.tryParse(latestPriceCtrl.text.trim());
            // Currency is a free label even for FX-linked holdings (the
            // rate lives in the unit price); everything else takes the
            // user-chosen currency so USD holdings stay USD.
            final finalCurrency = currencyCtrl.text.trim().toUpperCase().isEmpty
                ? 'CNY'
                : currencyCtrl.text.trim().toUpperCase();
            // Funding source: redeem from an existing holding to fund this
            // new one. Validated before creation so a mismatch never
            // leaves a half state.
            int? redemptionSourceId;
            double redemptionAmount = 0;
            final selectedSource =
                type == AssetType.liability ? null : fundingSourceId.value;
            if (selectedSource != null) {
              for (final h in holdings) {
                if (h.id != selectedSource) continue;
                final st = AssetType.fromStorage(h.assetType);
                if (st == AssetType.liability) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('负债不能作为资金来源')),
                    );
                  }
                  return;
                }
                redemptionAmount = isAmount
                    ? qty
                    : qty * (invested ?? 0);
                if (h.currency != finalCurrency) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('资金来源「${h.name}」币种与持仓币种不一致'),
                      ),
                    );
                  }
                  return;
                }
                redemptionSourceId = h.id;
                break;
              }
            }
            final transactionService = ref.read(transactionServiceProvider);
            final marketService = ref.read(marketServiceProvider);
            final fx = double.tryParse(fxRateCtrl.text.trim());
            final draft = HoldingsCompanion.insert(
                accountId: accountId,
                name: name,
                assetType: type.storageName,
                marketSource: Value(marketSource),
                categoryOverride: categoryOverrideValue,
                symbol: hasSymbol ? Value(symbol) : const Value.absent(),
                quantity: Value(qty),
                costPrice: Value(isAmount
                    ? (type.isAmountBased
                        ? (investedResult ?? qty)
                        : 1) // liability: unit price 1, cost = balance
                    : (invested ?? 0)),
                // Record whether the user actually typed a principal: an
                // explicit 0 is a real (zero) cost — the whole balance is
                // gain — while a blank field stays "unrecorded" and falls
                // back to the balance (no fabricated profit).
                costRecorded: Value(isAmount
                    ? (type.isAmountBased ? investedResult != null : true)
                    : invested != null),
                latestPrice: Value(isAmount ? 1 : (userPrice ?? 0)),
                manualNavHistory: type == AssetType.bankWealth && !rateLinked &&
                        userPrice != null && userPrice.isFinite && userPrice > 0
                    ? Value(encodeNavHistory({todayKey(): userPrice}))
                    : const Value.absent(),
                costFxRate:
                    finalCurrency != 'CNY' && !rateLinked && fx != null && fx > 0
                        ? Value(fx)
                        : const Value.absent(),
                purchaseDate: Value(purchaseDate.value),
                riskLevel: riskLevel.value == null
                    ? const Value.absent()
                    : Value(riskLevel.value),
                currency: Value(finalCurrency),
                note: cardCycle == null
                    ? const Value.absent()
                    : Value(formatCreditCardNote(cardCycle)),
              );
            int createdId;
            saving.value = true;
            try {
              createdId = await transactionService.createHolding(
                draft,
                redemptionSourceId: redemptionSourceId,
                redemptionAmount: redemptionAmount,
                price: isAmount ? null : invested,
              );
            } catch (error) {
              if (!context.mounted) return;
              final message = error is ArgumentError
                  ? error.message
                  : '请重试';
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('保存失败：$message')),
              );
              saving.value = false;
              return;
            }
            if (dialogContext.mounted &&
                ModalRoute.of(dialogContext)?.isCurrent == true) {
              Navigator.pop(dialogContext);
            }
            // Refresh today's snapshot immediately for same-day holdings so
            // Overview & Earnings Calendar stay aligned without forcing a
            // manual historical rebuild.
            await ref
                .read(snapshotServiceProvider)
                .ensureTodaySnapshot(force: true);

            // Auto-fetch the latest price for holdings that actually have a
            // live source, unless the user already entered one.
            //
            // The guard is deliberately not `marketSource != 'manual'`: a
            // 银行理财 records `forex` merely as its "priced by hand" marker,
            // so a *product* code passed that test and every save fired a
            // request that could only fail, popping「自动获取净值失败」. An
            // FX-linked one (its code *is* a currency) really is live-priced
            // and keeps refreshing.
            if (hasSymbol) {
              final created = await dao.getHolding(createdId);
              final refreshable = created != null &&
                  (AssetType.fromStorage(created.assetType).isMarketLinked ||
                      isFxLinked(created));
              if (refreshable) {
                final quote = await marketService.refreshHolding(created);
                if (quote != null) {
                  await ref
                      .read(snapshotServiceProvider)
                      .ensureTodaySnapshot(force: true);
                }
                if (messenger?.mounted != true) return;
                messenger!.showSnackBar(
                  quote != null
                      ? SnackBar(
                          content: Text(
                              '已自动获取最新净值：${Formats.smartNum(quote.price)}'),
                        )
                      : const SnackBar(
                          content: Text('自动获取净值失败：请检查行情代码，'
                              '或稍后在持仓页点 ⚡ 刷新'),
                        ),
                );
              }
            }
          },
                              child: Text(isSaving ? '保存中…' : '保存'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
  // Wait for the dialog's exit animation to finish before releasing the
  // controllers: otherwise a rebuild during the animation accesses an
  // already-disposed controller (crashes the save flow).
  await Future<void>.delayed(const Duration(milliseconds: 350));
  nameCtrl.dispose();
  symbolCtrl.dispose();
  quantityCtrl.dispose();
  balanceCtrl.dispose();
  costPriceCtrl.dispose();
  latestPriceCtrl.dispose();
  currencyCtrl.dispose();
  fxRateCtrl.dispose();
  statementDayCtrl.dispose();
  repaymentDayCtrl.dispose();
  saving.dispose();
}

Future<void> showUpdatePriceDialog(
  BuildContext context,
  WidgetRef ref,
  HoldingRow holding,
) async {
  if (hasManualNav(holding)) {
    await showRecordBankNavDialog(context, ref, holding);
    return;
  }
  final hidden = ref.read(hideAmountsProvider);
  final priceText =
      holding.latestPrice > 0 ? Formats.plainNum(holding.latestPrice) : '';
  final priceCtrl = TextEditingController(text: priceText);
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setState) {
        final p = dialogContext.palette;
        final parsed = double.tryParse(priceCtrl.text.trim());
        final hasDelta =
            parsed != null &&
            parsed.isFinite &&
            parsed > 0 &&
            holding.latestPrice > 0 &&
            (parsed - holding.latestPrice).abs() >= 1e-8;
        final valueDelta = hasDelta
            ? (parsed - holding.latestPrice) * holding.quantity
            : null;
        return ModernDialog(
          icon: Icons.update,
          iconColor: p.accent,
          title: '更新单价',
          subtitle: holding.name,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DialogSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TerminalTextField(
                      controller: priceCtrl,
                      label: '最新单价',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      autofocus: true,
                      onChanged: (_) => setState(() => error = null),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 6),
                      Text(error!, style: p.label(size: 11.5, color: p.up)),
                    ] else if (valueDelta != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text(
                            '预计市值变动',
                            style: p.label(size: 11.5, color: p.text3),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              hidden
                                  ? Formats.masked()
                                  : '${valueDelta >= 0 ? '+' : ''}${Formats.amount(valueDelta)} ${holding.currency}',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: p.mono(
                                size: 12,
                                weight: FontWeight.w600,
                                color: p.changeColor(valueDelta),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final price = double.tryParse(priceCtrl.text.trim());
                if (price == null || !price.isFinite || price <= 0) {
                  setState(() => error = '请输入大于 0 的单价');
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
    ),
  );
  if (ok == true) {
    final price = double.tryParse(priceCtrl.text.trim());
    // The prefill is a rounded display form, so only write when the text was
    // actually edited — otherwise saving would round the stored price.
    if (priceCtrl.text.trim() != priceText && price != null && price > 0) {
      await ref
          .read(daoProvider)
          .updateHoldingPrice(holding.id, price, bumpUpdatedAt: true);
      await ref
          .read(snapshotServiceProvider)
          .ensureTodaySnapshot(force: true)
          .catchError((_) {});
    }
  }
  await Future<void>.delayed(const Duration(milliseconds: 350));
  priceCtrl.dispose();
}

Future<void> showRecordBankNavDialog(
  BuildContext context,
  WidgetRef ref,
  HoldingRow holding,
) async {
  final dao = ref.read(daoProvider);
  final hidden = ref.read(hideAmountsProvider);
  final today = DateUtils.dateOnly(DateTime.now());
  final yesterday = DateTime(today.year, today.month, today.day - 1);
  final history = HistoryPriceLookup(
    decodeNavHistory(holding.manualNavHistory),
  );
  String prefill(DateTime date) {
    final recorded = history.priceOnOrBefore(todayKey(date));
    if (recorded != null) return recorded.toString();
    final latest = holding.latestPrice;
    if (date == today && latest.isFinite && latest > 0) {
      return latest.toString();
    }
    return '';
  }

  var day = today;
  var saving = false;
  var syncLatestOnPastDay = false;
  String? error;
  final controller = TextEditingController(text: prefill(day));
  var confirmingDiscard = false;

  Future<void> closeEditor(BuildContext context) async {
    if (saving || confirmingDiscard) return;
    if (controller.text.trim() != prefill(day)) {
      confirmingDiscard = true;
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => ModernDialog(
          icon: Icons.warning_amber_rounded,
          iconColor: dialogContext.palette.warning,
          title: '放弃本次净值修改？',
          body: Text(
            '当前输入的单位净值尚未保存，关闭后修改将丢失。',
            style: dialogContext.palette.label(
              size: 13,
              color: dialogContext.palette.text2,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('放弃修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('继续编辑'),
            ),
          ],
        ),
      );
      confirmingDiscard = false;
      if (discard != true || !context.mounted) return;
    }
    Navigator.pop(context);
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setState) {
        final p = dialogContext.palette;
        final parsed = double.tryParse(controller.text.trim());
        final updatesCurrentPrice = day == today || syncLatestOnPastDay;
        final hasDelta =
            updatesCurrentPrice &&
            parsed != null &&
            parsed.isFinite &&
            parsed > 0 &&
            holding.latestPrice > 0 &&
            (parsed - holding.latestPrice).abs() >= 1e-8;
        final valueDelta = hasDelta
            ? (parsed - holding.latestPrice) * holding.quantity
            : null;
        final pctDelta = hasDelta
            ? (parsed - holding.latestPrice) / holding.latestPrice
            : null;

        void switchDay(DateTime selected) {
          setState(() {
            if (selected != day) controller.text = prefill(selected);
            day = selected;
            syncLatestOnPastDay = false;
            error = null;
          });
        }

        return PopScope(
          // Check the live input on dismissal, even before the next frame.
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) closeEditor(dialogContext);
          },
          child: ModernDialog(
            icon: Icons.show_chart,
            iconColor: p.accent,
            title: '记录单位净值',
            subtitle: holding.name,
            closeDisabled: saving,
            onClose: () => closeEditor(dialogContext),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DialogSectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '净值日期',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: p.text2,
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                            ),
                            onPressed: saving
                                ? null
                                : () async {
                                    final selected = await showDatePicker(
                                      context: dialogContext,
                                      initialDate: day,
                                      firstDate: DateTime(1990),
                                      lastDate: today,
                                    );
                                    if (selected == null ||
                                        !dialogContext.mounted) {
                                      return;
                                    }
                                    switchDay(DateUtils.dateOnly(selected));
                                  },
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 14,
                            ),
                            label: Text(Formats.date(day)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('今天'),
                            selected: day == today,
                            visualDensity: VisualDensity.compact,
                            onSelected: saving
                                ? null
                                : (_) => switchDay(today),
                          ),
                          ChoiceChip(
                            label: const Text('昨天'),
                            selected: day == yesterday,
                            visualDensity: VisualDensity.compact,
                            onSelected: saving
                                ? null
                                : (_) => switchDay(yesterday),
                          ),
                        ],
                      ),
                      const SizedBox(height: T.s3),
                      TerminalTextField(
                        controller: controller,
                        label: '单位净值',
                        enabled: !saving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() => error = null),
                      ),
                      if (day != today) ...[
                        const SizedBox(height: 8),
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: saving
                              ? null
                              : () => setState(
                                  () => syncLatestOnPastDay =
                                      !syncLatestOnPastDay,
                                ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: Checkbox(
                                  value: syncLatestOnPastDay,
                                  onChanged: saving
                                      ? null
                                      : (v) => setState(
                                          () =>
                                              syncLatestOnPastDay = v ?? false,
                                        ),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '同时更新为当前最新单价（适合 T+1 昨日净值）',
                                  style: p.label(size: 11.5, color: p.text2),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (valueDelta != null) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Text(
                              '预计市值变动',
                              style: p.label(size: 11.5, color: p.text3),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${pctDelta != null ? '${pctDelta >= 0 ? '+' : ''}${Formats.pct(pctDelta)} · ' : ''}'
                                '${hidden ? Formats.masked() : '${valueDelta >= 0 ? '+' : ''}${Formats.amount(valueDelta)}'}',
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: p.mono(
                                  size: 12,
                                  weight: FontWeight.w600,
                                  color: p.changeColor(valueDelta),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        error ??
                            (day == today
                                ? '保存今天的净值会同时更新最新单价并刷新今日快照。'
                                : '补录历史日期净值不会自动改写今日单价，除非勾选上方选项。'),
                        style: p.label(
                          size: 11.5,
                          color: error == null ? p.text3 : p.up,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => closeEditor(dialogContext),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final value = double.tryParse(controller.text.trim());
                        if (value == null || !value.isFinite || value <= 0) {
                          setState(() => error = '请输入大于 0 的单位净值');
                          return;
                        }
                        setState(() {
                          saving = true;
                          error = null;
                        });
                        final updateLatest =
                            day == today ? true : syncLatestOnPastDay;
                        try {
                          await dao.recordManualNav(
                            holding.id,
                            day,
                            value,
                            updateLatestPrice: updateLatest,
                          );
                          if (updateLatest) {
                            await ref
                                .read(snapshotServiceProvider)
                                .ensureTodaySnapshot(force: true)
                                .catchError((_) {});
                          }
                        } catch (_) {
                          if (dialogContext.mounted) {
                            setState(() {
                              saving = false;
                              error = '保存失败，请重试';
                            });
                          }
                          return;
                        }
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                      },
                child: Text(saving ? '保存中…' : '保存'),
              ),
            ],
          ),
        );
      },
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 350));
  controller.dispose();
}

Future<void> showEditHoldingDialog(
  BuildContext context,
  WidgetRef ref,
  HoldingRow holding,
) async {
  final accounts = await ref.read(accountsProvider.future);
  if (!context.mounted) return;
  // Current FX rates for pre-filling the purchase-rate field.
  final fxRates = await ref.read(cnyRatesProvider.future);
  if (!context.mounted) return;
  final searchSource = ref.read(securitySearchSourceProvider);
  final initialType = AssetType.fromStorage(holding.assetType);
  // A storage name this version does not know (e.g. synced from a newer
  // release): display it and keep it unchanged on save — silently
  // rewriting it to the fallback type (cash) would corrupt the row and
  // propagate the damage to every other device via sync.
  final unknownType =
      !AssetType.values.any((t) => t.storageName == holding.assetType);
  final typeNotifier = ValueNotifier<AssetType>(initialType);
  final accountIdNotifier = ValueNotifier<int>(holding.accountId);
  final validRiskLevel = RiskLevel.fromStorage(holding.riskLevel)?.storageName;
  final riskLevelNotifier = ValueNotifier<String?>(validRiskLevel);
  var riskLevelEdited = false;
  // Manual allocation-category override; null = follow the asset type.
  final categoryNotifier = ValueNotifier<AssetCategory?>(
    AssetCategory.fromStorageOrNull(holding.categoryOverride),
  );
  final nameCtrl = TextEditingController(text: holding.name);
  final symbolCtrl = TextEditingController(text: holding.symbol ?? '');
  // Prefill with the rounded DISPLAY form; the exact stored double is kept
  // and reused on save while the field is untouched (see _parseEditable).
  final quantityText = Formats.plainNum(holding.quantity);
  final costText = Formats.plainNum(holding.costPrice);
  final priceText = Formats.plainNum(holding.latestPrice);
  // Rate uses 4 decimals (an FX rate is a conversion factor, and small-unit
  // currencies lose too much at 3); matches the markets page convention.
  final fxText = holding.costFxRate == null
      ? ''
      : Formats.plainNum(holding.costFxRate!, decimals: 4);
  final quantityCtrl = TextEditingController(text: quantityText);
  final costCtrl = TextEditingController(text: costText);
  final priceCtrl = TextEditingController(text: priceText);
  final currencyCtrl = TextEditingController(text: holding.currency);
  final fxRateCtrl = TextEditingController(text: fxText);
  final existingCycle = parseCreditCardCycle(holding.note, name: holding.name);
  final existingStmt =
      existingCycle?.statementDay ??
      parseStatementDay(holding.note) ??
      parseStatementDay(holding.name);
  final existingRepay =
      existingCycle?.repaymentDay ??
      parseRepaymentDay(holding.note) ??
      parseRepaymentDay(holding.name);
  final statementDayCtrl = TextEditingController(
    text: existingStmt == null ? '' : '$existingStmt',
  );
  final repaymentDayCtrl = TextEditingController(
    text: existingRepay == null ? '' : '$existingRepay',
  );
  final noteCtrl = TextEditingController(
    text: existingCycle != null
        ? stripCreditCardNote(holding.note)
        : (holding.note ?? ''),
  );
  final purchaseDate = ValueNotifier<DateTime?>(
    holding.purchaseDate ?? holding.createdAt,
  );
  final amount = ValueNotifier<double>(holding.quantity);
  double? investedResult =
      initialType.isAmountBased ? (holding.costRecorded ? holding.costPrice : null) : null;

  // --- Type-switch semantic conversion (see holding_type_conversion.dart) ---
  // 金额型（现金/银行存款/活期理财）与份额型在 quantity/costPrice/latestPrice
  // 三列里存着不同的含义：金额型 = 余额 / 累计投入 / 恒 1；份额型 = 份额 /
  // 单位成本 / 净值。跨过这条边界时必须换算，否则「银行存款 50000 → 银行理财」
  // 会把 50000 元余额变成 50000 元/份的单位成本，持仓直接报出 25 亿巨亏
  // （见 type_switch_regression_test）。
  //
  // [conversionNotice] 描述最近一次跨金额性换算的结果（null = 未发生），在
  // 对话框内联显示；[conversionCount] 用于以新 principal 重挂载
  // InvestedProfitField（其内部状态无法从外部改写）。
  String? conversionNotice;
  var conversionCount = 0;
  var fieldsConverted = false;
  var currentCostRecorded = holding.costRecorded;
  String? validationError;

  void applyTypeSwitch(AssetType next) {
    final prev = typeNotifier.value;
    final prevBalance = prev.isAmountBased || prev == AssetType.liability;
    final nextBalance = next.isAmountBased || next == AssetType.liability;
    final cross =
        prevBalance != nextBalance ||
        (prev == AssetType.liability) != (next == AssetType.liability);
    typeNotifier.value = next;
    if (!cross) return;
    final qty = double.tryParse(quantityCtrl.text.trim());
    if (prev == AssetType.liability && next.isAmountBased) {
      if (qty == null) {
        conversionNotice = '类型已切换为「${next.label}」：请填写当前金额';
        return;
      }
      amount.value = qty;
      investedResult = null;
      currentCostRecorded = false;
      costCtrl.text = _plainNum(qty);
      priceCtrl.text = '1';
      fieldsConverted = true;
      conversionCount++;
      conversionNotice = '类型已切换为「${next.label}」：请核对当前金额与累计投入';
      return;
    }
    if (prev.isAmountBased && next == AssetType.liability) {
      investedResult = null;
      currentCostRecorded = true;
      costCtrl.text = '1';
      priceCtrl.text = '1';
      fieldsConverted = true;
      conversionNotice = '类型已切换为「${next.label}」：请核对当前欠款金额';
      return;
    }
    if (!prevBalance && next == AssetType.liability) {
      final price = double.tryParse(priceCtrl.text.trim());
      if (qty != null && price != null && qty.isFinite && price.isFinite && price > 0) {
        quantityCtrl.text = _plainNum(qty * price);
      }
      investedResult = null;
      currentCostRecorded = true;
      costCtrl.text = '1';
      priceCtrl.text = '1';
      fieldsConverted = true;
      conversionNotice = '类型已切换为「${next.label}」：已按当前市值折算欠款金额，请核对';
      return;
    }
    if (prev == AssetType.liability && !nextBalance) {
      investedResult = null;
      currentCostRecorded = false;
      costCtrl.text = '1';
      priceCtrl.text = '1';
      fieldsConverted = true;
      conversionNotice = '类型已切换为「${next.label}」：请核对份额、成本单价与最新净值';
      return;
    }
    final double? cost;
    final double? price;
    final bool effectiveRecorded;
    if (prev.isAmountBased) {
      cost = investedResult ?? qty;
      price = 1.0;
      effectiveRecorded = investedResult != null;
    } else {
      cost = double.tryParse(costCtrl.text.trim());
      price = double.tryParse(priceCtrl.text.trim());
      effectiveRecorded = currentCostRecorded;
    }
    if (qty == null || cost == null || price == null) {
      conversionNotice = '类型已切换为「${next.label}」：请按新类型的含义填写数量、成本与净值';
      return;
    }
    final conv = convertHoldingTypeSemantics(
      from: prev,
      to: next,
      quantity: qty,
      costPrice: cost,
      latestPrice: price,
      costRecorded: effectiveRecorded,
    );
    if (conv == null) {
      conversionNotice =
          '类型已切换为「${next.label}」，但当前数值无法可靠换算：请手动按新类型的含义填写字段';
      return;
    }
    quantityCtrl.text = _plainNum(conv.quantity);
    fieldsConverted = true;
    if (next.isAmountBased) {
      // 份额 × 净值 → 余额（市值）、份额 × 单位成本 → 累计投入。
      investedResult = conv.costPrice;
      costCtrl.text = _plainNum(conv.costPrice);
      priceCtrl.text = '1';
      currentCostRecorded = true;
      amount.value = conv.quantity;
      conversionCount++;
      conversionNotice = '已按「${next.label}」口径自动换算：当前金额 ${_plainNum(conv.quantity)}、'
          '累计投入 ${_plainNum(conv.costPrice)}，请核对';
    } else {
      // 余额 → 份额（净值 1 时数字不变）、累计投入 ÷ 份额 → 单位成本。
      costCtrl.text = _plainNum(conv.costPrice);
      priceCtrl.text = _plainNum(conv.latestPrice);
      investedResult = null;
      currentCostRecorded = true;
      conversionNotice = '已按「${next.label}」口径自动换算：份额 ${_plainNum(conv.quantity)}、'
          '成本单价 ${_plainNum(conv.costPrice)}、净值 ${_plainNum(conv.latestPrice)}（请填写真实净值）';
    }
  }

  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final palette = context.palette;
        final type = typeNotifier.value;
        final isAmountBased = type.isAmountBased;
        final isAmount = isAmountBased || type == AssetType.liability;
        final isLiability = type == AssetType.liability;
        final cat = categoryNotifier.value ?? type.category;
        final headerColor = isLiability
            ? palette.warning
            : palette.dataColor(cat.color);
        final headerIcon = isLiability
            ? Icons.credit_card_outlined
            : cat.icon;
        final symbolTag = symbolCtrl.text.trim();
        final headerSubtitle = isLiability
            ? '负债 · 账单日与免息期配置'
            : symbolTag.isNotEmpty
            ? '${type.label} · ${symbolTag.toUpperCase()}'
            : '${type.label} · ${cat.label}';

        return ModernDialog(
          icon: headerIcon,
          iconColor: headerColor,
          title: '编辑持仓',
          subtitle: headerSubtitle,
          onClose: () => Navigator.pop(context, false),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Section 1: Core identity (name, account, type, symbol)
              DialogSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TerminalTextField(controller: nameCtrl, label: '名称'),
                    const SizedBox(height: 12),
                    ValueListenableBuilder<int>(
                      valueListenable: accountIdNotifier,
                      builder: (context, accountId, _) =>
                          DropdownButtonFormField<int>(
                        initialValue: accountId,
                        isExpanded: true,
                        style: TextStyle(fontSize: 13, color: palette.text1),
                        decoration: terminalDecoration('所属账户'),
                        items: [
                          for (final a in accounts)
                            DropdownMenuItem(
                              value: a.id,
                              child: Text(
                                a.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setState(() => accountIdNotifier.value = v);
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (unknownType)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '⚠️ 持仓类型「${holding.assetType}」来自更新版本的 App，'
                          '当前版本无法识别。已锁定类型，以免保存时数据被降级。',
                          style: palette.label(
                            size: 11.5,
                            color: palette.warning,
                          ),
                        ),
                      ),
                    DropdownButtonFormField<AssetType>(
                      initialValue: type,
                      isExpanded: true,
                      style: TextStyle(fontSize: 13, color: palette.text1),
                      decoration: terminalDecoration('资产类型'),
                      items: [
                        for (final t in AssetType.values)
                          DropdownMenuItem(value: t, child: Text(t.label)),
                      ],
                      onChanged: unknownType
                          ? null
                          : (v) {
                              if (v != null) {
                                setState(() => applyTypeSwitch(v));
                              }
                            },
                    ),
                    if (conversionNotice != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '⚠️ $conversionNotice',
                          style: palette.label(
                            size: 11.5,
                            color: palette.warning,
                          ),
                        ),
                      ),
                    if (!isAmount) ...[
                      const SizedBox(height: 12),
                      HoldingSymbolLookupField(
                        type: type,
                        symbol: symbolCtrl,
                        name: nameCtrl,
                        source: searchSource,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              // Section 2: Quantity / Prices / Balance / Credit card cycle
              DialogSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TerminalTextField(
                      controller: quantityCtrl,
                      label: isLiability
                          ? '当前欠款金额'
                          : (isAmount ? '当前金额' : '数量 / 份额 / 克数'),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      onChanged: (v) {
                        if (isAmount) {
                          amount.value = double.tryParse(v.trim()) ?? 0;
                        }
                      },
                    ),
                    if (isLiability) ...[
                      const SizedBox(height: 12),
                      _CreditCardCycleFields(
                        statementCtrl: statementDayCtrl,
                        repaymentCtrl: repaymentDayCtrl,
                      ),
                    ],
                    if (isAmountBased) ...[
                      const SizedBox(height: 12),
                      InvestedProfitField(
                        // Remount on every conversion so the field re-reads the
                        // converted principal (its controllers are internal).
                        key: ValueKey('invested-$conversionCount'),
                        amount: amount,
                        initialInvested: investedResult,
                        onChanged: (v) => investedResult = v,
                      ),
                    ] else if (!isLiability) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TerminalTextField(
                              controller: costCtrl,
                              label: '成本单价',
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TerminalTextField(
                              controller: priceCtrl,
                              label: '最新单价',
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                            ),
                          ),
                        ],
                      ),
                      ListenableBuilder(
                        listenable: Listenable.merge([
                          quantityCtrl,
                          costCtrl,
                          priceCtrl,
                          currencyCtrl,
                        ]),
                        builder: (context, _) {
                          final q = double.tryParse(quantityCtrl.text.trim());
                          final c = double.tryParse(costCtrl.text.trim());
                          final p = double.tryParse(priceCtrl.text.trim());
                          if (q == null ||
                              p == null ||
                              !q.isFinite ||
                              !p.isFinite ||
                              q <= 0 ||
                              p <= 0) {
                            return const SizedBox.shrink();
                          }
                          final mv = q * p;
                          final ccy = currencyCtrl.text.trim().toUpperCase();
                          final effectiveCcy = ccy.isEmpty ? 'CNY' : ccy;
                          final hasCost = c != null && c.isFinite && c > 0;
                          final pnl = hasCost ? mv - q * c : null;
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Wrap(
                              spacing: 10,
                              runSpacing: 4,
                              children: [
                                Text(
                                  '市值 ${Formats.money(mv, effectiveCcy)}',
                                  style: palette.mono(
                                    size: 11.5,
                                    color: palette.text2,
                                  ),
                                ),
                                if (pnl != null)
                                  Text(
                                    '浮盈 ${pnl >= 0 ? '+' : '-'}${Formats.money(pnl.abs(), effectiveCcy)}',
                                    style: palette.mono(
                                      size: 11.5,
                                      weight: FontWeight.w600,
                                      color: palette.changeColor(pnl),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              // Section 3: Allocation classification, date, currency & note
              DialogSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!isLiability) ...[
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue:
                                  categoryNotifier.value?.storageName ?? 'auto',
                              isExpanded: true,
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.text1,
                              ),
                              decoration: terminalDecoration('配置归类'),
                              items: [
                                const DropdownMenuItem(
                                  value: 'auto',
                                  child: Text(
                                    '自动（按资产类型）',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                for (final c in AssetCategory.values)
                                  DropdownMenuItem(
                                    value: c.storageName,
                                    child: Text(
                                      c.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) => setState(() {
                                categoryNotifier.value = v == 'auto'
                                    ? null
                                    : AssetCategory.fromStorageOrNull(v);
                              }),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: ValueKey(
                                'risk-asset-${riskLevelNotifier.value ?? 'auto'}',
                              ),
                              initialValue: riskLevelNotifier.value ?? 'auto',
                              isExpanded: true,
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.text1,
                              ),
                              decoration: terminalDecoration('风险等级'),
                              items: [
                                const DropdownMenuItem(
                                  value: 'auto',
                                  child: Text(
                                    '自动（按资产类型）',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                for (final r in RiskLevel.values)
                                  DropdownMenuItem(
                                    value: r.storageName,
                                    child: Text(
                                      r.label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) => setState(() {
                                riskLevelEdited = true;
                                riskLevelNotifier.value =
                                    v == 'auto' ? null : v;
                              }),
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '决定资产配置、配置比例告警与品类筛选里的归类。'
                          '黄金ETF / 商品ETF 等请在此指定标的归类。',
                          style: palette.label(size: 11, color: palette.text3),
                        ),
                      ),
                    ] else
                      DropdownButtonFormField<String>(
                        key: ValueKey(
                          'risk-debt-${riskLevelNotifier.value ?? 'auto'}',
                        ),
                        initialValue: riskLevelNotifier.value ?? 'auto',
                        isExpanded: true,
                        style: TextStyle(fontSize: 13, color: palette.text1),
                        decoration: terminalDecoration('风险等级'),
                        items: [
                          const DropdownMenuItem(
                            value: 'auto',
                            child: Text('自动（按资产类型）'),
                          ),
                          for (final r in RiskLevel.values)
                            DropdownMenuItem(
                              value: r.storageName,
                              child: Text(r.label),
                            ),
                        ],
                        onChanged: (v) => setState(() {
                          riskLevelEdited = true;
                          riskLevelNotifier.value = v == 'auto' ? null : v;
                        }),
                      ),
                    const SizedBox(height: 12),
                    PurchaseDateField(
                      value: purchaseDate,
                      label: type == AssetType.liability ? '开卡日期' : '买入日期',
                      daysLabel: type == AssetType.liability
                          ? '开卡天数（选填，与日期二选一）'
                          : '持有天数（选填，与日期二选一）',
                      daysHint: type == AssetType.liability
                          ? '如 400 = 400 天前开卡'
                          : '如 400 = 400 天前买入',
                    ),
                    const SizedBox(height: 12),
                    // Rate-linked bank wealth (the *code* is a currency, e.g.
                    // USD) embeds the live rate in its unit price, so the
                    // currency field is a free label — always editable, no
                    // forced CNY, and switching it never needs number
                    // conversion (the quantity is the foreign amount already).
                    // A product code (Y05A9W10006A) is NOT rate-linked: it is an
                    // ordinary foreign-currency holding that converts by FX.
                    ListenableBuilder(
                      listenable: Listenable.merge([
                        typeNotifier,
                        symbolCtrl,
                        currencyCtrl,
                      ]),
                      builder: (context, _) {
                        final forexLinked =
                            typeNotifier.value == AssetType.bankWealth &&
                            isFxCurrencyCode(symbolCtrl.text);
                        final ccy = currencyCtrl.text.trim().toUpperCase();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TerminalTextField(
                              controller: currencyCtrl,
                              label: forexLinked
                                  ? '币种 (ISO 代码) · 汇率联动'
                                  : '币种 (ISO 代码)',
                              hint: forexLinked
                                  ? '单价将随汇率自动更新（单价=汇率）；币种为标记，市值=数量×汇率'
                                  : '默认人民币 CNY；外币请填 ISO 代码（如 USD），市值将按汇率折算',
                              onChanged: (v) {
                                final nextCcy = v.trim().toUpperCase();
                                final rate = fxRates[nextCcy];
                                fxRateCtrl.text = (rate == null || rate <= 0)
                                    ? ''
                                    : Formats.plainNum(rate, decimals: 4);
                              },
                            ),
                            if (!forexLinked && ccy.isNotEmpty && ccy != 'CNY')
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: TerminalTextField(
                                  controller: fxRateCtrl,
                                  label: '买入时汇率（$ccy/CNY）',
                                  hint:
                                      (fxRates[ccy] == null ||
                                          (fxRates[ccy] ?? 0) <= 0)
                                      ? '该币种暂无自动汇率，市值将按 1:1 折算；请填写买入时汇率'
                                      : '默认已填当前汇率，可改为真实买入汇率',
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                ),
                              ),
                            if (!forexLinked &&
                                ccy.isNotEmpty &&
                                ccy != holding.currency.toUpperCase()) ...[
                              const SizedBox(height: 8),
                              Text(
                                '⚠️ 仅切换币种标签：数量 / 成本单价 / 最新净值不会自动换算，'
                                '请确认这些字段已按新币种填写',
                                style: palette.label(
                                  size: 11.5,
                                  color: palette.warning,
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    TerminalTextField(controller: noteCtrl, label: '备注'),
                  ],
                ),
              ),
              if (validationError != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: palette.up.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(T.rInput),
                    border: Border.all(
                      color: palette.up.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Text(
                    validationError!,
                    style: palette.label(size: 12, color: palette.up),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().length > 64) {
                  setState(() => validationError = '持仓名称不能超过 64 个字符');
                  return;
                }
                final balance = fieldsConverted
                    ? _parseFinite(quantityCtrl.text)
                    : _parseEditable(
                        quantityCtrl.text,
                        quantityText,
                        holding.quantity,
                      );
                final cost = fieldsConverted
                    ? _parseFinite(costCtrl.text)
                    : _parseEditable(costCtrl.text, costText, holding.costPrice);
                final price = fieldsConverted
                    ? _parseFinite(priceCtrl.text)
                    : _parseEditable(
                        priceCtrl.text,
                        priceText,
                        holding.latestPrice,
                      );
                if (balance == null ||
                    (!isAmount && (cost == null || price == null))) {
                  setState(
                    () => validationError = isAmount
                        ? '请填写有效的金额'
                        : '请填写有效的数量、成本单价和最新单价',
                  );
                  return;
                }
                if (balance < 0 ||
                    (!isAmount && (cost! < 0 || price! < 0))) {
                  setState(
                    () => validationError = isAmount
                        ? '金额不能为负数'
                        : '数量、成本单价和最新单价不能为负数',
                  );
                  return;
                }
                if (isLiability) {
                  final stmtDay = int.tryParse(statementDayCtrl.text.trim());
                  final repayDay = int.tryParse(repaymentDayCtrl.text.trim());
                  if (stmtDay == null ||
                      stmtDay < 1 ||
                      stmtDay > 31 ||
                      repayDay == null ||
                      repayDay < 1 ||
                      repayDay > 31) {
                    setState(
                      () => validationError = '请填写有效的账单日和还款日（1–31）',
                    );
                    return;
                  }
                }
                final fxInput = fxRateCtrl.text.trim();
                final fx = double.tryParse(fxInput);
                final currency = currencyCtrl.text.trim().toUpperCase();
                final forexLinked =
                    type == AssetType.bankWealth &&
                    isFxCurrencyCode(symbolCtrl.text);
                if (!forexLinked &&
                    currency.isNotEmpty &&
                    currency != 'CNY' &&
                    fxInput.isNotEmpty &&
                    (fx == null || !fx.isFinite || fx <= 0)) {
                  setState(() => validationError = '请填写有效的正数汇率');
                  return;
                }
                Navigator.pop(context, true);
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
    ),
  );

  if (ok == true) {
    final type = typeNotifier.value;
    final isAmountBased = type.isAmountBased;
    final isAmount = isAmountBased || type == AssetType.liability;
    // Crossing the amount-based boundary changes the *meaning* of the
    // stored numbers (see applyTypeSwitch / holding_type_conversion.dart).
    // Even with the conversion applied, every day written under the old
    // semantics must be re-derived — force a full rebuild instead of the
    // usual light window.
    final crossAmountSwitch =
        (initialType.isAmountBased != type.isAmountBased) ||
        ((initialType == AssetType.liability) != (type == AssetType.liability));
    final qty = fieldsConverted
        ? _parseFinite(quantityCtrl.text)
        : _parseEditable(quantityCtrl.text, quantityText, holding.quantity);
    if (qty == null) return;
    final cost = fieldsConverted
        ? _parseFinite(costCtrl.text)
        : _parseEditable(costCtrl.text, costText, holding.costPrice);
    final price = fieldsConverted
        ? _parseFinite(priceCtrl.text)
        : _parseEditable(priceCtrl.text, priceText, holding.latestPrice);
    if (!isAmount && (cost == null || price == null)) return;
    var symbol = symbolCtrl.text.trim();
    // Normalize bare 6-digit A-share/ETF codes (5/6 -> sh, 0/1/3 -> sz),
    // matching the add dialog so price_cache keys stay consistent with
    // what MarketService writes.
    if (!isAmount && (type == AssetType.stock || type == AssetType.etf)) {
      symbol = normalizeSinaSymbol(symbol);
    }
    // Market source follows the new asset type; amount-based assets are
    // manual by nature. A symbol change on a share holding with an empty
    // source also re-derives the source. An unknown stored type keeps its
    // original source untouched (see unknownType above).
    final marketSource = unknownType
        ? holding.marketSource
        : isAmount
            ? 'manual'
            : MarketSource.fromStorage(holding.marketSource) == MarketSource.manual
                ? switch (type) {
                    AssetType.stock || AssetType.etf => 'sina',
                    AssetType.mutualFund => 'eastmoney',
                    AssetType.gold => 'sge',
                    AssetType.crypto => 'coingecko',
                    // Manual 银行理财 stays manual unless the code is a
                    // currency — only then is the unit price the rate
                    // (isFxLinked); a product code keeps manual pricing.
                    AssetType.bankWealth => isFxCurrencyCode(symbol)
                        ? 'forex'
                        : holding.marketSource,
                    _ => holding.marketSource,
                  }
                : switch (type) {
                    AssetType.stock || AssetType.etf => 'sina',
                    AssetType.mutualFund => 'eastmoney',
                    AssetType.gold => 'sge',
                    AssetType.crypto => 'coingecko',
                    AssetType.bond => 'manual',
                    AssetType.futures => 'manual',
                    AssetType.bankWealth =>
                      isFxCurrencyCode(symbol) ? 'forex' : 'manual',
                    AssetType.cash ||
                    AssetType.bankDeposit ||
                    AssetType.liquidWealth ||
                    AssetType.liability ||
                    AssetType.property =>
                      'manual',
                  };
    // Only forex-linked holdings are priced in CNY by construction; other
    // holdings keep the user-chosen currency (e.g. USD stocks stay USD).
    // Only a currency code makes the unit price BE the rate (see
    // isFxLinked): there the purchase rate already lives in the unit price,
    // so the cost-fx-rate field stays empty. A product code (a USD NAV
    // product) is an ordinary foreign holding and keeps its recorded
    // purchase rate — dropping it would silently re-convert the cost at
    // today's rate on every save.
    final autoCny =
        unknownType ? false : marketSource == 'forex' && isFxCurrencyCode(symbol);
    // Currency is a free label (even for rate-linked holdings), so always
    // take the user's value.
    final updated = holding.copyWith(
      accountId: accountIdNotifier.value,
      name: nameCtrl.text.trim().isEmpty ? holding.name : nameCtrl.text.trim(),
      assetType: unknownType ? holding.assetType : type.storageName,
      marketSource: marketSource,
      quantity: qty,
      costPrice: isAmount
          ? (isAmountBased ? (investedResult ?? qty) : 1) // liability: cost = balance
          : (cost ?? holding.costPrice),
      // A typed principal is "recorded" even when it is 0; a blank field
      // (or a share-based holding left alone) keeps the previous flag.
      costRecorded: isAmount
          ? (isAmountBased ? investedResult != null : true)
          : (cost != null || holding.costRecorded),
      latestPrice: isAmount ? 1 : (price ?? holding.latestPrice),
      purchaseDate: Value(purchaseDate.value),
      riskLevel: Value(riskLevelEdited ? riskLevelNotifier.value : holding.riskLevel),
      // Only keep an override that actually differs from the type's natural
      // category; an unknown stored type keeps whatever it already had.
      categoryOverride: unknownType
          ? Value(holding.categoryOverride)
          : (type == AssetType.liability ||
                  categoryNotifier.value == null ||
                  categoryNotifier.value == type.category)
              ? const Value(null)
              : Value(categoryNotifier.value!.storageName),
      // An unknown stored type keeps its original symbol regardless of the
      // fallback display form.
      symbol: unknownType
          ? Value(holding.symbol)
          : !isAmount
              ? (symbol.isEmpty ? const Value(null) : Value(symbol))
              : const Value(null),
      currency: currencyCtrl.text.trim().toUpperCase().isEmpty
          ? holding.currency
          : currencyCtrl.text.trim().toUpperCase(),
      costFxRate:
          _editFxRateValue(fxRateCtrl, currencyCtrl, autoCny, holding, fxText),
      note: () {
        if (type == AssetType.liability) {
          final stmtDay = int.tryParse(statementDayCtrl.text.trim());
          final repayDay = int.tryParse(repaymentDayCtrl.text.trim());
          if (stmtDay != null &&
              stmtDay >= 1 &&
              stmtDay <= 31 &&
              repayDay != null &&
              repayDay >= 1 &&
              repayDay <= 31) {
            return Value(
              formatCreditCardNote(
                CreditCardCycle(
                  statementDay: stmtDay,
                  repaymentDay: repayDay,
                ),
                extraNote: noteCtrl.text,
              ),
            );
          }
        }
        return noteCtrl.text.trim().isEmpty
            ? const Value<String?>(null)
            : Value(noteCtrl.text.trim());
      }(),
    );
    final dao = ref.read(daoProvider);
    var saved = false;
    try {
      await dao.transaction(() async {
        final current = await dao.getHolding(holding.id);
        if (current == null) return;
        await dao.updateHolding(
          updated.copyWith(manualNavHistory: Value(current.manualNavHistory)),
        );
        if (hasManualNav(updated) &&
            priceCtrl.text.trim() != priceText &&
            updated.latestPrice.isFinite &&
            updated.latestPrice > 0) {
          final now = DateTime.now();
          await dao.recordManualNav(
            holding.id,
            now,
            updated.latestPrice,
            now: now,
          );
        }
      });
      saved = true;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('保存持仓失败，请重试')),
        );
      }
    }
    if (saved) {
      final affectsHistory =
          crossAmountSwitch ||
          updated.assetType != holding.assetType ||
          updated.marketSource != holding.marketSource ||
          updated.symbol != holding.symbol ||
          updated.quantity != holding.quantity ||
          updated.costPrice != holding.costPrice ||
          updated.costRecorded != holding.costRecorded ||
          updated.costFxRate != holding.costFxRate ||
          updated.purchaseDate != holding.purchaseDate ||
          updated.currency != holding.currency ||
          updated.archived != holding.archived;
      if (affectsHistory) {
        await dao.setSetting(historySyncDirtyKey, historyDirtySet);
      } else {
        await ref
            .read(snapshotServiceProvider)
            .ensureTodaySnapshot(force: true);
      }
      if (crossAmountSwitch) {
        // The semantics of quantity/costPrice changed for every historical
        // day; the next backfill must rebuild the whole window. Needs network
        // (history prices), so a later failed run keeps the marker and retries.
        await dao.setSetting(historyFullRebuildKey, '1');
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('持仓类型已变更：打开总览时将联网重算全部历史净值，请在网络正常时执行'),
            ),
          );
        }
      }
    }
  }
  // Wait for the dialog's exit animation before releasing controllers.
  await Future<void>.delayed(const Duration(milliseconds: 350));
  nameCtrl.dispose();
  symbolCtrl.dispose();
  quantityCtrl.dispose();
  costCtrl.dispose();
  priceCtrl.dispose();
  currencyCtrl.dispose();
  fxRateCtrl.dispose();
  statementDayCtrl.dispose();
  repaymentDayCtrl.dispose();
  noteCtrl.dispose();
}

Future<void> confirmDeleteHolding(
  BuildContext context,
  WidgetRef ref,
  HoldingRow holding, {
  bool closeDetails = true,
}) async {
  final route = ModalRoute.of(context);
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final hasTxns = (await ref.read(daoProvider).getTransactionsForHolding(holding.id)).isNotEmpty;
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('删除持仓'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('确定删除「${holding.name}」吗？相关交易流水也会被删除。'),
          if (hasTxns) ...[
            const SizedBox(height: 12),
            Text(
              '⚠️ 收益日历中该产品的历史收益将永久删除。'
              '如需保留历史，可改用「归档」。',
              style: TextStyle(color: context.palette.warning, fontSize: 12.5),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: context.palette.up),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted) {
    try {
      await ref.read(daoProvider).deleteHolding(holding.id);
    } on ArgumentError catch (e) {
      if (messenger?.mounted == true) {
        messenger!.showSnackBar(SnackBar(content: Text(e.message.toString())));
      }
      return;
    }
    if (closeDetails && navigator.mounted && route?.isCurrent == true) {
      await navigator.maybePop();
    }
    if (messenger?.mounted == true) {
      messenger!.showSnackBar(
        SnackBar(content: Text('已删除「${holding.name}」及其全部流水')),
      );
    }
  }
}

/// Side-by-side mandatory statement day (免息起算) & repayment day inputs for
/// credit cards / liabilities, with live today interest-free period preview.
class _CreditCardCycleFields extends StatelessWidget {
  const _CreditCardCycleFields({
    required this.statementCtrl,
    required this.repaymentCtrl,
  });

  final TextEditingController statementCtrl;
  final TextEditingController repaymentCtrl;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: TerminalTextField(
                controller: statementCtrl,
                label: '账单日 (1-31) *',
                hint: '免息起算，如 5',
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TerminalTextField(
                controller: repaymentCtrl,
                label: '还款日 (1-31) *',
                hint: '每月还款，如 25',
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ListenableBuilder(
          listenable: Listenable.merge([statementCtrl, repaymentCtrl]),
          builder: (context, _) {
            final stmt = int.tryParse(statementCtrl.text.trim());
            final repay = int.tryParse(repaymentCtrl.text.trim());
            if (stmt == null ||
                stmt < 1 ||
                stmt > 31 ||
                repay == null ||
                repay < 1 ||
                repay > 31) {
              return Text(
                '账单日次日消费可享最长免息期，用于自动提醒还款与推荐刷卡',
                style: palette.label(size: 11, color: palette.text3),
              );
            }
            final cycle = CreditCardCycle(
              statementDay: stmt,
              repaymentDay: repay,
            );
            final grace = cycle.interestFreeForToday(DateTime.now());
            return Text(
              '今日消费预计享 ${grace.days} 天免息（${grace.dueDate.month}月${grace.dueDate.day}日还款）',
              style: palette.label(size: 11, color: palette.accent),
            );
          },
        ),
      ],
    );
  }
}

class _DialogSectionCard extends StatelessWidget {
  const _DialogSectionCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surface2.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: palette.borderSoft),
      ),
      child: child,
    );
  }
}
