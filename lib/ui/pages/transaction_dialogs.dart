import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../core/history_sync.dart';
import '../../data/database.dart';
import '../components/form_fields.dart';
import '../components/modern_dialog.dart';
import '../tokens.dart';

/// Dialog for recording a transaction against a specific holding.
/// Available types follow the holding's nature:
/// - share-based (stocks/funds/gold/wealth/crypto/bonds/futures/property):
///   buy / sell / dividend / split
/// - amount-based (cash/deposit/liquid wealth): income / expense /
///   transfer in / transfer out
Future<void> showHoldingTransactionDialog(
  BuildContext context,
  WidgetRef ref,
  HoldingRow holding, {
  TransactionType? initialType,
  double? initialQuantity,
  double? initialPrice,
  double? initialAmount,
  int? initialCashSourceId,
  bool initialExternalFunding = false,
}) async {
  final hidden = ref.read(hideAmountsProvider);
  final holdings = ref.read(holdingsProvider).value ?? const [];
  final tradeCostPrice =
      ref.read(holdingTradeCostPricesProvider)[holding.id] ?? holding.costPrice;
  final type = AssetType.fromStorage(holding.assetType);
  // Share-like holdings trade by quantity × unit price (stocks, funds,
  // gold, crypto, bank wealth, bonds, futures, property). Only amount-based
  // balances and liabilities use the income/expense form. (The old
  // market-linked || bankWealth check silently excluded the bond/futures
  // types added in v0.9.x, leaving them no working transaction path.)
  final isShare = !type.isAmountBased && type != AssetType.liability;
  final isLiability = type == AssetType.liability;
  const externalFunding = -1;

  // Money holdings usable as the counterparty for transfers. Same-currency
  // only: a cross-currency transfer would move the same number on both
  // sides without any conversion (corrupting the net worth).
  final moneyHoldings = holdings
      .where((h) {
        final t = AssetType.fromStorage(h.assetType);
        return !h.archived && (t.isAmountBased || t == AssetType.liability) &&
            h.currency == holding.currency &&
            h.id != holding.id;
      })
      .toList();

  // Cash holdings (amount-based only) usable as the sell/dividend credit
  // target for a share-based holding. Same-currency only (the service
  // asserts this as well).
  final cashHoldings = holdings
      .where((h) {
        final t = AssetType.fromStorage(h.assetType);
        return !h.archived && t.isAmountBased &&
            h.currency == holding.currency &&
            h.id != holding.id;
      })
      .toList();

  // Holdings usable as the funding source for a buy: cash holdings plus
  // share-based holdings with a positive balance (e.g. a money-market fund
  // redeemed to buy a new product). Liabilities are excluded (buying on
  // credit is not supported as a linked deduction), as are other currencies.
  final fundSources = holdings
      .where((h) {
        final t = AssetType.fromStorage(h.assetType);
        return !h.archived && h.id != holding.id &&
            t != AssetType.liability &&
            h.currency == holding.currency &&
            (t.isAmountBased || h.quantity > 0);
      })
      .toList();

  // Available transaction types for this holding.
  final available = isShare
      ? <TransactionType>[
          TransactionType.buy,
          TransactionType.sell,
          TransactionType.dividend,
          TransactionType.split,
        ]
      : isLiability
          ? <TransactionType>[
              TransactionType.consume,
              TransactionType.transferIn, // 还款
              TransactionType.transferOut, // 借款
            ]
          : <TransactionType>[
              TransactionType.income,
              TransactionType.expense,
              TransactionType.transferIn,
              TransactionType.transferOut,
            ];

  final startType =
      (initialType != null && available.contains(initialType))
      ? initialType
      : available.first;
  final txnType = ValueNotifier<TransactionType>(startType);
  final qtyCtrl = TextEditingController(
    text: (initialQuantity != null && initialQuantity > 0)
        ? Formats.plainNum(initialQuantity, decimals: 4)
        : '',
  );
  final priceCtrl = TextEditingController(
    text: (initialPrice != null && initialPrice > 0)
        ? Formats.plainNum(initialPrice, decimals: 4)
        : '',
  );
  final feeCtrl = TextEditingController();
  final amountCtrl = TextEditingController(
    text: (initialAmount != null && initialAmount > 0)
        ? Formats.plainNum(initialAmount, decimals: 2)
        : '',
  );
  final unbilledCtrl = TextEditingController();
  final validCashList = switch (startType) {
    TransactionType.buy => fundSources,
    TransactionType.sell || TransactionType.dividend => cashHoldings,
    TransactionType.transferIn || TransactionType.transferOut => moneyHoldings,
    _ => const <HoldingRow>[],
  };
  final int? resolvedInitialCash;
  if (initialCashSourceId != null &&
      validCashList.any((h) => h.id == initialCashSourceId)) {
    resolvedInitialCash = initialCashSourceId;
  } else if (initialExternalFunding &&
      isShare &&
      (startType == TransactionType.buy || startType == TransactionType.sell)) {
    resolvedInitialCash = externalFunding;
  } else {
    resolvedInitialCash = null;
  }
  final cashId = ValueNotifier<int?>(resolvedInitialCash);
  int? linkedCashId() => cashId.value == externalFunding ? null : cashId.value;
  final noteCtrl = TextEditingController();
  // 发生日期：默认今天。补录历史操作（如 9 月初买入、今天才记账）时必须能
  // 改成真实发生日期，否则历史回放会把今天才发生的流水放在错误的日子，
  // 出现「钱在转账前已消失/还在」的错位（2026-09 月月鑫双计问题）。
  final occurredAt = ValueNotifier<DateTime>(DateTime.now());

  String? validate() {
    final t = txnType.value;
    if (isShare &&
        (t == TransactionType.buy || t == TransactionType.sell) &&
        cashId.value == null) {
      return t == TransactionType.buy ? '请选择扣款来源' : '请选择回款去向';
    }
    if (isShare && t == TransactionType.dividend) {
      if (amountCtrl.text.trim().isEmpty) return '请填写分红金额';
      if (cashId.value == null) return '请选择入账现金持仓';
      return null;
    }
    if (t == TransactionType.income ||
        t == TransactionType.expense ||
        t == TransactionType.transferIn ||
        t == TransactionType.transferOut ||
        t == TransactionType.consume ||
        t == TransactionType.split) {
      if (amountCtrl.text.trim().isEmpty) return '请填写金额';
      if ((t == TransactionType.transferIn ||
              t == TransactionType.transferOut) &&
          cashId.value == null) {
        return '请选择对方持仓';
      }
      return null;
    }
    if (qtyCtrl.text.trim().isEmpty || priceCtrl.text.trim().isEmpty) {
      return '请填写数量和单价';
    }
    final feeText = feeCtrl.text.trim();
    if (feeText.isNotEmpty) {
      final fee = double.tryParse(feeText);
      if (fee == null || !fee.isFinite || fee < 0) {
        return '手续费须为有效的非负数字';
      }
      if (t == TransactionType.sell) {
        final q = double.tryParse(qtyCtrl.text.trim());
        final p = double.tryParse(priceCtrl.text.trim());
        if (q != null && p != null && q > 0 && p > 0 && fee >= q * p) {
          return '手续费须小于成交总额';
        }
      }
    }
    if (t == TransactionType.buy) {
      final id = linkedCashId();
      if (id != null) {
        for (final h in holdings) {
          if (h.id != id) continue;
          final st = AssetType.fromStorage(h.assetType);
          if (st.isAmountBased) {
            final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
            if (h.quantity + 1e-6 < amount) {
              return '资金来源「${h.name}」余额不足'
                  '（可用 ${hidden ? '****' : Formats.amount(h.quantity)}）';
            }
            return null;
          }
          if (h.currency != holding.currency) {
            return '资金来源与目标产品币种不一致';
          }
          // Per-unit price fallback (1.0) — a DIFFERENT rule from
          // effectiveCostOf(); mirrors transaction_service.dart.
          final unit = h.latestPrice > 0
              ? h.latestPrice
              : (h.costPrice > 0 ? h.costPrice : 1.0);
          final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
          if (unit > 0 && h.quantity * unit + 1e-6 < amount) {
            return '资金来源「${h.name}」可用市值不足'
                '（可用 ${hidden ? '****' : Formats.amount(h.quantity * unit)}）';
          }
          return null;
        }
      }
    }
    return null;
  }

  var saving = false;
  String? saveError;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final palette = context.palette;
        final currentType = txnType.value;
        final (headerIcon, headerColor) = switch (currentType) {
          TransactionType.buy => (Icons.add_shopping_cart_outlined, palette.up),
          TransactionType.sell => (Icons.sell_outlined, palette.down),
          TransactionType.dividend => (Icons.payments_outlined, palette.accent),
          TransactionType.split => (Icons.call_split_outlined, palette.accent),
          TransactionType.income => (Icons.south_west_rounded, palette.up),
          TransactionType.expense ||
          TransactionType.consume => (Icons.north_east_rounded, palette.down),
          TransactionType.transferIn => (
            Icons.call_received_rounded,
            palette.accent,
          ),
          TransactionType.transferOut => (
            Icons.call_made_rounded,
            palette.warning,
          ),
          TransactionType.calibration => (Icons.tune, palette.accent),
        };
        final holdingHint = isShare
            ? (hidden
                  ? '${type.label} · 份额已隐藏'
                  : '持有 ${Formats.smartNum(holding.quantity)} · 最新价 ${Formats.smartNum(holding.latestPrice > 0 ? holding.latestPrice : holding.costPrice)} ${holding.currency}')
            : isLiability
            ? (hidden
                  ? '负债 · 欠款已隐藏'
                  : '当前欠款 ${Formats.money(holding.quantity, holding.currency)}')
            : (hidden
                  ? '${type.label} · 余额已隐藏'
                  : '当前余额 ${Formats.money(holding.quantity, holding.currency)}');
        final needsCounterparty = isShare
            ? currentType != TransactionType.split
            : currentType == TransactionType.transferIn ||
                  currentType == TransactionType.transferOut;

        return PopScope(
          canPop: !saving,
          child: ModernDialog(
            icon: headerIcon,
            iconColor: headerColor,
            title: '记一笔 · ${holding.name}',
            subtitle: holdingHint,
            closeDisabled: saving,
            body: AbsorbPointer(
              absorbing: saving,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Section 1: Transaction type & numeric inputs
                  DialogSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ValueListenableBuilder<TransactionType>(
                          valueListenable: txnType,
                          builder: (context, value, _) =>
                              SegmentedButton<TransactionType>(
                            showSelectedIcon: false,
                            style: ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              textStyle: WidgetStatePropertyAll(
                                const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            segments: [
                              for (final t in available)
                                ButtonSegment(
                                  value: t,
                                  label: Text(
                                    _holdingTxnSegmentLabel(t, isLiability),
                                  ),
                                ),
                            ],
                            selected: {value},
                            onSelectionChanged: (s) => setState(() {
                              final prevType = txnType.value;
                              if (prevType != s.first) {
                                cashId.value = null;
                                unbilledCtrl.clear();
                                if (isShare &&
                                    (s.first == TransactionType.split ||
                                        s.first == TransactionType.dividend)) {
                                  amountCtrl.clear();
                                  feeCtrl.clear();
                                }
                              }
                              txnType.value = s.first;
                              if (isShare &&
                                  (s.first == TransactionType.buy ||
                                      s.first == TransactionType.sell)) {
                                syncAmount(
                                  qtyCtrl,
                                  priceCtrl,
                                  amountCtrl,
                                  feeCtrl: feeCtrl,
                                  isSell: s.first == TransactionType.sell,
                                );
                              }
                            }),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (isShare &&
                            currentType != TransactionType.dividend &&
                            currentType != TransactionType.split) ...[
                          if (currentType == TransactionType.sell) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '卖出份额与成交单价',
                                    style: palette.label(
                                      size: 11,
                                      color: palette.text3,
                                    ),
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () {
                                    // 全部卖出：数量 = 当前持仓，单价 = 最新价（无则成本价）。
                                    // 省去赎回大额份额时手动查净值/份额的麻烦。
                                    final unit = holding.latestPrice > 0
                                        ? holding.latestPrice
                                        : holding.costPrice;
                                    // Keep the exact quantity so selling all leaves no fractional balance.
                                    qtyCtrl.text = holding.quantity.toString();
                                    priceCtrl.text = unit.toString();
                                    syncAmount(
                                      qtyCtrl,
                                      priceCtrl,
                                      amountCtrl,
                                      feeCtrl: feeCtrl,
                                      isSell: true,
                                    );
                                  },
                                  icon: const Icon(Icons.select_all, size: 15),
                                  label: const Text(
                                    '全部卖出',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: TerminalTextField(
                                  controller: qtyCtrl,
                                  label: '数量 / 份额 / 克数',
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  onChanged: (_) => syncAmount(
                                    qtyCtrl,
                                    priceCtrl,
                                    amountCtrl,
                                    feeCtrl: feeCtrl,
                                    isSell: currentType == TransactionType.sell,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TerminalTextField(
                                  controller: priceCtrl,
                                  label: '单价',
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  onChanged: (_) => syncAmount(
                                    qtyCtrl,
                                    priceCtrl,
                                    amountCtrl,
                                    feeCtrl: feeCtrl,
                                    isSell: currentType == TransactionType.sell,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                flex: 4,
                                child: TerminalTextField(
                                  controller: feeCtrl,
                                  label: '手续费（选填）',
                                  hint: '0',
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  onChanged: (_) => syncAmount(
                                    qtyCtrl,
                                    priceCtrl,
                                    amountCtrl,
                                    feeCtrl: feeCtrl,
                                    isSell: currentType == TransactionType.sell,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 6,
                                child: TerminalTextField(
                                  controller: amountCtrl,
                                  label: currentType == TransactionType.sell
                                      ? '实收净额（联动可改）'
                                      : '实际扣款（联动可改）',
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  onChanged: (_) => syncFeeFromAmount(
                                    qtyCtrl,
                                    priceCtrl,
                                    amountCtrl,
                                    feeCtrl,
                                    isSell: currentType == TransactionType.sell,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (currentType == TransactionType.buy)
                            ListenableBuilder(
                              listenable: Listenable.merge([
                                qtyCtrl,
                                priceCtrl,
                                feeCtrl,
                                amountCtrl,
                              ]),
                              builder: (context, _) {
                                final q = double.tryParse(qtyCtrl.text.trim());
                                final a = double.tryParse(
                                  amountCtrl.text.trim(),
                                );
                                final f =
                                    double.tryParse(feeCtrl.text.trim()) ?? 0;
                                if (q == null ||
                                    q <= 0 ||
                                    a == null ||
                                    a <= 0 ||
                                    f <= 0.004) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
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
                                      hidden
                                          ? '含手续费 · 摊薄单价 ****'
                                          : '含手续费 ${Formats.money(f, holding.currency)} · 摊薄单价 ${Formats.plainNum(a / q, decimals: 4)}',
                                      style: palette.mono(
                                        size: 11.5,
                                        color: palette.text2,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          if (currentType == TransactionType.sell) ...[
                            const SizedBox(height: 8),
                            ListenableBuilder(
                              listenable: Listenable.merge([
                                txnType,
                                qtyCtrl,
                                priceCtrl,
                                feeCtrl,
                                amountCtrl,
                              ]),
                              builder: (context, _) {
                                final f =
                                    double.tryParse(feeCtrl.text.trim()) ?? 0;
                                final feeSuffix = !hidden && f > 0.004
                                    ? '（已扣手续费 ${Formats.money(f, holding.currency)}）'
                                    : '';
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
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
                                    '预计落袋收益：${hidden ? '****' : sellProfitText(qtyCtrl, priceCtrl, holding, costPrice: tradeCostPrice, amountCtrl: amountCtrl)}$feeSuffix',
                                    style: palette.mono(
                                      size: 11.5,
                                      color: palette.text2,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ] else ...[
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              txnType,
                              cashId,
                              occurredAt,
                            ]),
                            builder: (context, _) {
                              final t = txnType.value;
                              final peer = holdings
                                  .where((h) => h.id == linkedCashId())
                                  .firstOrNull;
                              final peerType = peer == null
                                  ? null
                                  : AssetType.fromStorage(peer.assetType);
                              final isCardRepay =
                                  (isLiability &&
                                      t == TransactionType.transferIn &&
                                      (peerType == null ||
                                          peerType.isAmountBased)) ||
                                  (!isLiability &&
                                      !isShare &&
                                      t == TransactionType.transferOut &&
                                      peerType == AssetType.liability);
                              final isBackdated =
                                  todayKey(occurredAt.value) != todayKey();
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  TerminalTextField(
                                    controller: amountCtrl,
                                    label: isCardRepay
                                        ? '本次还款金额（账单金额）'
                                        : switch (t) {
                                            TransactionType.dividend => '分红金额',
                                            TransactionType.income => '收入金额',
                                            TransactionType.expense => '支出金额',
                                            TransactionType.transferIn => '转入金额',
                                            TransactionType.transferOut =>
                                              isLiability ? '借款金额' : '转出金额',
                                            TransactionType.consume => '消费金额',
                                            TransactionType.split => '折算比例',
                                            _ => '金额',
                                          },
                                    hint: isCardRepay
                                        ? '输入银行账单实际还款金额'
                                        : (t == TransactionType.split
                                              ? '如 2 = 1 份拆成 2 份'
                                              : null),
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                  ),
                                  if (isCardRepay && !isBackdated) ...[
                                    const SizedBox(height: 12),
                                    TerminalTextField(
                                      controller: unbilledCtrl,
                                      label: '还后剩余未出账单（选填）',
                                      hint: '留空则自动扣减且不扣成负数',
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  // Section 2: Funding / counterparty account (when applicable)
                  if (needsCounterparty) ...[
                    const SizedBox(height: 12),
                    DialogSectionCard(
                      child: ValueListenableBuilder<TransactionType>(
                        valueListenable: txnType,
                        builder: (context, t, _) {
                          final dropdownHoldings = isShare
                              ? (t == TransactionType.buy
                                    ? fundSources
                                    : cashHoldings)
                              : (t == TransactionType.transferIn ||
                                        t == TransactionType.transferOut
                                    ? moneyHoldings
                                    : <HoldingRow>[]);
                          final canUseExternal =
                              isShare &&
                              (t == TransactionType.buy ||
                                  t == TransactionType.sell);
                          if (dropdownHoldings.isEmpty && !canUseExternal) {
                            return Text(
                              '暂无可用的同币种持仓',
                              style: palette.label(color: palette.warning),
                            );
                          }
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ValueListenableBuilder<int?>(
                                valueListenable: cashId,
                                builder: (context, value, _) =>
                                    DropdownButtonFormField<int>(
                                  key: ValueKey(t),
                                  initialValue: value,
                                  isExpanded: true,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: palette.text1,
                                  ),
                                  decoration: terminalDecoration(
                                    counterpartyLabel(
                                      t,
                                      isShare,
                                      isLiability: isLiability,
                                    ),
                                  ),
                                  items: [
                                    if (canUseExternal)
                                      DropdownMenuItem<int>(
                                        value: externalFunding,
                                        child: Text(
                                          t == TransactionType.buy
                                              ? '不扣应用内余额'
                                              : '回款不入账',
                                        ),
                                      ),
                                    for (final c in dropdownHoldings)
                                      DropdownMenuItem(
                                        value: c.id,
                                        child: Text(
                                          _sourceItemLabel(c, hidden),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                  onChanged: (v) => cashId.value = v,
                                ),
                              ),
                              if (isShare)
                                ListenableBuilder(
                                  listenable: Listenable.merge([
                                    cashId,
                                    amountCtrl,
                                  ]),
                                  builder: (context, _) {
                                    final hintText = t == TransactionType.buy
                                        ? _buySourceHint(
                                            linkedCashId(),
                                            holdings,
                                            amountCtrl.text,
                                            external:
                                                cashId.value == externalFunding,
                                            hidden: hidden,
                                          )
                                        : t == TransactionType.sell &&
                                              cashId.value == externalFunding
                                        ? '本次卖出仅减少产品份额，钱款不会进入应用内持仓。'
                                        : '';
                                    if (hintText.isEmpty) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        hintText,
                                        style: palette.label(
                                          size: 11.5,
                                          color: palette.text2,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              if (!isShare &&
                                  (t == TransactionType.transferIn ||
                                      t == TransactionType.transferOut))
                                ListenableBuilder(
                                  listenable: Listenable.merge([
                                    cashId,
                                    amountCtrl,
                                    unbilledCtrl,
                                    occurredAt,
                                  ]),
                                  builder: (context, _) {
                                    final peer = dropdownHoldings
                                        .where((h) => h.id == cashId.value)
                                        .firstOrNull;
                                    if (peer == null) {
                                      return const SizedBox.shrink();
                                    }
                                    final src = t == TransactionType.transferIn
                                        ? peer
                                        : holding;
                                    final tgt = t == TransactionType.transferIn
                                        ? holding
                                        : peer;
                                    final isBackdated =
                                        todayKey(occurredAt.value) != todayKey();
                                    return Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: _TransferEffectBanner(
                                        source: src,
                                        target: tgt,
                                        amountText: amountCtrl.text,
                                        unbilledText: isBackdated
                                            ? ''
                                            : unbilledCtrl.text,
                                        backdated: isBackdated,
                                        hidden: hidden,
                                      ),
                                    );
                                  },
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                  // Section 3: Date & note
                  const SizedBox(height: 12),
                  DialogSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _TransactionDateField(value: occurredAt),
                        const SizedBox(height: 12),
                        TerminalTextField(
                          controller: noteCtrl,
                          label: '备注（可选）',
                        ),
                      ],
                    ),
                  ),
                  if (saveError != null) ...[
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
                        saveError!,
                        style: palette.label(size: 12, color: palette.up),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final error = validate();
                        if (error != null) {
                          setState(() => saveError = error);
                          return;
                        }
                        final amount =
                            double.tryParse(amountCtrl.text.trim()) ?? 0;
                        final qty = double.tryParse(qtyCtrl.text.trim());
                        final price = double.tryParse(priceCtrl.text.trim());
                        final t = txnType.value;
                        if (t == TransactionType.split && amount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('折算比例必须大于 0')),
                          );
                          return;
                        }
                        final service = ref.read(transactionServiceProvider);
                        final sourceId = linkedCashId();
                        HoldingRow? source;
                        if (sourceId != null) {
                          for (final h in holdings) {
                            if (h.id == sourceId) {
                              source = h;
                              break;
                            }
                          }
                        }
                        final fundedByHolding =
                            isShare &&
                            t == TransactionType.buy &&
                            source != null &&
                            !AssetType.fromStorage(
                              source.assetType,
                            ).isAmountBased;
                        final isLiabilityRepayFromLiability =
                            isLiability &&
                            t == TransactionType.transferIn &&
                            source != null &&
                            AssetType.fromStorage(
                              source.assetType,
                            ).isAmountBased;
                        final isLiabilityRepayFromCash =
                            !isLiability &&
                            !isShare &&
                            t == TransactionType.transferOut &&
                            source != null &&
                            AssetType.fromStorage(source.assetType) ==
                                AssetType.liability;
                        final isLiabilityRepay =
                            isLiabilityRepayFromLiability ||
                            isLiabilityRepayFromCash;
                        // 补录历史日期的流水同样更新当前持仓并校验当前余额；
                        // 日期用于后续历史回放。
                        final when = occurredAt.value;
                        final now = DateTime.now();
                        final backdated =
                            when.year != now.year ||
                            when.month != now.month ||
                            when.day != now.day;
                        double? remainingUnbilled;
                        if (isLiabilityRepay &&
                            !backdated &&
                            unbilledCtrl.text.trim().isNotEmpty) {
                          remainingUnbilled = double.tryParse(
                            unbilledCtrl.text.trim(),
                          );
                          if (remainingUnbilled == null ||
                              !remainingUnbilled.isFinite ||
                              remainingUnbilled < 0) {
                            setState(() {
                              saveError = '剩余未出账单须为有效的非负数字';
                            });
                            return;
                          }
                        }
                        setState(() {
                          saving = true;
                          saveError = null;
                        });
                        try {
                          final record = backdated
                              ? service.recordHistorical
                              : service.record;
                          final repaySource = isLiabilityRepayFromLiability
                              ? source
                              : holding;
                          final repayTarget = isLiabilityRepayFromLiability
                              ? holding
                              : source;
                          final result = fundedByHolding
                              ? await service.recordBuyFundedByHolding(
                                  sourceHoldingId: source.id,
                                  targetHoldingId: holding.id,
                                  targetQuantity: qty ?? 0,
                                  targetPrice: price,
                                  amount: amount,
                                  currency: holding.currency,
                                  occurredAt: when,
                                  note: noteCtrl.text.trim(),
                                )
                              : isLiabilityRepay
                              ? await service.recordRepayment(
                                  accountId: repaySource.accountId,
                                  sourceHoldingId: repaySource.id,
                                  liabilityHoldingId: repayTarget!.id,
                                  amount: amount,
                                  remainingUnbilled: remainingUnbilled,
                                  currency: repaySource.currency,
                                  occurredAt: when,
                                  note: noteCtrl.text.trim(),
                                )
                              : await record(
                                  accountId: holding.accountId,
                                  holdingId:
                                      (isShare || t == TransactionType.consume)
                                      ? holding.id
                                      : null,
                                  type: t,
                                  quantity:
                                      isShare &&
                                          t != TransactionType.dividend &&
                                          t != TransactionType.split
                                      ? qty
                                      : null,
                                  price:
                                      isShare &&
                                          t != TransactionType.dividend &&
                                          t != TransactionType.split
                                      ? price
                                      : null,
                                  amount: amount,
                                  cashSourceId: switch (t) {
                                    TransactionType.buy => linkedCashId(),
                                    TransactionType.transferIn =>
                                      linkedCashId(),
                                    TransactionType.transferOut => holding.id,
                                    _ => null,
                                  },
                                  cashTargetId: switch (t) {
                                    TransactionType.sell ||
                                    TransactionType.dividend => linkedCashId(),
                                    TransactionType.income ||
                                    TransactionType.expense => holding.id,
                                    TransactionType.transferIn => holding.id,
                                    TransactionType.transferOut =>
                                      linkedCashId(),
                                    _ => null,
                                  },
                                  note: noteCtrl.text.trim(),
                                  currency: holding.currency,
                                  occurredAt: when,
                                );
                          if (!context.mounted) return;
                          if (!result.ok) {
                            setState(() {
                              saving = false;
                              saveError = _transactionError(
                                result.message,
                                hidden,
                              );
                            });
                            return;
                          }
                          final messenger = ScaffoldMessenger.of(context);
                          setState(() => saving = false);
                          Navigator.pop(context);
                          _markTransactionHistory(ref, backdated);
                          messenger.showSnackBar(
                            const SnackBar(content: Text('已记录')),
                          );
                        } catch (_) {
                          if (!context.mounted) return;
                          setState(() {
                            saving = false;
                            saveError = '记录失败，请重试';
                          });
                        }
                      },
                child: Text(saving ? '保存中…' : '保存'),
              ),
            ],
          ),
        );
      },
    ),
  );
  // Wait for the dialog's exit animation before releasing controllers,
  // mirroring showEditHoldingDialog: a rebuild during the animation would
  // otherwise touch a disposed controller and crash the close flow.
  await Future<void>.delayed(const Duration(milliseconds: 350));
  qtyCtrl.dispose();
  priceCtrl.dispose();
  feeCtrl.dispose();
  amountCtrl.dispose();
  unbilledCtrl.dispose();
  noteCtrl.dispose();
  occurredAt.dispose();
  txnType.dispose();
  cashId.dispose();
}

String _transactionError(String? message, bool hidden) {
  final text = message ?? '记录失败';
  if (!hidden) return text;
  return text
      .replaceAll(RegExp(r'（可用 [^）]*）'), '（可用 ****）')
      .replaceAll(RegExp(r'（当前 [^）]*）'), '（当前 ****）');
}

void _markTransactionHistory(WidgetRef ref, bool backdated) {
  if (!backdated) {
    // Same-day transactions do not invalidate earlier historical snapshots.
    // Refresh today's snapshot directly so live P&L stays active and the
    // Review page does not show a false historical-rebuild warning.
    unawaited(
      ref.read(snapshotServiceProvider).ensureTodaySnapshot(force: true),
    );
    return;
  }
  final dao = ref.read(daoProvider);
  unawaited(
    dao.transaction(() async {
      await dao.setSetting(historyFullRebuildKey, '1');
      await dao.setSetting(historySyncDirtyKey, historyDirtySet);
    }),
  );
}

/// Date picker for the transaction's 发生日期 (defaults to today; change it
/// when backfilling an operation that happened earlier — otherwise the
/// history replay places the flow on the wrong day).
class _TransactionDateField extends StatelessWidget {
  const _TransactionDateField({required this.value});

  final ValueNotifier<DateTime> value;

  Future<void> _pick(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: value.value,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null) value.value = picked;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DateTime>(
      valueListenable: value,
      builder: (context, v, _) => InkWell(
        onTap: () => _pick(context),
        child: InputDecorator(
          decoration: terminalDecoration('发生日期'),
          child: Row(
            children: [
              const Icon(Icons.calendar_today_outlined, size: 16),
              const SizedBox(width: 8),
              Text(Formats.date(v)),
            ],
          ),
        ),
      ),
    );
  }
}

String sellProfitText(
  TextEditingController qtyCtrl,
  TextEditingController priceCtrl,
  HoldingRow holding, {
  double? costPrice,
  TextEditingController? amountCtrl,
}) {
  final qty = double.tryParse(qtyCtrl.text.trim());
  final price = double.tryParse(priceCtrl.text.trim());
  if (qty == null || price == null) return '--';
  final actualNet = amountCtrl == null
      ? null
      : double.tryParse(amountCtrl.text.trim());
  final proceeds = (actualNet != null && actualNet.isFinite && actualNet >= 0)
      ? actualNet
      : price * qty;
  final profit = proceeds - (costPrice ?? holding.costPrice) * qty;
  return '${profit >= 0 ? '+' : ''}${Formats.money(profit, holding.currency)}';
}

String _holdingTxnSegmentLabel(TransactionType t, bool isLiability) {
  if (!isLiability) return t.label;
  return switch (t) {
    TransactionType.transferIn => '还款',
    TransactionType.transferOut => '借款',
    _ => t.label,
  };
}

/// Label of the counterparty dropdown for the current transaction type.
String counterpartyLabel(
  TransactionType t,
  bool isShare, {
  bool isLiability = false,
}) {
  if (isShare) {
    return switch (t) {
      TransactionType.buy => '扣款来源',
      TransactionType.sell => '回款去向',
      _ => '入账现金持仓',
    };
  }
  if (isLiability) {
    return switch (t) {
      TransactionType.transferIn => '还款资金来源',
      TransactionType.transferOut => '借款入账去向',
      _ => '对方持仓',
    };
  }
  return switch (t) {
    TransactionType.transferIn => '资金来源持仓',
    TransactionType.transferOut => '资金去向持仓',
    _ => '对方持仓',
  };
}

/// Dropdown label for a funding source: cash shows its balance,
/// liability shows debt to repay, share-based holdings show current market value.
String _sourceItemLabel(HoldingRow h, bool hidden) {
  final t = AssetType.fromStorage(h.assetType);
  if (t == AssetType.liability) {
    return '${h.name} (${t.label})';
  }
  // Same fallback chain as the save-time deduction check
  // (transaction_service: latestPrice -> costPrice -> 1.0), so a share-based
  // holding with both prices at 0 cannot show "可用 0" while the save still
  // lets the whole balance move.
  final unit = h.latestPrice > 0
      ? h.latestPrice
      : (h.costPrice > 0 ? h.costPrice : 1.0);
  final available = t.isAmountBased ? h.quantity : h.quantity * unit;
  return '${h.name} (${t.label}) · 可用 ${hidden ? '****' : Formats.amount(available)}';
}

/// Hint under the buy funding-source dropdown: what will happen on save.
String _buySourceHint(
  int? sourceId,
  List<HoldingRow> holdings,
  String amountText, {
  required bool external,
  required bool hidden,
}) {
  if (external) return '本次买入只增加目标持仓。';
  final source = holdings.where((holding) => holding.id == sourceId).firstOrNull;
  if (source == null) return '请选择一项持仓扣款，或选择应用外资金。';
  final type = AssetType.fromStorage(source.assetType);
  final entered = double.tryParse(amountText.trim());
  final amount = entered != null && entered.isFinite ? entered : 0.0;
  if (type.isAmountBased) {
    if (amount <= 0 || hidden) return '保存时从 ${source.name} 扣款';
    return '从 ${source.name} 扣款 · 预计余额 ${Formats.money(source.quantity - amount, source.currency)}';
  }
  final unit = source.latestPrice > 0
      ? source.latestPrice
      : (source.costPrice > 0 ? source.costPrice : 1.0);
  if (amount <= 0 || hidden) return '保存时赎回 ${source.name} 用于本笔买入';
  final quantity = amount / unit;
  return '将赎回 ${source.name} 约 ${Formats.num(quantity)} 份 · 预计剩余 ${Formats.num(source.quantity - quantity)} 份';
}

void syncAmount(
  TextEditingController qtyCtrl,
  TextEditingController priceCtrl,
  TextEditingController amountCtrl, {
  TextEditingController? feeCtrl,
  bool isSell = false,
}) {
  final qty = double.tryParse(qtyCtrl.text.trim());
  final price = double.tryParse(priceCtrl.text.trim());
  if (qty != null && price != null) {
    final gross = qty * price;
    final parsedFee = feeCtrl == null
        ? 0.0
        : (double.tryParse(feeCtrl.text.trim()) ?? 0.0);
    final fee = parsedFee.isFinite && parsedFee > 0 ? parsedFee : 0.0;
    final net = isSell
        ? (gross - fee).clamp(0.0, double.infinity)
        : gross + fee;
    amountCtrl.text = net.toStringAsFixed(2);
  }
}

void syncFeeFromAmount(
  TextEditingController qtyCtrl,
  TextEditingController priceCtrl,
  TextEditingController amountCtrl,
  TextEditingController feeCtrl, {
  required bool isSell,
}) {
  final qty = double.tryParse(qtyCtrl.text.trim());
  final price = double.tryParse(priceCtrl.text.trim());
  final rawAmount = amountCtrl.text.trim();
  if (rawAmount.isEmpty) {
    feeCtrl.clear();
    return;
  }
  final actual = double.tryParse(rawAmount);
  if (qty == null ||
      price == null ||
      actual == null ||
      !qty.isFinite ||
      !price.isFinite ||
      !actual.isFinite ||
      qty <= 0 ||
      price <= 0 ||
      actual < 0) {
    return;
  }
  final gross = qty * price;
  final inferred = isSell ? gross - actual : actual - gross;
  if (inferred > 0.004) {
    feeCtrl.text = inferred.toStringAsFixed(2);
  } else {
    feeCtrl.clear();
  }
}

/// Dialog for recording account-level flows
/// (transfer/repayment, income, expense).
///
/// When [initialTargetId] points to a liability (e.g. tapping「去还款」on a
/// credit card) or when [accountId] only holds liabilities, the dialog
/// automatically enters repayment orientation: pre-filling the liability as
/// the target (`资金去向`) and unlocking all accounts' cash holdings as the
/// funding source (`资金来源`).
Future<void> showAccountTransactionDialog(
  BuildContext context,
  WidgetRef ref,
  int accountId, {
  int? initialTargetId,
  bool allowAnySource = false,
}) async {
  final List<HoldingRow> holdings;
  final List<AccountRow> accounts;
  try {
    holdings = await ref.read(holdingsProvider.future);
    accounts = await ref.read(accountsProvider.future);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('账户或持仓加载失败，请重试')),
      );
    }
    return;
  }
  if (!context.mounted) return;
  final moneyHoldings = holdings
      .where((h) {
        final t = AssetType.fromStorage(h.assetType);
        return !h.archived && (t.isAmountBased || t == AssetType.liability);
      })
      .toList();
  final allCashHoldings = moneyHoldings
      .where((h) => AssetType.fromStorage(h.assetType).isAmountBased)
      .toList();
  final accountHoldings =
      moneyHoldings.where((h) => h.accountId == accountId).toList();
  final cashAccountHoldings = accountHoldings
      .where((h) => AssetType.fromStorage(h.assetType).isAmountBased)
      .toList();
  final accountNames = {for (final account in accounts) account.id: account.name};

  final initialTarget = initialTargetId == null
      ? null
      : moneyHoldings.where((h) => h.id == initialTargetId).firstOrNull;
  final liabilityOnlyAccount =
      initialTarget == null &&
      !allowAnySource &&
      cashAccountHoldings.isEmpty &&
      accountHoldings.isNotEmpty;
  final isRepaymentPrefill =
      (initialTarget != null &&
          AssetType.fromStorage(initialTarget.assetType) ==
              AssetType.liability) ||
      liabilityOnlyAccount;

  final transferSourceHoldings = isRepaymentPrefill
      ? (allCashHoldings.isNotEmpty ? allCashHoldings : moneyHoldings)
      : allowAnySource
      ? moneyHoldings
      : accountHoldings;
  final incomeExpenseHoldings = (isRepaymentPrefill || allowAnySource)
      ? allCashHoldings
      : cashAccountHoldings;

  if (transferSourceHoldings.isEmpty && incomeExpenseHoldings.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('请先添加现金、存款或负债持仓')),
    );
    return;
  }

  final hidden = ref.read(hideAmountsProvider);
  final txnType = ValueNotifier<TransactionType>(TransactionType.transferOut);

  int? defaultSourceId;
  int? defaultTargetId;
  if (isRepaymentPrefill) {
    final repayTarget = initialTarget ?? accountHoldings.first;
    defaultTargetId = repayTarget.id;
    // Prefer the same-currency cash holding with the largest balance as default source.
    final sameCurrencyCash =
        allCashHoldings
            .where(
              (h) =>
                  h.id != repayTarget.id &&
                  h.currency.toUpperCase() ==
                      repayTarget.currency.toUpperCase(),
            )
            .toList()
          ..sort((a, b) => b.quantity.compareTo(a.quantity));
    defaultSourceId = sameCurrencyCash.firstOrNull?.id;
  } else if (allowAnySource) {
    defaultSourceId =
        allCashHoldings.firstOrNull?.id ?? transferSourceHoldings.firstOrNull?.id;
    defaultTargetId = null;
  } else {
    defaultSourceId = accountHoldings.firstOrNull?.id;
    defaultTargetId = null;
  }

  final sourceId = ValueNotifier<int?>(defaultSourceId);
  final targetId = ValueNotifier<int?>(defaultTargetId);
  final amountCtrl = TextEditingController();
  final unbilledCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  final occurredAt = ValueNotifier<DateTime>(DateTime.now());

  HoldingRow? findHolding(int? id) =>
      id == null ? null : moneyHoldings.where((h) => h.id == id).firstOrNull;

  var saving = false;
  String? saveError;
  final accountLabel = accountNames[accountId] ?? '账户 #$accountId';
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final palette = context.palette;
        final currentType = txnType.value;
        final currentTarget = findHolding(targetId.value);
        final targetIsLiability =
            currentTarget != null &&
            AssetType.fromStorage(currentTarget.assetType) ==
                AssetType.liability;
        final (headerIcon, headerColor, headerTitle, headerSubtitle) =
            switch (currentType) {
              TransactionType.income => (
                Icons.south_west_rounded,
                palette.up,
                '记流水',
                '${allowAnySource ? '全部账户' : accountLabel} · 记录资金收入',
              ),
              TransactionType.expense => (
                Icons.north_east_rounded,
                palette.down,
                '记流水',
                '${allowAnySource ? '全部账户' : accountLabel} · 记录资金支出',
              ),
              _ => (
                targetIsLiability
                    ? Icons.payments_outlined
                    : Icons.compare_arrows_rounded,
                palette.accent,
                isRepaymentPrefill && targetIsLiability ? '信用卡/负债还款' : '记流水',
                isRepaymentPrefill && targetIsLiability
                    ? '从现金账户扣款，归还「${currentTarget.name}」欠款'
                    : '${(allowAnySource || isRepaymentPrefill) ? '跨账户' : accountLabel} · 转账、还款与借款',
              ),
            };
        return PopScope(
          canPop: !saving,
          child: ModernDialog(
            icon: headerIcon,
            iconColor: headerColor,
            title: headerTitle,
            subtitle: headerSubtitle,
            closeDisabled: saving,
            body: AbsorbPointer(
              absorbing: saving,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Section 1: Flow type & accounts
                  DialogSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ValueListenableBuilder<TransactionType>(
                          valueListenable: txnType,
                          builder: (context, value, _) =>
                              SegmentedButton<TransactionType>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              textStyle: WidgetStatePropertyAll(
                                TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            segments: const [
                              ButtonSegment(
                                value: TransactionType.transferOut,
                                label: Text('转账/还款'),
                              ),
                              ButtonSegment(
                                value: TransactionType.income,
                                label: Text('收入'),
                              ),
                              ButtonSegment(
                                value: TransactionType.expense,
                                label: Text('支出'),
                              ),
                            ],
                            selected: {value},
                            onSelectionChanged: (s) => setState(() {
                              final next = s.first;
                              if (txnType.value != next) {
                                unbilledCtrl.clear();
                              }
                              txnType.value = next;
                              if (next == TransactionType.transferOut) {
                                if (!transferSourceHoldings.any(
                                  (h) => h.id == sourceId.value,
                                )) {
                                  sourceId.value =
                                      transferSourceHoldings.firstOrNull?.id;
                                }
                              } else {
                                if (!incomeExpenseHoldings.any(
                                  (h) => h.id == sourceId.value,
                                )) {
                                  sourceId.value =
                                      incomeExpenseHoldings.firstOrNull?.id;
                                }
                              }
                            }),
                          ),
                        ),
                        const SizedBox(height: 12),
                        ValueListenableBuilder<TransactionType>(
                          valueListenable: txnType,
                          builder: (context, value, _) {
                            if (value == TransactionType.transferOut) {
                              final canSwap =
                                  sourceId.value != null &&
                                  targetId.value != null &&
                                  transferSourceHoldings.any(
                                    (h) => h.id == targetId.value,
                                  ) &&
                                  moneyHoldings.any(
                                    (h) => h.id == sourceId.value,
                                  );
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  MoneyDropdown(
                                    label: isRepaymentPrefill
                                        ? '还款资金来源（扣款现金）'
                                        : '资金来源（现金扣款 / 负债借款）',
                                    holdings: transferSourceHoldings,
                                    accountNames: accountNames,
                                    value: sourceId,
                                    hidden: hidden,
                                    onChanged: () => setState(() {
                                      unbilledCtrl.clear();
                                    }),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Divider(
                                            height: 1,
                                            color: palette.borderSoft,
                                          ),
                                        ),
                                        if (canSwap)
                                          InkWell(
                                            borderRadius: BorderRadius.circular(
                                              T.rPill,
                                            ),
                                            onTap: () => setState(() {
                                              final prevSrc = sourceId.value;
                                              sourceId.value = targetId.value;
                                              targetId.value = prevSrc;
                                              unbilledCtrl.clear();
                                            }),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 2,
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.swap_vert_rounded,
                                                    size: 14,
                                                    color: palette.accent,
                                                  ),
                                                  const SizedBox(width: 2),
                                                  Text(
                                                    '互换方向',
                                                    style: palette.label(
                                                      size: 10.5,
                                                      color: palette.accent,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          )
                                        else
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                            ),
                                            child: Icon(
                                              Icons.arrow_downward_rounded,
                                              size: 14,
                                              color: palette.text3,
                                            ),
                                          ),
                                        Expanded(
                                          child: Divider(
                                            height: 1,
                                            color: palette.borderSoft,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  MoneyDropdown(
                                    label: isRepaymentPrefill
                                        ? '还款目标（负债账户）'
                                        : '资金去向（现金入账 / 负债还款）',
                                    holdings: moneyHoldings,
                                    accountNames: accountNames,
                                    value: targetId,
                                    hidden: hidden,
                                    onChanged: () => setState(() {
                                      unbilledCtrl.clear();
                                    }),
                                  ),
                                  const SizedBox(height: 8),
                                  ListenableBuilder(
                                    listenable: Listenable.merge([
                                      sourceId,
                                      targetId,
                                      amountCtrl,
                                      unbilledCtrl,
                                      occurredAt,
                                    ]),
                                    builder: (context, _) {
                                      final src = findHolding(sourceId.value);
                                      final tgt = findHolding(targetId.value);
                                      if (src == null || tgt == null) {
                                        return Text(
                                          '还款方向：现金（来源）→ 负债（去向）；借款方向：负债（来源）→ 现金（去向）',
                                          style: palette.label(
                                            size: 11,
                                            color: palette.text3,
                                          ),
                                        );
                                      }
                                      final isBackdated =
                                          todayKey(occurredAt.value) !=
                                          todayKey();
                                      return _TransferEffectBanner(
                                        source: src,
                                        target: tgt,
                                        amountText: amountCtrl.text,
                                        unbilledText: isBackdated
                                            ? ''
                                            : unbilledCtrl.text,
                                        backdated: isBackdated,
                                        hidden: hidden,
                                      );
                                    },
                                  ),
                                ],
                              );
                            }
                            if (incomeExpenseHoldings.isEmpty) {
                              return Text(
                                '当前暂无现金/存款类持仓，无法记录${value == TransactionType.income ? '收入' : '支出'}',
                                style: palette.label(
                                  size: 12,
                                  color: palette.warning,
                                ),
                              );
                            }
                            return MoneyDropdown(
                              label: value == TransactionType.income
                                  ? '收入入账持仓'
                                  : '支出扣款持仓',
                              holdings: incomeExpenseHoldings,
                              accountNames: accountNames,
                              value: sourceId,
                              hidden: hidden,
                              onChanged: () => setState(() {}),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Section 2: Amount, date, note
                  DialogSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            txnType,
                            sourceId,
                            targetId,
                            occurredAt,
                          ]),
                          builder: (context, _) {
                            final src = findHolding(sourceId.value);
                            final srcIsCash =
                                src == null ||
                                AssetType.fromStorage(
                                  src.assetType,
                                ).isAmountBased;
                            final isCashRepay =
                                txnType.value == TransactionType.transferOut &&
                                targetIsLiability &&
                                srcIsCash;
                            final isBackdated =
                                todayKey(occurredAt.value) != todayKey();
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TerminalTextField(
                                  controller: amountCtrl,
                                  label: isCashRepay
                                      ? '本次还款金额（账单金额）'
                                      : '金额',
                                  hint: isCashRepay ? '输入银行账单实际还款金额' : null,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                ),
                                if (isCashRepay && !isBackdated) ...[
                                  const SizedBox(height: 12),
                                  TerminalTextField(
                                    controller: unbilledCtrl,
                                    label: '还后剩余未出账单（选填）',
                                    hint: '留空则自动扣减且不扣成负数',
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        _TransactionDateField(value: occurredAt),
                        const SizedBox(height: 12),
                        TerminalTextField(
                          controller: noteCtrl,
                          label: '备注（可选）',
                        ),
                      ],
                    ),
                  ),
                  if (saveError != null) ...[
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
                        saveError!,
                        style: palette.label(size: 12, color: palette.up),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        final amount = double.tryParse(amountCtrl.text.trim());
                        if (amount == null || amount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('请填写有效金额')),
                          );
                          return;
                        }
                        final txnTypeValue = txnType.value;
                        if (txnTypeValue == TransactionType.transferOut &&
                            sourceId.value == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('请选择资金来源')),
                          );
                          return;
                        }
                        if (txnTypeValue == TransactionType.transferOut &&
                            targetId.value == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('请选择资金去向')),
                          );
                          return;
                        }
                        if (txnTypeValue == TransactionType.transferOut &&
                            sourceId.value == targetId.value) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('资金来源和去向不能相同')),
                          );
                          return;
                        }
                        // Upfront transfer checks (mirrors the service assertions so the
                        // user gets a precise message before anything is written):
                        // same-currency only, and a cash source cannot be overdrawn.
                        if (txnTypeValue == TransactionType.transferOut) {
                          final src = findHolding(sourceId.value);
                          final tgt = findHolding(targetId.value);
                          if (src != null &&
                              tgt != null &&
                              src.currency != tgt.currency) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '转账币种不一致：「${src.name}」(${src.currency}) 与「${tgt.name}」(${tgt.currency})',
                                  ),
                                  backgroundColor: context.palette.errorFill,
                                ),
                              );
                            }
                            return;
                          }
                          if (src != null) {
                            final st = AssetType.fromStorage(src.assetType);
                            if (st.isAmountBased &&
                                src.quantity + 1e-6 < amount) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      '「${src.name}」余额不足'
                                      '（可用 ${hidden ? '****' : Formats.amount(src.quantity)}）',
                                    ),
                                    backgroundColor: context.palette.errorFill,
                                  ),
                                );
                              }
                              return;
                            }
                          }
                        }
                        final srcHolding = findHolding(sourceId.value);
                        final tgtHolding = findHolding(targetId.value);
                        final isCashToLiabilityRepay =
                            txnTypeValue == TransactionType.transferOut &&
                            srcHolding != null &&
                            tgtHolding != null &&
                            AssetType.fromStorage(
                              srcHolding.assetType,
                            ).isAmountBased &&
                            AssetType.fromStorage(tgtHolding.assetType) ==
                                AssetType.liability;
                        final when = occurredAt.value;
                        final backdated = todayKey(when) != todayKey();
                        double? remainingUnbilled;
                        if (isCashToLiabilityRepay &&
                            !backdated &&
                            unbilledCtrl.text.trim().isNotEmpty) {
                          remainingUnbilled = double.tryParse(
                            unbilledCtrl.text.trim(),
                          );
                          if (remainingUnbilled == null ||
                              !remainingUnbilled.isFinite ||
                              remainingUnbilled < 0) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('剩余未出账单须为有效的非负数字'),
                              ),
                            );
                            return;
                          }
                        }
                        setState(() {
                          saving = true;
                          saveError = null;
                        });
                        try {
                          final service = ref.read(transactionServiceProvider);
                          final record = backdated
                              ? service.recordHistorical
                              : service.record;
                          final result = isCashToLiabilityRepay
                              ? await service.recordRepayment(
                                  accountId: srcHolding.accountId,
                                  sourceHoldingId: srcHolding.id,
                                  liabilityHoldingId: tgtHolding.id,
                                  amount: amount,
                                  remainingUnbilled: remainingUnbilled,
                                  currency: srcHolding.currency,
                                  occurredAt: when,
                                  note: noteCtrl.text.trim(),
                                )
                              : await record(
                                  accountId: srcHolding?.accountId ?? accountId,
                                  occurredAt: when,
                                  type: txnTypeValue,
                                  amount: amount,
                                  cashSourceId:
                                      txnTypeValue ==
                                          TransactionType.transferOut
                                      ? sourceId.value
                                      : null,
                                  cashTargetId:
                                      txnTypeValue ==
                                          TransactionType.transferOut
                                      ? targetId.value
                                      : sourceId.value,
                                  note: noteCtrl.text.trim(),
                                  currency: srcHolding?.currency ?? 'CNY',
                                );
                          if (!context.mounted) return;
                          if (!result.ok) {
                            setState(() {
                              saving = false;
                              saveError = _transactionError(
                                result.message,
                                hidden,
                              );
                            });
                            return;
                          }
                          final messenger = ScaffoldMessenger.of(context);
                          setState(() => saving = false);
                          Navigator.pop(context);
                          _markTransactionHistory(ref, backdated);
                          messenger.showSnackBar(
                            const SnackBar(content: Text('已记录')),
                          );
                        } catch (_) {
                          if (!context.mounted) return;
                          setState(() {
                            saving = false;
                            saveError = '记录失败，请重试';
                          });
                        }
                      },
                child: Text(saving ? '保存中…' : '保存'),
              ),
            ],
          ),
        );
      },
    ),
  );
  // Same exit-animation guard as above (see showHoldingTransactionDialog).
  await Future<void>.delayed(const Duration(milliseconds: 350));
  amountCtrl.dispose();
  unbilledCtrl.dispose();
  noteCtrl.dispose();
  txnType.dispose();
  sourceId.dispose();
  targetId.dispose();
  occurredAt.dispose();
}

class _TransferEffectBanner extends StatelessWidget {
  const _TransferEffectBanner({
    required this.source,
    required this.target,
    required this.amountText,
    this.unbilledText = '',
    this.backdated = false,
    required this.hidden,
  });

  final HoldingRow source;
  final HoldingRow target;
  final String amountText;
  final String unbilledText;
  final bool backdated;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final srcType = AssetType.fromStorage(source.assetType);
    final tgtType = AssetType.fromStorage(target.assetType);
    final srcDebt = srcType == AssetType.liability;
    final tgtDebt = tgtType == AssetType.liability;
    final parsed = double.tryParse(amountText.trim());
    final amount = parsed != null && parsed.isFinite && parsed > 0
        ? parsed
        : null;
    final parsedUnbilled = unbilledText.trim().isEmpty
        ? null
        : double.tryParse(unbilledText.trim());
    final unbilled =
        !backdated &&
            parsedUnbilled != null &&
            parsedUnbilled.isFinite &&
            parsedUnbilled >= 0
        ? parsedUnbilled
        : null;
    final amtStr = amount == null
        ? ''
        : (hidden ? ' ****' : ' ${Formats.money(amount, source.currency)}');

    late final String summary;
    late final bool warn;
    String? extraWarning;
    if (!srcDebt && tgtDebt) {
      warn = false;
      if (backdated) {
        summary = '补录历史还款：从「${source.name}」扣款$amtStr →「${target.name}」欠款减少$amtStr';
      } else if (unbilled != null) {
        final unbilledStr = hidden
            ? '****'
            : Formats.money(unbilled, target.currency);
        summary =
            '还款：从「${source.name}」扣款$amtStr →「${target.name}」同步为未出账单 $unbilledStr';
      } else if (amount != null && amount > target.quantity + 1e-6) {
        summary =
            '还款：从「${source.name}」扣款$amtStr →「${target.name}」欠款归零（自动补齐未记消费）';
      } else {
        summary = '还款：从「${source.name}」扣款$amtStr →「${target.name}」欠款减少$amtStr';
      }
    } else if (srcDebt && !tgtDebt) {
      summary = '借款：「${source.name}」欠款增加$amtStr →「${target.name}」余额增加$amtStr';
      warn = true;
      extraWarning = '注意：当前方向为负债借款（非还款），如需还款请互换方向';
    } else if (!srcDebt && !tgtDebt) {
      summary = '转账：「${source.name}」转出$amtStr →「${target.name}」转入$amtStr';
      warn = false;
    } else {
      summary = '负债划转：「${source.name}」欠款增加$amtStr →「${target.name}」欠款减少$amtStr';
      warn = true;
    }

    final tint = warn ? palette.warning : palette.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(T.rInput),
        border: Border.all(color: tint.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            summary,
            style: palette.label(
              size: 11.5,
              color: warn ? palette.warning : palette.text1,
            ),
          ),
          if (extraWarning != null) ...[
            const SizedBox(height: 3),
            Text(
              extraWarning,
              style: palette.label(size: 10.5, color: palette.warning),
            ),
          ],
        ],
      ),
    );
  }
}

class MoneyDropdown extends StatelessWidget {
  const MoneyDropdown({
    super.key,
    required this.label,
    required this.holdings,
    required this.value,
    required this.accountNames,
    this.hidden = false,
    this.onChanged,
  });

  final String label;
  final List<HoldingRow> holdings;
  final ValueNotifier<int?> value;
  final Map<int, String> accountNames;
  final bool hidden;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int?>(
      valueListenable: value,
      builder: (context, current, _) {
        final validCurrent =
            current != null && holdings.any((h) => h.id == current)
            ? current
            : null;
        return DropdownButtonFormField<int>(
          key: ValueKey('${label}_${validCurrent ?? 'none'}_${holdings.length}'),
          initialValue: validCurrent,
          isExpanded: true,
          style: TextStyle(fontSize: 13, color: context.palette.text1),
          decoration: terminalDecoration(label).copyWith(hintText: '请选择'),
          items: [
            for (final h in holdings)
              DropdownMenuItem(
                value: h.id,
                child: Text(
                  _moneyOptionLabel(h),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) {
            value.value = v;
            onChanged?.call();
          },
        );
      },
    );
  }

  String _moneyOptionLabel(HoldingRow h) {
    final acc = accountNames[h.accountId] ?? '账户 #${h.accountId}';
    final type = AssetType.fromStorage(h.assetType);
    if (type == AssetType.liability) {
      return '$acc · ${h.name} (${type.label})';
    }
    final bal = hidden ? '****' : Formats.amount(h.quantity);
    return '$acc · ${h.name} (${type.label} · 可用 $bal)';
  }
}
