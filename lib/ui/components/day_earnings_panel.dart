import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/formats.dart';
import '../../domain/daily_earnings.dart';
import '../pages/holdings/open_holding_details.dart';
import '../tokens.dart';
import 'terminal_card.dart';
import 'earnings_issue_notice.dart';

/// Shared by calendar and trend drill-down. Its header and rows describe the
/// same pair of recorded snapshots, not two independent valuation requests.
class DayEarningsPanel extends ConsumerWidget {
  const DayEarningsPanel({super.key, required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(
      earningsBreakdownProvider(DateUtils.dateOnly(date)),
    );
    final hidden = ref.watch(hideAmountsProvider);
    String money(double value) =>
        hidden ? Formats.masked() : Formats.money(value);
    String signed(double value) => hidden
        ? Formats.masked()
        : '${value >= 0 ? '+' : ''}${Formats.money(value)}';
    return TerminalCard(
      margin: EdgeInsets.zero,
      child: detail.when(
        skipLoadingOnReload: true,
        skipLoadingOnRefresh: true,
        loading: () => const SizedBox(
          height: 80,
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (error, stack) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('收益明细加载失败', style: TextStyle(color: context.palette.text2)),
            TextButton(
              onPressed: () => ref.invalidate(snapshotsProvider),
              child: const Text('重试'),
            ),
          ],
        ),
        data: (data) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              data.spansMultipleDays
                  ? '${nextSnapshotDate(data.baselineDate!)} 至 ${data.date} 区间收益明细'
                  : '${Formats.date(date)} 当日收益明细',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              data.profit == null
                  ? '该日尚无快照，暂不能计算当日收益'
                  : data.spansMultipleDays
                  ? '中间缺少快照 · 区间收益 ${signed(data.profit!)}'
                  : '日历收益 ${signed(data.profit!)}',
              style: context.palette.mono(
                size: 13,
                color: data.profit == null
                    ? context.palette.text2
                    : context.palette.changeColor(data.profit!),
              ),
            ),
            const SizedBox(height: 8),
            if (data.attributionIssue case final issue?)
              EarningsIssueNotice(issue: issue)
            else if (!data.verified && data.profit != null)
              Text(
                data.issue ??
                    (kIsWeb
                        ? '持仓明细与总收益无法核对。请在手机或桌面端重建历史快照后同步。'
                        : '持仓明细与总收益无法核对，请重建历史快照后重试。'),
                style: TextStyle(
                  fontSize: 12,
                  color: context.palette.warning,
                  height: 1.6,
                ),
              ),
            if (data.verified) ...[
              Text(
                data.baselineDate == null
                    ? '首个快照日无前日基准，收益记为 0'
                    : '对比基准 ${data.baselineDate}；明细合计 ${signed(data.detailTotal)}',
                style: TextStyle(
                  fontSize: 11,
                  color: context.palette.text2,
                  height: 1.6,
                ),
              ),
              const Divider(height: 24),
              for (final row in data.rows)
                InkWell(
                  onTap: () => openHoldingDetails(context, row.holdingId),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        Icon(row.type.icon, size: 16, color: context.palette.dataColor(row.type.color)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                row.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                              Text(
                                '市值 ${money(row.value)}',
                                style: context.palette.mono(size: 11, color: context.palette.text3),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          signed(row.profit),
                          style: context.palette.mono(
                            size: 13,
                            color: context.palette.changeColor(row.profit),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: context.palette.text3,
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                '当日收益根据相邻快照计算，分项剔除内部资金流转带来的历史收益迁移；负债不计入投资收益。合计按原始精度计算，分项四舍五入可能产生分币尾差。',
                style: TextStyle(fontSize: 11, color: context.palette.text3, height: 1.6),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
