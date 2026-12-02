import 'package:flutter/material.dart';

import '../../core/formats.dart';
import '../tokens.dart';
import 'terminal_card.dart';

class QuoteRow {
  const QuoteRow({
    required this.code,
    required this.name,
    required this.price,
    required this.change,
    required this.changePct,
    this.unit,
    this.fxSymbol,
  });

  final String code;
  final String name;
  final double price;
  final double change;
  final double changePct;
  final String? unit;
  final String? fxSymbol;
}

class QuoteTable extends StatelessWidget {
  const QuoteTable({
    super.key,
    required this.group,
    required this.rows,
    this.onQuoteTap,
    this.sessionLabel,
    this.sessionOpen = false,
  });

  final String group;
  final List<QuoteRow> rows;
  final void Function(QuoteRow)? onQuoteTap;
  final String? sessionLabel;
  final bool sessionOpen;

  @override
  Widget build(BuildContext context) {
    return TerminalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  group,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: context.palette.text1,
                  ),
                ),
              ),
              if (sessionLabel != null)
                Text(
                  sessionLabel!,
                  style: context.palette.label(
                    size: 11,
                    color: sessionOpen ? context.palette.accent : context.palette.text3,
                  ),
                ),
            ],
          ),
          const SizedBox(height: T.s2),
          Row(
            children: [
              Expanded(
                flex: 4,
                child: Text('名称', style: context.palette.label(size: 11, color: context.palette.text3)),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  '最新',
                  textAlign: TextAlign.right,
                  style: context.palette.label(size: 11, color: context.palette.text3),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  '涨跌幅',
                  textAlign: TextAlign.right,
                  style: context.palette.label(size: 11, color: context.palette.text3),
                ),
              ),
            ],
          ),
          for (final r in rows)
            InkWell(
              onTap: onQuoteTap == null ? null : () => onQuoteTap!(r),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: context.palette.borderSoft)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            r.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: context.palette.text1,
                            ),
                          ),
                          if (r.unit != null && r.unit != 'point')
                            Text(
                              r.unit!,
                              style: context.palette.label(size: 11, color: context.palette.text3),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          r.fxSymbol != null
                              ? r.price.toStringAsFixed(4)
                              : Formats.num(r.price),
                          style: context.palette.mono(size: 13),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          '${r.changePct >= 0 ? '+' : ''}${Formats.pct(r.changePct)}',
                          style: context.palette.mono(
                            size: 12,
                            color: context.palette.changeColor(r.changePct),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
