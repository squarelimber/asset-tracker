import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/formats.dart';
import '../../domain/legacy_cash_sale_migration.dart';
import '../../services/history_backfill_service.dart';
import '../tokens.dart';

Future<void> showRebuildHistoryDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final dao = container.read(daoProvider);
  final migrationService = LegacyCashSaleMigration(dao);
  final migrationPlan = await migrationService.plan();
  if (!context.mounted) return;

  var migrateLegacy = migrationPlan.hasChanges;
  final confirm = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('重建历史快照'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '将联网重新抓取历史收盘价与基金净值，重算全部历史净值快照。\n\n'
                '重建使用已有流水。原流水缺失的本金信息需要另行核对。'
                '需要数秒，期间请保持网络畅通。',
              ),
              if (migrationPlan.hasChanges) ...[
                const SizedBox(height: T.s3),
                Container(
                  decoration: BoxDecoration(
                    color: context.palette.surface2,
                    borderRadius: BorderRadius.circular(T.rInput),
                    border: Border.all(color: context.palette.borderSoft),
                  ),
                  child: CheckboxListTile(
                    value: migrateLegacy,
                    onChanged: (v) =>
                        setDialogState(() => migrateLegacy = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: T.s2,
                      vertical: T.s1,
                    ),
                    dense: true,
                    title: Text(
                      '同时迁移 ${migrationPlan.totalFlowCount} 笔旧版结转流水至新口径',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: context.palette.text1,
                      ),
                    ),
                    subtitle: Text(
                      '涉及 ${migrationPlan.affectedCashNames.join('、')}：将旧版卖出回款的已实现盈亏归还到原卖出标的，并同步还原受影响的成本，消除现金账户历史假盈亏。',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.palette.text2,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始重建'),
          ),
        ],
      ),
    ),
  );
  if (confirm != true || !context.mounted) return;

  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final errorFill = context.palette.errorFill;
  final marketService = container.read(marketServiceProvider);
  final backfillService = container.read(historyBackfillServiceProvider);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _RebuildProgressDialog(),
    ),
  );

  BackfillResult result;
  var migratedFlows = 0;
  DateTime? migrationStamp;
  try {
    if (migrateLegacy) {
      final applied = await migrationService.apply();
      migratedFlows = applied.totalFlowCount;
      migrationStamp = applied.appliedAt;
    }
    // Refresh quotes FIRST so the forced rebuild prices today from fresh
    // quotes; the rebuild itself covers today with the same replay cost
    // basis as every earlier day. Overwriting today afterwards with
    // PortfolioCalculator would give it a different cost basis (the
    // replay-vs-current cost gaps on traded holdings), surfacing as a fake
    // daily return.
    await marketService.refreshAll();
    final now = DateTime.now();
    // Only bump `backfillNow` past `migrationStamp` when it stays on today's
    // calendar date; never generate future-dated snapshots if a peer had clock skew.
    final backfillNow =
        migrationStamp != null &&
            migrationStamp.isAfter(now) &&
            todayKey(migrationStamp) == todayKey(now)
        ? migrationStamp
        : now;
    result =
        await container
            .read(historySyncQueueProvider)
            .run(
              () => backfillService.backfill(
                forceRebuild: true,
                now: backfillNow,
              ),
            ) ??
        const BackfillResult(ok: false, days: 0, holdings: 0);
  } catch (error) {
    result = BackfillResult(
      ok: false,
      days: 0,
      holdings: 0,
      message: '重建失败：$error',
    );
  } finally {
    container.invalidate(cnyRatesProvider);
    container.invalidate(priceCacheProvider);
  }
  if (navigator.mounted) navigator.pop();
  if (messenger?.mounted != true) return;
  final String snackText;
  if (migratedFlows > 0) {
    if (result.ok) {
      snackText = result.message == null
          ? '已迁移 $migratedFlows 笔旧版结转流水并重建历史快照'
          : '已迁移 $migratedFlows 笔旧版结转流水；${result.message}';
    } else {
      snackText =
          '已迁移 $migratedFlows 笔旧版结转流水，但历史快照重建未完成：'
          '${result.message ?? '请检查网络后重新点击重建历史快照'}';
    }
  } else {
    snackText = result.message ?? (result.ok ? '历史快照已重建' : '重建未完成');
  }
  messenger!.showSnackBar(
    SnackBar(
      content: Text(snackText),
      backgroundColor: result.ok ? null : errorFill,
    ),
  );
}

/// Blocking progress indicator for the manual history rebuild. Not dismissible:
/// a rebuild that is interrupted mid-flight is exactly how days end up frozen
/// on intraday prices.
class _RebuildProgressDialog extends StatelessWidget {
  const _RebuildProgressDialog();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: T.s3),
            Expanded(child: Text('正在重建历史快照…', style: context.palette.label())),
          ],
        ),
      ),
    );
  }
}
