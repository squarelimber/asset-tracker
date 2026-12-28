import 'package:flutter/material.dart';

import '../../../core/formats.dart';
import '../../../data/database.dart';
import '../../../domain/holding_kline.dart';
import '../../../services/market/global_quote_source.dart';
import '../../../services/market/market_data_source.dart';
import '../../components/delta_text.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import 'watchlist_store.dart';

enum ChangePillMode { pct, amount, costDistance }

extension ChangePillModeLabel on ChangePillMode {
  String get label => switch (this) {
    ChangePillMode.pct => '今日涨跌%',
    ChangePillMode.amount => '今日涨跌额',
    ChangePillMode.costDistance => '距成本价%',
  };

  ChangePillMode get next => switch (this) {
    ChangePillMode.pct => ChangePillMode.amount,
    ChangePillMode.amount => ChangePillMode.costDistance,
    ChangePillMode.costDistance => ChangePillMode.pct,
  };
}

class HeldMarketEntry {
  const HeldMarketEntry({
    required this.instrumentKey,
    required this.name,
    required this.symbol,
    required this.klineSymbol,
    required this.badge,
    required this.currency,
    required this.price,
    required this.change,
    required this.changePct,
    required this.unitCost,
    required this.holdings,
  });

  final String instrumentKey;
  final String name;
  final String symbol;
  final String? klineSymbol;
  final String badge;
  final String currency;
  final double price;
  final double? change;
  final double? changePct;
  final double? unitCost;
  final List<HoldingRow> holdings;

  double? get costDistancePct =>
      (unitCost != null && unitCost! > 0 && price > 0)
      ? (price - unitCost!) / unitCost!
      : null;
}

class SelectedMarketTarget {
  const SelectedMarketTarget({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.price,
    this.currency,
    this.change,
    this.changePct,
    this.unitCost,
    this.unit,
    this.fxSymbol,
    this.klineSymbol,
    this.heldInstrumentKey,
    this.heldRows,
    this.watchlistItem,
  });

  final String id;
  final String title;
  final String subtitle;
  final String badge;
  final double price;
  final String? currency;
  final double? change;
  final double? changePct;
  final double? unitCost;
  final String? unit;
  final String? fxSymbol;
  final String? klineSymbol;
  final String? heldInstrumentKey;
  final List<HoldingRow>? heldRows;
  final WatchlistItem? watchlistItem;
}

class MacroBarometerStrip extends StatelessWidget {
  const MacroBarometerStrip({
    super.key,
    required this.items,
    required this.twoByTwo,
    required this.selectedId,
    required this.onTap,
  });

  final List<GlobalQuote> items;
  final bool twoByTwo;
  final String? selectedId;
  final void Function(GlobalQuote) onTap;

  @override
  Widget build(BuildContext context) {
    Widget buildCard(GlobalQuote q) {
      final p = context.palette;
      final isDark = p.brightness == Brightness.dark;
      final active = selectedId == 'global:${q.code}';
      final changeColor = p.changeColor(q.changePct);
      final baseBg = active ? p.surface2 : p.surface;
      final tintStart = Color.alphaBlend(
        changeColor.withValues(alpha: isDark ? 0.14 : 0.10),
        baseBg,
      );
      final tintEnd = Color.alphaBlend(
        changeColor.withValues(alpha: isDark ? 0.03 : 0.02),
        baseBg,
      );
      final borderColor = active
          ? p.accent
          : Color.alphaBlend(
              changeColor.withValues(alpha: isDark ? 0.34 : 0.28),
              p.border,
            );
      final changeAmt = q.fxSymbol != null
          ? '${q.change >= 0 ? '+' : ''}${q.change.toStringAsFixed(4)}'
          : '${q.change >= 0 ? '+' : ''}${Formats.smartNum(q.change)}';
      final changePctText =
          '${q.changePct >= 0 ? '+' : ''}${Formats.pct(q.changePct)}';

      return InkWell(
        borderRadius: BorderRadius.circular(T.rCard),
        onTap: () => onTap(q),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [tintStart, tintEnd],
            ),
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(
              color: borderColor,
              width: active ? 1.3 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      q.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: p.text2,
                      ),
                    ),
                  ),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: changeColor.withValues(alpha: 0.85),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  q.fxSymbol != null
                      ? q.price.toStringAsFixed(4)
                      : Formats.num(q.price),
                  style: p.mono(
                    size: 16,
                    weight: FontWeight.w700,
                    color: p.text1,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      changePctText,
                      style: p.mono(
                        size: 11.5,
                        weight: FontWeight.w700,
                        color: changeColor,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      changeAmt,
                      style: p.mono(
                        size: 10.5,
                        weight: FontWeight.w500,
                        color: changeColor.withValues(alpha: 0.82),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!twoByTwo) {
      return Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: T.s2),
            Expanded(child: buildCard(items[i])),
          ],
        ],
      );
    }

    final firstRow = items.take(2).toList();
    final secondRow = items.skip(2).take(2).toList();
    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < firstRow.length; i++) ...[
              if (i > 0) const SizedBox(width: T.s2),
              Expanded(child: buildCard(firstRow[i])),
            ],
            if (firstRow.length == 1) const Expanded(child: SizedBox()),
          ],
        ),
        if (secondRow.isNotEmpty) ...[
          const SizedBox(height: T.s2),
          Row(
            children: [
              for (var i = 0; i < secondRow.length; i++) ...[
                if (i > 0) const SizedBox(width: T.s2),
                Expanded(child: buildCard(secondRow[i])),
              ],
              if (secondRow.length == 1) const Expanded(child: SizedBox()),
            ],
          ),
        ],
      ],
    );
  }
}

class HeldQuoteRow extends StatelessWidget {
  const HeldQuoteRow({
    super.key,
    required this.entry,
    required this.pillMode,
    required this.selected,
    required this.showTopBorder,
    required this.onTap,
    required this.onPillTap,
  });

  final HeldMarketEntry entry;
  final ChangePillMode pillMode;
  final bool selected;
  final bool showTopBorder;
  final VoidCallback onTap;
  final VoidCallback onPillTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (pillText, pillVal) = switch (pillMode) {
      ChangePillMode.pct => (
        entry.changePct == null
            ? '--'
            : '${entry.changePct! >= 0 ? '+' : ''}${Formats.pct(entry.changePct!)}',
        entry.changePct,
      ),
      ChangePillMode.amount => (
        entry.change == null
            ? '--'
            : '${entry.change! >= 0 ? '+' : ''}${Formats.smartNum(entry.change!)}',
        entry.change,
      ),
      ChangePillMode.costDistance => (
        entry.costDistancePct == null
            ? '--'
            : '${entry.costDistancePct! >= 0 ? '+' : ''}${Formats.pct(entry.costDistancePct!)}',
        entry.costDistancePct,
      ),
    };
    final pillColor = pillVal == null ? p.text3 : p.changeColor(pillVal);

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? p.surface2 : null,
          border: showTopBorder
              ? Border(top: BorderSide(color: p.borderSoft))
              : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.text1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.symbol,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: p.mono(size: 11, color: p.text3),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          entry.badge,
                          style: p.label(size: 11, color: p.text2),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: T.s2),
            SizedBox(
              width: 78,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  entry.price > 0 ? Formats.smartNum(entry.price) : '--',
                  style: p.mono(
                    size: 13,
                    weight: FontWeight.w600,
                    color: p.text1,
                  ),
                ),
              ),
            ),
            const SizedBox(width: T.s2),
            InkWell(
              borderRadius: BorderRadius.circular(T.rInput),
              onTap: onPillTap,
              child: Container(
                width: 78,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: pillColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(T.rInput),
                  border: Border.all(color: pillColor.withValues(alpha: 0.35)),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    pillText,
                    style: p.mono(
                      size: 11,
                      weight: FontWeight.w600,
                      color: pillColor,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WatchlistQuoteRow extends StatelessWidget {
  const WatchlistQuoteRow({
    super.key,
    required this.item,
    required this.quote,
    required this.pillMode,
    required this.selected,
    required this.showTopBorder,
    required this.onTap,
    required this.onPillTap,
    required this.onRemove,
  });

  final WatchlistItem item;
  final MarketQuote? quote;
  final ChangePillMode pillMode;
  final bool selected;
  final bool showTopBorder;
  final VoidCallback onTap;
  final VoidCallback onPillTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final showAmt = pillMode == ChangePillMode.amount;
    final pillVal = showAmt ? quote?.change : quote?.changePct;
    final pillText = pillVal == null
        ? '--'
        : showAmt
        ? '${pillVal >= 0 ? '+' : ''}${Formats.smartNum(pillVal)}'
        : '${pillVal >= 0 ? '+' : ''}${Formats.pct(pillVal)}';
    final pillColor = pillVal == null ? p.text3 : p.changeColor(pillVal);

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? p.surface2 : null,
          border: showTopBorder
              ? Border(top: BorderSide(color: p.borderSoft))
              : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: p.text1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.symbol.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: p.mono(size: 11, color: p.text3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: T.s2),
            SizedBox(
              width: 72,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  quote != null && quote!.price > 0
                      ? Formats.smartNum(quote!.price)
                      : '--',
                  style: p.mono(
                    size: 13,
                    weight: FontWeight.w600,
                    color: p.text1,
                  ),
                ),
              ),
            ),
            const SizedBox(width: T.s2),
            InkWell(
              borderRadius: BorderRadius.circular(T.rInput),
              onTap: onPillTap,
              child: Container(
                width: 72,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: pillColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(T.rInput),
                  border: Border.all(color: pillColor.withValues(alpha: 0.35)),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    pillText,
                    style: p.mono(
                      size: 11,
                      weight: FontWeight.w600,
                      color: pillColor,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '移出自选',
              icon: Icon(Icons.close, size: 16, color: p.text3),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class DesktopQuoteDetailPane extends StatelessWidget {
  const DesktopQuoteDetailPane({
    super.key,
    required this.target,
    required this.watchlist,
    required this.onOpenKline,
    required this.onOpenInstrument,
    required this.onToggleWatchlist,
    this.hidden = false,
  });

  final SelectedMarketTarget? target;
  final List<WatchlistItem> watchlist;
  final void Function(String symbol, String? name) onOpenKline;
  final void Function(String key, String title) onOpenInstrument;
  final void Function(WatchlistItem item) onToggleWatchlist;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = target;
    if (t == null) {
      return TerminalCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: T.s5),
          child: Center(
            child: Text('点击左侧任意标的查看行情详情与 K 线', style: p.label(size: 13)),
          ),
        ),
      );
    }

    final costDist = (t.unitCost != null && t.unitCost! > 0 && t.price > 0)
        ? (t.price - t.unitCost!) / t.unitCost!
        : null;
    final inWatchlist =
        t.watchlistItem != null &&
        watchlist.any(
          (e) => klineSymbolsMatch(e.symbol, t.watchlistItem!.symbol),
        );

    return ListView(
      children: [
        TerminalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: p.text1,
                                ),
                              ),
                            ),
                            const SizedBox(width: T.s2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: p.surface2,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                t.badge,
                                style: p.label(size: 11, color: p.text2),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          t.subtitle,
                          style: p.mono(size: 12, color: p.text3),
                        ),
                      ],
                    ),
                  ),
                  if (t.watchlistItem != null)
                    OutlinedButton.icon(
                      onPressed: () => onToggleWatchlist(t.watchlistItem!),
                      icon: Icon(
                        inWatchlist
                            ? Icons.check_circle_outline
                            : Icons.add_circle_outline,
                        size: 16,
                      ),
                      label: Text(inWatchlist ? '已关注' : '加自选'),
                    ),
                ],
              ),
              const SizedBox(height: T.s4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    t.price > 0
                        ? (t.fxSymbol != null
                              ? t.price.toStringAsFixed(4)
                              : Formats.smartNum(t.price))
                        : '--',
                    style: p.mono(
                      size: 28,
                      weight: FontWeight.w700,
                      color: p.text1,
                    ),
                  ),
                  if (t.unit != null && t.unit != 'point') ...[
                    const SizedBox(width: T.s2),
                    Text(t.unit!, style: p.label(size: 12)),
                  ],
                  if (t.currency != null && t.fxSymbol == null) ...[
                    const SizedBox(width: T.s2),
                    Text(t.currency!, style: p.mono(size: 12, color: p.text3)),
                  ],
                ],
              ),
              const SizedBox(height: T.s2),
              if (t.changePct != null)
                DeltaText(
                  value: t.changePct!,
                  text:
                      '今日 ${t.changePct! >= 0 ? '+' : ''}${Formats.pct(t.changePct!)}'
                      '${t.change != null ? '  (${t.change! >= 0 ? '+' : ''}${Formats.smartNum(t.change!)})' : ''}',
                ),
              if (t.fxSymbol != null) ...[
                const SizedBox(height: T.s2),
                Text(
                  '1 ${t.fxSymbol} = ${t.price.toStringAsFixed(4)} CNY',
                  style: p.mono(size: 13, color: p.text2),
                ),
              ],
              if (t.unitCost != null && t.unitCost! > 0) ...[
                const SizedBox(height: T.s3),
                Container(
                  padding: const EdgeInsets.all(T.s3),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(T.rCard),
                    border: Border.all(color: p.borderSoft),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('持仓交易均价', style: p.label(size: 11)),
                            const SizedBox(height: 2),
                            Text(
                              hidden
                                  ? Formats.masked()
                                  : Formats.smartNum(t.unitCost!),
                              style: p.mono(
                                size: 15,
                                weight: FontWeight.w600,
                                color: p.text1,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('现价距成本', style: p.label(size: 11)),
                            const SizedBox(height: 2),
                            Text(
                              costDist == null
                                  ? '--'
                                  : '${costDist >= 0 ? '+' : ''}${Formats.pct(costDist)}',
                              style: p.mono(
                                size: 15,
                                weight: FontWeight.w700,
                                color: costDist == null
                                    ? p.text3
                                    : p.changeColor(costDist),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: T.s4),
              Wrap(
                spacing: T.s2,
                runSpacing: T.s2,
                children: [
                  if (t.klineSymbol != null)
                    FilledButton.icon(
                      onPressed: () => onOpenKline(t.klineSymbol!, t.title),
                      icon: const Icon(Icons.candlestick_chart_outlined, size: 17),
                      label: const Text('查看日 / 周 / 月 K 线'),
                    ),
                  if (t.heldInstrumentKey != null)
                    OutlinedButton.icon(
                      onPressed: () =>
                          onOpenInstrument(t.heldInstrumentKey!, t.title),
                      icon: const Icon(Icons.pie_chart_outline, size: 17),
                      label: const Text('查看跨账户持仓详情'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
