import 'package:flutter/material.dart';

import '../../core/market_session.dart';
import '../tokens.dart';

/// Compact chip showing the current A-share session (交易中 / 午休 / 未开盘 /
/// 已收盘 / 休市).
class SessionChip extends StatelessWidget {
  const SessionChip({super.key, required this.session});

  final MarketSession session;

  @override
  Widget build(BuildContext context) {
    final (label, color, active) = switch (session) {
      MarketSession.open => ('交易中', context.palette.accent, true),
      MarketSession.lunch => ('午休', context.palette.text2, false),
      MarketSession.preOpen => ('未开盘', context.palette.text2, false),
      MarketSession.closed => ('已收盘', context.palette.text2, false),
      MarketSession.weekend => ('休市', context.palette.text3, false),
    };
    return Tooltip(
      message: 'A 股交易时段（北京时间，含节假日）',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: active ? 0.14 : 0.06),
          borderRadius: BorderRadius.circular(T.rInput),
          border: Border.all(
            color: color.withValues(alpha: active ? 0.4 : 0.2),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active) ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
