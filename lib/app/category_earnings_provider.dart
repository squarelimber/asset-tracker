import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/category_earnings.dart';
import 'providers.dart';

typedef CategoryEarningsPeriod = ({String from, String to});

/// Shares recorded historical values with the calendar. Current holdings are
/// used only to resolve the allocation category, never to reprice history.
///
/// Watches [holdingsStructureProvider] so 15-second live quote updates do not
/// reload the report, and computes synchronously when upstream streams already
/// have cached values to eliminate initial-frame spinner flicker.
final categoryEarningsProvider = FutureProvider.autoDispose
    .family<CategoryEarningsReport, CategoryEarningsPeriod>((ref, period) {
      if (hasReadyAsyncValue(ref.read(snapshotsProvider)) &&
          hasReadyAsyncValue(ref.read(holdingsStructureProvider)) &&
          hasReadyAsyncValue(ref.read(transactionsProvider))) {
        final snapshots = ref.watch(snapshotsProvider).requireValue;
        final holdings = ref
            .watch(holdingsStructureProvider)
            .requireValue
            .items;
        final transactions = ref.watch(transactionsProvider).requireValue;
        return categoryEarningsOf(
          snapshots,
          holdings: holdings,
          transactions: transactions,
          from: period.from,
          to: period.to,
        );
      }
      final snapshotsFuture = ref.watch(snapshotsProvider.future);
      final holdingsFuture = ref.watch(holdingsProvider.future);
      final transactionsFuture = ref.watch(transactionsProvider.future);
      return () async {
        final snapshots = await snapshotsFuture;
        final holdings = await holdingsFuture;
        final transactions = await transactionsFuture;
        return categoryEarningsOf(
          snapshots,
          holdings: holdings,
          transactions: transactions,
          from: period.from,
          to: period.to,
        );
      }();
    });
