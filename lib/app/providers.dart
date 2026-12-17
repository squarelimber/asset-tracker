import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/history_sync.dart';
import '../core/formats.dart';
import '../core/symbols.dart';
import '../core/ui_prefs.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import '../domain/daily_earnings.dart';
import '../domain/earnings_breakdown.dart';
import '../domain/external_sale_gains.dart';
import '../domain/holding_valuation.dart';
import '../domain/holding_details.dart';
import '../domain/holding_trade_cost.dart';
import '../domain/instrument_registry.dart';
import '../domain/performance_metrics.dart';
import '../domain/portfolio_intraday.dart';
import '../domain/product_monthly_earnings.dart';
import '../domain/transaction_service.dart';
import '../domain/transaction_identity.dart';
import '../services/alert_notification_service.dart';
import '../services/history_backfill_service.dart';
import '../services/notification_service.dart';
import '../services/market/market_service.dart';
import '../services/market/security_search_source.dart';
import '../services/market/server_market_proxy.dart';
import '../services/market/trading_calendar_service.dart';
import '../core/market_session.dart';
import '../services/product_earnings_service.dart';
import '../services/snapshot_service.dart';
import '../sync/event_sync_service.dart';
import '../sync/sync_service.dart';

/// App-wide database instance.
final databaseProvider = Provider<AppDatabase>((ref) => AppDatabase());

/// Current session's privacy toggle. The app entry point initializes it from
/// the saved startup preference, while the eye button only affects the session.
final hideAmountsProvider = StateProvider<bool>((ref) => true);

final hideAmountsOnStartupProvider = StreamProvider<bool>((ref) {
  return ref
      .watch(daoProvider)
      .watchSetting(hideAmountsOnStartupKey)
      .map((value) => value == 'true');
});

final appColorPresetProvider = StreamProvider<AppColorPreset>((ref) {
  return ref
      .watch(daoProvider)
      .watchSetting(appColorPresetKey)
      .map(AppColorPreset.fromStorage)
      .distinct();
});

/// 总览页焦点滚轮卡的每面停留时长（毫秒），存在 settings 表里。
///
/// 与 [hideAmountsProvider] 不同，这一项是**持久化**的：卡片节奏是偏好而
/// 非临时开关，重启后应当记住。脏值（0 / 负数 / 非数字）一律回退默认 ——
/// 0 会让卡片每帧都排一次翻转，疯狂打转。
final spotlightHoldMsProvider = StreamProvider<int>((ref) {
  return ref.watch(daoProvider).watchSetting(spotlightHoldMsKey).map((raw) {
    final ms = int.tryParse(raw ?? '');
    return (ms != null && ms > 0) ? ms : defaultSpotlightHoldMs;
  }).distinct();
});

/// Identity of the installed build, e.g. `0.9.9+35`; `未知` when the platform
/// cannot report it. Shown in Settings → 关于 so a bug report can state exactly
/// which build it came from.
///
/// Read from the platform package instead of a compiled-in constant: a
/// constant would be a second source of truth for the version, free to drift
/// from what is actually installed.
final appVersionProvider = FutureProvider<String>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty
        ? info.version
        : '${info.version}+${info.buildNumber}';
  } catch (_) {
    // No platform channel (widget tests) or no package metadata (a web host
    // that does not serve version.json): fall back instead of failing the
    // whole settings page.
    return '未知';
  }
});

/// Data access layer.
final daoProvider = Provider<AssetDao>(
  (ref) => AssetDao(ref.watch(databaseProvider)),
);

/// Transaction recording / linkage engine.
final transactionServiceProvider = Provider<TransactionService>(
  (ref) => TransactionService(ref.watch(daoProvider)),
);

/// Per-day holding breakdown for the trend chart tap detail.
final holdingDetailServiceProvider = Provider<HoldingDetailService>(
  (ref) => HoldingDetailService(ref.watch(daoProvider)),
);

/// CNY per unit for every non-CNY currency used by any holding.
/// Watches [holdingsStructureProvider] when ready so 15-second live quote
/// updates never re-trigger FX fetches or rebuild downstream snapshot streams.
final cnyRatesProvider = FutureProvider<Map<String, double>>((ref) async {
  final List<HoldingRow> holdings =
      hasReadyAsyncValue(ref.read(holdingsStructureProvider))
      ? ref.watch(holdingsStructureProvider).requireValue.items
      : await ref.watch(holdingsProvider.future);
  final currencies = holdings
      .map((h) => h.currency)
      .where((c) => c != 'CNY')
      .toSet()
      .toList();
  return ref.read(marketServiceProvider).loadCnyRates(currencies);
});

/// Ledger currencies may outlive the holdings using them.
final transactionCnyRatesProvider = FutureProvider<Map<String, double>>((
  ref,
) async {
  final txns = ref.watch(transactionsProvider.future);
  final holdingRates = ref.watch(cnyRatesProvider.future);
  final market = ref.watch(marketServiceProvider);
  final currencies = (await txns)
      .map((row) => row.currency.toUpperCase())
      .toSet();
  final rates = Map<String, double>.of(await holdingRates);
  final missing = currencies.where((code) {
    final rate = rates[code];
    return code != 'CNY' && (rate == null || !rate.isFinite || rate <= 0);
  }).toList();
  if (missing.isNotEmpty) {
    rates.addAll(await market.loadCnyRates(missing));
  }
  return rates;
});

/// Self-hosted `/api/market/*` cache proxy client (transparently falls back
/// to direct sources when no sync server URL is configured).
final serverMarketProxyProvider = Provider<ServerMarketProxyClient>((ref) {
  final dao = ref.watch(daoProvider);
  final proxy = ServerMarketProxyClient(() async {
    final url = await dao.getSetting(SyncSettingsKeys.serverUrl);
    if (url == null || url.trim().isEmpty) return null;
    final token = await dao.getSetting(SyncSettingsKeys.token);
    return (url: url, token: token);
  });
  ref.onDispose(proxy.close);
  return proxy;
});

/// Market data orchestration engine.
final marketServiceProvider = Provider<MarketService>(
  (ref) => MarketService(
    ref.watch(daoProvider),
    proxy: ref.watch(serverMarketProxyProvider),
  ),
);

/// Security catalog / name lookup source (shared by add/edit holding dialogs).
final securitySearchSourceProvider = Provider<SecuritySearchSource>((ref) {
  final source = SecuritySearchSource();
  ref.onDispose(source.close);
  return source;
});

/// A-share trading-day calendar fetched from Eastmoney and installed into
/// the session helpers ([setLiveTradingDays]) so A-share session/holiday
/// decisions use the authoritative calendar (including 调休). Reads the
/// cached set immediately; re-fetches on the Dec 1 rollover (next year), when
/// the current year's entry is missing, or when the cache is not from today.
///
/// Coverage stops at the newest observed trading day, so a pre-open fetch
/// cannot mark today's still-unpublished session as 休市.
final tradingCalendarProvider = FutureProvider<void>((ref) async {
  final calendar = TradingCalendarService(ref.watch(daoProvider));
  try {
    final now = DateTime.now();
    // Ensure this year's calendar is fetched/cached.
    await calendar.isTradingDay(now);
    // December rollover: pull next year now so it is ready on Jan 1.
    if (now.month == 12) {
      await calendar.isTradingDay(DateTime(now.year + 1, 1, 1));
    }
    final all = await calendar.allTradingDays();
    setLiveTradingDays(all.isEmpty ? null : all);
  } finally {
    calendar.close();
  }
});

/// Local notification wrapper. Shared singleton (see notification_service.dart):
/// re-initializing the plugin would re-trigger the Android permission prompt.
final notificationServiceProvider = Provider<NotificationService>(
  (ref) => notificationService,
);

/// Evaluates alert rules and shows a local notification per new event.
final alertNotificationServiceProvider = Provider<AlertNotificationService>(
  (ref) => AlertNotificationService(
    ref.watch(daoProvider),
    ref.watch(notificationServiceProvider),
  ),
);

/// Historical net worth backfill engine.
final historyBackfillServiceProvider = Provider<HistoryBackfillService>(
  (ref) => HistoryBackfillService(
    ref.watch(daoProvider),
    market: ref.watch(marketServiceProvider),
    proxy: ref.watch(serverMarketProxyProvider),
  ),
);

/// Whether an [AsyncValue] already holds a non-error value ready for a
/// synchronous fast-path (including previous data while reloading).
///
/// Providers check this via `ref.read(upstream)` BEFORE deciding whether to
/// `ref.watch(upstream)` (synchronous return, zero loading-spinner flicker) or
/// `ref.watch(upstream.future)` (cold-start / error propagation without marking
/// the dependent dirty mid-load).
bool hasReadyAsyncValue<T>(AsyncValue<T> state) =>
    state.hasValue && !state.hasError;

/// Per-holding values recorded with the day's aggregate snapshot. Missing or
/// invalid historical detail stays unavailable instead of being revalued.
final dayHoldingsBreakdownProvider = FutureProvider.autoDispose
    .family<List<DayHoldingValue>, DateTime>((ref, day) {
      List<DayHoldingValue> extract(List<SnapshotRow> snapshots) {
        final snapshot = snapshots
            .where((s) => s.date == todayKey(day))
            .firstOrNull;
        if (snapshot == null) return const [];
        return snapshotHoldingValues(snapshot) ?? const [];
      }

      if (hasReadyAsyncValue(ref.read(snapshotsProvider))) {
        return extract(ref.watch(snapshotsProvider).requireValue);
      }
      return ref.watch(snapshotsProvider.future).then(extract);
    });

final dailyEarningsProvider = FutureProvider<List<DailyEarning>>((ref) {
  if (hasReadyAsyncValue(ref.read(snapshotsProvider))) {
    return const DailyEarningsCalculator().compute(
      ref.watch(snapshotsProvider).requireValue,
    );
  }
  return ref
      .watch(snapshotsProvider.future)
      .then((s) => const DailyEarningsCalculator().compute(s));
});

final earningsBreakdownProvider = FutureProvider.autoDispose
    .family<EarningsBreakdown, DateTime>((ref, day) {
      if (hasReadyAsyncValue(ref.read(snapshotsProvider)) &&
          hasReadyAsyncValue(ref.read(transactionsProvider))) {
        final snapshots = ref.watch(snapshotsProvider).requireValue;
        final transactions = ref.watch(transactionsProvider).requireValue;
        return earningsBreakdownOf(
          snapshots,
          todayKey(day),
          transactions: transactions,
        );
      }
      final snapshotsFuture = ref.watch(snapshotsProvider.future);
      final transactionsFuture = ref.watch(transactionsProvider.future);
      return () async {
        final snapshots = await snapshotsFuture;
        final transactions = await transactionsFuture;
        return earningsBreakdownOf(
          snapshots,
          todayKey(day),
          transactions: transactions,
        );
      }();
    });

/// Records one net-worth snapshot per day.
final snapshotServiceProvider = Provider<SnapshotService>(
  (ref) => SnapshotService(
    ref.watch(daoProvider),
    market: ref.watch(marketServiceProvider),
  ),
);

/// Today's earning in the snapshot (calendar) view: today's snapshot
/// profit (value - cost) minus yesterday's, matching the earnings
/// calendar's today cell. Null when today's snapshot is missing — see
/// [todayEarningOf], which refuses to relabel an earlier day's move as
/// today's.
final todayEarningProvider =
    Provider<({double profit, double? pct, DateTime updatedAt})?>((ref) {
      final list = ref.watch(snapshotsProvider).valueOrNull;
      if (list == null) return null;
      final value = todayEarningOf(list, now: DateTime.now());
      return value == null
          ? null
          : (
              profit: value.profit,
              pct: value.pct,
              updatedAt: list.last.createdAt,
            );
    });

/// Real-time today's P&L that keeps the hero card's profit figure synchronized
/// with live quote refreshes without waiting for background history backfill.
///
/// - When today's snapshot exists, overlays [liveTodayPriceDelta] on top of
///   [todayEarningProvider] as soon as any market source commits fresh quotes
///   (blocked only when a local ledger edit set the dirty flag).
/// - When today's snapshot has not been written yet (e.g. first launch of the
///   day while history backfill is still running), computes today's live P&L
///   directly against yesterday's snapshot via [intradayPortfolioProfit].
final liveTodayEarningProvider =
    Provider<({double profit, double? pct, DateTime updatedAt, bool live})?>((
      ref,
    ) {
      final base = ref.watch(todayEarningProvider);
      final snapshots = ref.watch(snapshotsProvider).valueOrNull;
      final dirty = ref.watch(historyDirtyFlagProvider).valueOrNull;
      final holdings = ref.watch(holdingsProvider).valueOrNull;
      final rawRates = ref.watch(cnyRatesProvider).valueOrNull;
      final cachedPrices = ref.watch(priceCacheProvider).valueOrNull;

      DateTime latestMarketTime(DateTime floor) {
        var latestAt = floor;
        if (cachedPrices != null) {
          for (final p in cachedPrices.values) {
            if (p.fetchedAt.isAfter(latestAt)) latestAt = p.fetchedAt;
          }
        }
        if (holdings != null) {
          for (final h in holdings) {
            if (h.updatedAt.isAfter(latestAt)) latestAt = h.updatedAt;
          }
        }
        return latestAt;
      }

      Map<String, double>? effectiveRates() {
        if (rawRates != null) return rawRates;
        if (holdings != null &&
            holdings.every(
              (h) => h.quantity == 0 || h.currency.toUpperCase() == 'CNY',
            )) {
          return const <String, double>{};
        }
        return null;
      }

      if (base != null) {
        if (snapshots == null ||
            snapshots.isEmpty ||
            dirty == historyDirtySet) {
          return (
            profit: base.profit,
            pct: base.pct,
            updatedAt: base.updatedAt,
            live: false,
          );
        }
        final cnyRates = effectiveRates();
        if (holdings == null || cnyRates == null) {
          return (
            profit: base.profit,
            pct: base.pct,
            updatedAt: base.updatedAt,
            live: false,
          );
        }
        // Guard against stale todaySnapshot right after a same-day trade/split:
        // liveTodayPriceDelta assumes h.quantity matches todaySnapshot's shares.
        final txns = ref.watch(transactionsProvider).valueOrNull;
        final snapshotStaleAfterTrade =
            txns != null &&
            txns.any((t) => t.updatedAt.isAfter(snapshots.last.createdAt));
        if (snapshotStaleAfterTrade) {
          return (
            profit: base.profit,
            pct: base.pct,
            updatedAt: base.updatedAt,
            live: false,
          );
        }
        final delta = liveTodayPriceDelta(
          todaySnapshot: snapshots.last,
          holdings: holdings,
          cnyRates: cnyRates,
        );
        if (delta.abs() < 0.005) {
          return (
            profit: base.profit,
            pct: base.pct,
            updatedAt: base.updatedAt,
            live: false,
          );
        }
        final profit = base.profit + delta;
        final yesterdayBase = snapshots.length >= 2
            ? snapshotAssets(snapshots[snapshots.length - 2])
            : 0.0;
        final pct = yesterdayBase > 0 ? profit / yesterdayBase : base.pct;
        final latestAt = latestMarketTime(base.updatedAt);
        return (profit: profit, pct: pct, updatedAt: latestAt, live: true);
      }

      // Today's snapshot is not yet written: if yesterday's snapshot is on
      // disk (no multi-day gap) and there are no pending dirty ledger edits,
      // compute live P&L immediately using the same intraday formula.
      if (dirty == historyDirtySet ||
          snapshots == null ||
          snapshots.isEmpty ||
          holdings == null ||
          holdings.isEmpty) {
        return null;
      }
      final cnyRates = effectiveRates();
      if (cnyRates == null) return null;
      final now = DateTime.now();
      final yesterdayKey = todayKey(
        DateTime(now.year, now.month, now.day - 1),
      );
      final baseline = snapshots.last;
      if (baseline.date != yesterdayKey) return null;
      final transactions = ref.watch(transactionsProvider).valueOrNull;
      if (transactions == null) return null;
      final liveProfit = intradayPortfolioProfit(
        baseline: baseline,
        holdings: holdings,
        transactions: transactions,
        rates: cnyRates,
        now: now,
      );
      if (liveProfit == null) return null;
      final yesterdayBase = snapshotAssets(baseline);
      final pct = yesterdayBase > 0 ? liveProfit / yesterdayBase : null;
      final latestAt = latestMarketTime(baseline.createdAt);
      return (profit: liveProfit, pct: pct, updatedAt: latestAt, live: true);
    });

/// Emits whenever the history dirty flag flips (settings row watch), so
/// [liveTodayEarningProvider] can guard live intraday overlays and the Review
/// page can prompt the user to trigger a manual full history rebuild.
final historyDirtyFlagProvider = StreamProvider<String?>(
  (ref) => ref.watch(daoProvider).watchSetting(historySyncDirtyKey),
);

final historyFullRebuildFlagProvider = StreamProvider<String?>(
  (ref) => ref.watch(daoProvider).watchSetting(historyFullRebuildKey),
);

/// Deletions also invalidate risk history after their source row is gone.
final riskHistoryTombstonesProvider = StreamProvider<List<SyncTombstoneRow>>(
  (ref) => ref.watch(daoProvider).watchTombstones(),
);

// Provider invalidation discards a result but does not cancel its Future.
// Keep the write pipeline serialized across startup gap sync and manual
// history rebuild dialogs.
final historySyncQueueProvider = Provider((ref) => HistorySyncQueue());

class HistorySyncQueue {
  Future<void> _tail = Future<void>.value();

  Future<BackfillResult?> run(Future<BackfillResult?> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

/// Gap-only startup history sync:
/// - Does NOT run full history rebuilds automatically (users trigger full
///   rebuilds manually from Settings → 重建历史快照 or the Review banner when
///   historical flows change).
/// - When yesterday's CNY snapshot is missing for an account that already had
///   holdings before today (e.g. after a weekend or a few days without opening
///   the app), silently backfills the missing gap so today's P&L has a valid
///   yesterday baseline.
/// - When yesterday's snapshot already exists, does zero historical network
///   fetches and simply ensures today's snapshot exists.
final historySyncProvider = FutureProvider<BackfillResult?>((ref) {
  final dao = ref.read(daoProvider);
  final calendar = ref.watch(tradingCalendarProvider.future).onError(
    (Object _, StackTrace _) {
      // Keep the market session fallback if the calendar cannot be loaded.
    },
  );
  var superseded = false;
  ref.onDispose(() => superseded = true);
  final backfill = ref.read(historyBackfillServiceProvider);
  final snapshots = ref.read(snapshotServiceProvider);
  return ref.read(historySyncQueueProvider).run(() async {
    if (superseded) return null;
    await calendar;
    if (superseded) return null;
    final holdings = await dao.getHoldings();
    if (superseded || holdings.isEmpty) return null;

    final now = DateTime.now();
    final yesterday = todayKey(DateTime(now.year, now.month, now.day - 1));
    final hasPreTodayHolding = holdings.any((h) {
      final opened = h.purchaseDate ?? h.createdAt;
      return todayKey(opened).compareTo(yesterday) <= 0;
    });
    final hasYesterdaySnapshot =
        await dao.getSnapshot(yesterday, 'CNY') != null;
    if (superseded) return null;

    // Fast path: yesterday already has a snapshot (or all holdings were created
    // today). Skip historical K-line / NAV fetching completely.
    if (!hasPreTodayHolding || hasYesterdaySnapshot) {
      await snapshots.ensureTodaySnapshot();
      return null;
    }

    // Gap-only light backfill to cover missed days (e.g. weekend / multi-day gap).
    var result = await backfill.backfill(forceRebuild: false);
    // Cold-start quote refresh or intraday live ticks can update holding prices
    // or write today's snapshot while gap backfill is in flight. Retry up to
    // twice against the settled inputs unless a ledger edit explicitly marked
    // history dirty for manual rebuild.
    var retries = 0;
    while (!superseded &&
        result.inputsChanged &&
        retries < 2 &&
        await dao.getSetting(historySyncDirtyKey) != historyDirtySet) {
      retries++;
      result = await backfill.backfill(forceRebuild: false);
    }
    if (!superseded && !result.historyUnavailable && !result.wroteToday) {
      await snapshots.ensureTodaySnapshot(force: true);
    }
    return result;
  });
});

/// Per-product monthly earnings engine (sold-out products included via
/// flow replay).
final productEarningsServiceProvider = Provider<ProductEarningsService>(
  (ref) => ProductEarningsService(
    ref.watch(daoProvider),
    market: ref.watch(marketServiceProvider),
    proxy: ref.watch(serverMarketProxyProvider),
  ),
);

const riskFreeRateSettingKey = 'risk_free_rate_annual';
const defaultRiskFreeRate = 0.01;
const performanceStartDateSettingKey = 'performance_start_date';

/// Persisted annual risk-free rate fraction (e.g. 0.01 = 1% / year).
final riskFreeRateProvider = StreamProvider<double>((ref) {
  return ref.watch(daoProvider).watchSetting(riskFreeRateSettingKey).map((raw) {
    final value = double.tryParse(raw ?? '');
    return value != null && value.isFinite && value >= -0.05 && value <= 1
        ? value
        : defaultRiskFreeRate;
  });
});

/// Optional persisted effective start date (`yyyy-MM-dd`) for portfolio trend
/// and performance statistics, ignoring earlier incomplete historical records.
final performanceStartDateProvider = StreamProvider<String?>((ref) {
  return ref
      .watch(daoProvider)
      .watchSetting(performanceStartDateSettingKey)
      .map((raw) {
        final trimmed = raw?.trim() ?? '';
        if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) return null;
        return DateTime.tryParse(trimmed) == null ? null : trimmed;
      });
});

/// Standard portfolio performance summary (TWR, XIRR, Max Drawdown,
/// Volatility, Sharpe ratio) derived from daily CNY snapshots.
final performanceSummaryProvider = FutureProvider<PerformanceSummary>((
  ref,
) async {
  final snapshots = await ref.watch(snapshotsProvider.future);
  final rf =
      ref.watch(riskFreeRateProvider).valueOrNull ?? defaultRiskFreeRate;
  final startDate = ref.watch(performanceStartDateProvider).valueOrNull;
  final filtered = startDate == null
      ? snapshots
      : snapshots.where((s) => s.date.compareTo(startDate) >= 0).toList();
  return const PerformanceCalculator().compute(filtered, riskFreeRate: rf);
});

/// Cross-account grouped positions keyed by canonical instrument identity.
final instrumentGroupsProvider = Provider<Map<String, List<HoldingRow>>>((ref) {
  final holdings =
      ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
  return groupHoldingsByInstrument(holdings);
});

/// M3 incremental UUIDv7 + HLC event-log sync engine.
final eventSyncServiceProvider = Provider<EventSyncService>(
  (ref) => EventSyncService(ref.watch(daoProvider)),
);

typedef _ProductEarningsInputs = ({
  List<SnapshotRow> snapshots,
  SnapshotRow? nextSnapshot,
  List<TransactionRow> transactions,
});

_ProductEarningsInputs _buildProductEarningsInputs(
  int year,
  List<SnapshotRow> observed,
  List<TransactionRow> transactions,
) {
  if (year <= 0) {
    return (
      snapshots: observed,
      nextSnapshot: null,
      transactions: transactions,
    );
  }
  final end = '$year-12-31';
  return (
    snapshots: observed.where((s) => s.date.compareTo(end) <= 0).toList(),
    nextSnapshot: observed.where((s) => s.date.compareTo(end) > 0).firstOrNull,
    transactions: transactions,
  );
}

ProductEarningsReport _buildProductEarningsReport(
  int year,
  _ProductEarningsInputs inputs,
) {
  final issues = <EarningsAttributionIssue>[];
  final products = productsFromSnapshots(
    inputs.snapshots,
    transactions: inputs.transactions,
    attributionRequiredFrom: year <= 0 ? null : '$year-01-01',
    onIssue: issues.add,
  );
  const calculator = DailyEarningsCalculator();
  final earnings = calculator.compute([
    ...inputs.snapshots,
    ?inputs.nextSnapshot,
  ]);
  final yearsToCheck = year > 0
      ? [year]
      : (<int>{
          for (final s in inputs.snapshots)
            if (s.date.length >= 4 &&
                int.tryParse(s.date.substring(0, 4)) != null)
              int.parse(s.date.substring(0, 4)),
        }.toList()..sort());
  for (final y in yearsToCheck) {
    for (var month = 1; month <= 12; month++) {
      if (calculator.monthOf(earnings, y, month).hasUnallocatedProfit) {
        issues.add(
          EarningsAttributionIssue(
            date: todayKey(DateTime(y, month)),
            message: '快照断档横跨月份，暂不能把区间收益拆分到本月。',
            canRebuild: true,
          ),
        );
      }
    }
  }
  issues.sort((a, b) => b.date.compareTo(a.date));
  return ProductEarningsReport(products, issues: issues);
}

/// Per-product earnings through [year] (or across all history when [year] == 0),
/// with the prior baseline retained.
final _productEarningsInputsProvider = FutureProvider.autoDispose
    .family<_ProductEarningsInputs, int>((ref, year) {
      ref.watch(historySyncProvider);
      if (hasReadyAsyncValue(ref.read(snapshotsProvider)) &&
          hasReadyAsyncValue(ref.read(transactionsProvider))) {
        final snapshots = ref.watch(snapshotsProvider).requireValue;
        final transactions = ref.watch(transactionsProvider).requireValue;
        return _buildProductEarningsInputs(year, snapshots, transactions);
      }
      final snapshotsFuture = ref.watch(snapshotsProvider.future);
      final transactionsFuture = ref.watch(transactionsProvider.future);
      return () async {
        final snapshots = await snapshotsFuture;
        final transactions = await transactionsFuture;
        return _buildProductEarningsInputs(year, snapshots, transactions);
      }();
    });

final productEarningsProvider = FutureProvider.autoDispose
    .family<List<ProductEarnings>, int>((ref, year) {
      if (hasReadyAsyncValue(ref.read(_productEarningsInputsProvider(year)))) {
        final inputs = ref
            .watch(_productEarningsInputsProvider(year))
            .requireValue;
        return productsFromSnapshots(
          inputs.snapshots,
          transactions: inputs.transactions,
          attributionRequiredFrom: year <= 0 ? null : '$year-01-01',
        );
      }
      return ref
          .watch(_productEarningsInputsProvider(year).future)
          .then(
            (i) => productsFromSnapshots(
              i.snapshots,
              transactions: i.transactions,
              attributionRequiredFrom: year <= 0 ? null : '$year-01-01',
            ),
          );
    });

final productEarningsReportProvider = FutureProvider.autoDispose
    .family<ProductEarningsReport, int>((ref, year) {
      if (hasReadyAsyncValue(ref.read(_productEarningsInputsProvider(year)))) {
        final inputs = ref
            .watch(_productEarningsInputsProvider(year))
            .requireValue;
        return _buildProductEarningsReport(year, inputs);
      }
      return ref
          .watch(_productEarningsInputsProvider(year).future)
          .then((i) => _buildProductEarningsReport(year, i));
    });

// ---------------------------------------------------------------------------
// Accounts
// ---------------------------------------------------------------------------

final accountsProvider = StreamProvider<List<AccountRow>>(
  (ref) => ref.watch(daoProvider).watchAccounts(),
);

final accountProvider = FutureProvider.family<AccountRow?, int>(
  (ref, id) => ref.watch(daoProvider).getAccount(id),
);

// ---------------------------------------------------------------------------
// Holdings
// ---------------------------------------------------------------------------

final holdingsProvider = StreamProvider<List<HoldingRow>>(
  (ref) => ref.watch(daoProvider).watchHoldings(),
);

/// Value-equal wrapper for holdings with volatile market `latestPrice`
/// normalized to 0. Historical snapshot and category-earnings providers watch
/// [holdingsStructureProvider] so 15-second live quote updates never trigger
/// spurious reloads or loading-spinner flickers.
class StructuralHoldings {
  const StructuralHoldings(this.items);
  final List<HoldingRow> items;

  @override
  bool operator ==(Object other) =>
      other is StructuralHoldings && listEquals(items, other.items);

  @override
  int get hashCode => Object.hashAll(items);
}

final holdingsStructureProvider = Provider<AsyncValue<StructuralHoldings>>((
  ref,
) {
  final raw = ref.watch(holdingsProvider);
  return raw.whenData(
    (list) => StructuralHoldings([
      for (final h in list) h.copyWith(latestPrice: 0),
    ]),
  );
});

final holdingsByAccountProvider = StreamProvider.family<List<HoldingRow>, int>(
  (ref, accountId) => ref.watch(daoProvider).watchHoldingsByAccount(accountId),
);

/// Single-product trade unit cost per holding id, computed from each holding's
/// own buy trade amounts rather than portfolio-conserved funding transfers.
final holdingTradeCostPricesProvider = Provider<Map<int, double>>((ref) {
  final holdings =
      ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
  final transactions =
      ref.watch(transactionsProvider).valueOrNull ?? const <TransactionRow>[];
  return tradeCostPricesByHolding(holdings, transactions);
});

// ---------------------------------------------------------------------------
// Price cache (today's change for each holding's quote)
// ---------------------------------------------------------------------------

/// Cached quotes by source and normalized symbol, plus compatible legacy rows.
/// Invalidated after every market refresh.
final priceCacheProvider = FutureProvider<Map<String, PriceCacheRow>>((
  ref,
) async {
  final holdings = await ref.watch(holdingsProvider.future);
  final symbols = holdingQuoteCacheKeys(holdings).toSet().toList();
  return ref.read(daoProvider).getCachedPrices(symbols);
});

// ---------------------------------------------------------------------------
// Transactions
// ---------------------------------------------------------------------------

final transactionsProvider = StreamProvider<List<TransactionRow>>(
  (ref) => ref.watch(daoProvider).watchTransactions(),
);

final transactionsByAccountProvider =
    StreamProvider.family<List<TransactionRow>, int>(
      (ref, accountId) =>
          ref.watch(daoProvider).watchTransactionsByAccount(accountId),
    );

final transactionsByHoldingProvider =
    StreamProvider.family<List<TransactionRow>, int>(
      (ref, holdingId) =>
          ref.watch(daoProvider).watchTransactionsByHolding(holdingId),
    );

// ---------------------------------------------------------------------------
// Snapshots
// ---------------------------------------------------------------------------

final snapshotsProvider = StreamProvider<List<SnapshotRow>>(
  // Snapshots are always recorded in CNY (values are CNY-converted); filter
  // to a single currency so today's earning and the calendar never see a
  // stray foreign-currency row that would shift the last/last-1 baseline.
  (ref) {
    final stream = ref.watch(daoProvider).watchSnapshots(currency: 'CNY');
    final transactions = ref.watch(transactionsProvider).valueOrNull;
    if (transactions == null || !transactions.any(isRealizedSale)) {
      return stream;
    }
    final holdings = ref.watch(holdingsStructureProvider).valueOrNull?.items;
    if (holdings == null) return stream;
    final rates =
        transactions.any((t) => isRealizedSale(t) && t.currency != 'CNY')
        ? ref.watch(transactionCnyRatesProvider).valueOrNull ??
              const <String, double>{}
        : const <String, double>{};
    return stream.map(
      (rows) =>
          ExternalSaleGains(holdings, transactions, rates).fillLegacy(rows),
    );
  },
);

// ---------------------------------------------------------------------------
// Alert rules
// ---------------------------------------------------------------------------

final alertRulesProvider = StreamProvider<List<AlertRuleRow>>(
  (ref) => ref.watch(daoProvider).watchAlertRules(),
);

final alertEventsProvider = StreamProvider<List<AlertEventRow>>(
  (ref) => ref.watch(daoProvider).watchRecentAlertEvents(),
);
