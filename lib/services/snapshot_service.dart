import 'package:flutter/foundation.dart' show listEquals;

import '../core/enums.dart';
import '../core/formats.dart';
import '../core/history_sync.dart';
import '../core/market_session.dart' show isTradingDay;
import '../core/symbols.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import '../domain/cash_flow_adjustments.dart';
import '../domain/daily_earnings.dart' show snapshotCalendarDate;
import '../domain/external_sale_gains.dart';
import '../domain/holding_cost.dart';
import '../domain/holding_valuation.dart';
import '../domain/legacy_transfer_principal.dart';
import '../domain/portfolio_calculator.dart';
import '../domain/portfolio_intraday.dart' show chinaMarketTime;
import '../domain/product_monthly_earnings.dart' show HoldingReplay;
import '../domain/transaction_identity.dart';
import 'market/market_service.dart';

/// Records one net-worth snapshot per day (per currency).
/// Called on app start / after refresh; idempotent for the same day.
/// Values are converted to CNY using current FX rates.
///
/// This is the *fallback* writer for today: whenever a history rebuild can
/// run it also covers today, and re-derives it from the same price series
/// as every earlier day. This class exists so that platforms that cannot
/// backfill (web) and runs whose history fetch failed still get a row for
/// today instead of an empty calendar cell.
class SnapshotService {
  SnapshotService(this._dao, {DateTime Function()? clock, this._market})
    : _clock = clock ?? DateTime.now;

  final AssetDao _dao;
  final DateTime Function() _clock;
  final MarketService? _market;

  static const _settleLookbackDays = 7;

  /// Ensures today's snapshot exists; recomputes it if the cached quote
  /// prices are newer than the snapshot's creation time.
  ///
  /// When a refreshed quote carries a [PriceCacheRow.quoteDate] earlier than
  /// today (e.g. an off-exchange mutual fund publishing yesterday's official
  /// NAV overnight) or a frozen pre-close A-share/ETF snapshot from yesterday
  /// can be closed using today's `prevClose`, those recent prior snapshots are
  /// settled atomically alongside today's snapshot so yesterday's return stays
  /// on yesterday instead of leaking onto today (T+1).
  ///
  /// [force] rewrites an existing row. Callers must only pass it once the
  /// quotes behind the numbers are known to be fresh — see the refresh gate
  /// on the portfolio page — because a rewrite from stale prices replaces a
  /// correct figure with a wrong one.
  Future<void> ensureTodaySnapshot({bool force = false}) async {
    final now = _clock();
    final dateKey = todayKey(now);
    final existing = await _dao.getSnapshot(dateKey, 'CNY');
    if (existing != null && !force) return;

    final (holdings, transactions, history, dirty, cachedPrices) = await _dao
        .transaction(() async {
          final h = await _dao.getHoldings();
          return (
            h,
            await _dao.getTransactions(),
            await _dao.getSnapshots(),
            await _dao.getSetting(historySyncDirtyKey),
            await _dao.getCachedPrices(holdingQuoteCacheKeys(h)),
          );
        });
    // A fresh install (or a device that hasn't received its first sync yet)
    // has no holdings. Recording a zero-valued snapshot here would corrupt
    // the net-worth trend and — because snapshots sync with last-write-wins —
    // push that corruption to every other device. Skip until there is data.
    if (holdings.isEmpty) return;
    // Convert non-CNY holdings with current FX rates so today's snapshot
    // matches the dashboard figures. Rate-linked 银行理财 (symbol = a
    // currency code) already embed the conversion in `latestPrice`, so they
    // need no rate and must not be reported as missing one. Closed foreign
    // holdings with zero quantity and zero cost (and no external sales) also
    // need no rate and must not block today's snapshot.
    final holdingsById = {for (final h in holdings) h.id: h};
    final currencies = <String>{
      for (final h in holdings)
        if (h.currency.toUpperCase() != 'CNY' && !isFxLinked(h))
          if (h.quantity != 0 ||
              (h.assetType != 'liability' &&
                  (AssetType.fromStorage(h.assetType).isAmountBased
                      ? effectiveCostOf(h) != 0
                      : h.quantity * h.costPrice != 0)))
            h.currency.toUpperCase(),
      for (final t in transactions)
        if (isRealizedSale(t))
          if (holdingsById[t.holdingId] case final h? when !isFxLinked(h)) ...[
            if (t.currency.toUpperCase() != 'CNY') t.currency.toUpperCase(),
            if (h.currency.toUpperCase() != 'CNY') h.currency.toUpperCase(),
          ],
    }.toList();
    final rates = _market == null
        ? const <String, double>{}
        : await _market.loadCnyRates(currencies);
    // A rate we could not obtain makes `valueRateOf` silently fall back to 1,
    // dropping the entire FX leg from net worth so the total still looks
    // plausible. Snapshots merge across devices with last-write-wins, so a
    // wrong figure written here does not stay here — it is pushed to every
    // other device and re-read as the basis for that day's earnings. Skip
    // the day instead: an empty cell is recoverable, a synchronised wrong
    // total is not. A later refresh with real rates fills it in.
    if (missingCnyRates(currencies, rates).isNotEmpty) return;
    final summary = const PortfolioCalculator().compute(
      holdings,
      cnyRates: rates,
    );

    final historyTransactions = resolveLegacyTransferPrincipal(
      history,
      transactions,
    );
    // Rebuilding history and refreshing today must use the same cost basis.
    // A manually entered/rounded holding unit cost can differ from the
    // recorded principal of its buys. Switching back to it on refresh would
    // create a cost movement without a transaction and break the risk series.
    // This is calculation-only: preserve the user's original holding fields.
    final day = DateTime(now.year, now.month, now.day);
    final flowsByHolding = <int, List<TransactionRow>>{};
    for (final row in historyTransactions) {
      final id = row.holdingId;
      if (id != null) (flowsByHolding[id] ??= []).add(row);
    }
    final soldPrincipalById = <int, double>{};
    final shareCosts = <int, double>{
      for (final h in holdings)
        if (!AssetType.fromStorage(h.assetType).isAmountBased &&
            h.assetType != 'liability')
          h.id: const HoldingReplay()
              .replay(
                h,
                flowsByHolding[h.id] ?? const [],
                from: day,
                to: day,
                capturedSellPrincipal: soldPrincipalById,
              )[dateKey]!
              .$2,
    };
    final realized = ExternalSaleGains(
      holdings,
      historyTransactions,
      rates,
      replayedPrincipal: soldPrincipalById,
    )..advanceTo(dateKey);
    final values = [
      for (final h in holdings)
        DayHoldingValue(
          holdingId: h.id,
          name: h.name,
          type: AssetType.fromStorage(h.assetType),
          value: nativeHoldingValueOf(h) * valueRateOf(h, rates),
          cost: h.assetType == 'liability'
              ? 0
              : (AssetType.fromStorage(h.assetType).isAmountBased
                        ? effectiveCostOf(h)
                        : shareCosts[h.id]!) *
                    costRateOf(h, rates),
          liability: h.assetType == 'liability',
          realizedProfit: realized.forHolding(h.id),
        ),
    ];
    final snapshot = SnapshotRow(
      date: dateKey,
      currency: 'CNY',
      totalValue: summary.netWorth,
      totalCost: values.fold(0.0, (sum, value) => sum + value.cost),
      liabilities: summary.totalLiabilities,
      realizedProfit: realized.total,
      holdingValues: encodeHoldingValues(values),
      // Written explicitly, even though the column has a DB default: the
      // column doubles as the cross-device last-write-wins version (see
      // SyncFormatter.snapshotToRow) and `insertOnConflictUpdate` only
      // updates the columns a companion actually carries. Leaving it
      // implicit froze the version at the day's first write, so a corrected
      // rewrite could never win the merge on another device.
      createdAt: now,
    );
    // A forced rewrite of today must replay from an earlier date, never from
    // today's already-adjusted row (which would apply each payout twice).
    final earlier =
        history
            .where(
              (row) => row.currency == 'CNY' && row.date.compareTo(dateKey) < 0,
            )
            .toList()
          ..sort((a, b) => a.date.compareTo(b.date));

    // Settle recent prior snapshots when late-published official quotes
    // (such as overnight mutual-fund NAVs whose quoteDate is yesterday) or
    // frozen pre-close A-share/ETF snapshots can be finalized without a full
    // historical rebuild.
    final settledPrior = dirty == historyDirtySet
        ? const <SnapshotRow>[]
        : _settleRecentPriorSnapshots(
            earlier: earlier,
            holdings: holdings,
            flowsByHolding: flowsByHolding,
            transactions: historyTransactions,
            cachedPrices: cachedPrices,
            rates: rates,
            soldPrincipalById: soldPrincipalById,
            todayDateKey: dateKey,
            now: now,
          );
    final settledByDate = {for (final s in settledPrior) s.date: s};
    final prior = earlier.isEmpty
        ? null
        : (settledByDate[earlier.last.date] ?? earlier.last);

    final adjustment = cashFlowAdjustmentsBetween(
      prior,
      snapshot,
      transactions: historyTransactions,
      replayedPrincipal: soldPrincipalById,
    );
    if (!adjustment.verified) return;
    final corrected = adjustment.applyTo(snapshot);
    await _dao.transaction(() async {
      if (listEquals(holdings, await _dao.getHoldings()) &&
          listEquals(transactions, await _dao.getTransactions()) &&
          listEquals(history, await _dao.getSnapshots()) &&
          existing == await _dao.getSnapshot(dateKey, 'CNY')) {
        for (final s in settledPrior) {
          await _dao.upsertSnapshot(s.toCompanion(true));
        }
        await _dao.upsertSnapshot(corrected.toCompanion(true));
      }
    });
  }

  /// Whether [createdAt] falls on or before [marketDay]'s A-share close
  /// (15:05 China time), meaning a snapshot written at that instant was
  /// frozen on an intraday price rather than the official closing price.
  static bool _wasFrozenBeforeAShareClose(
    DateTime createdAt,
    String marketDay,
  ) {
    final day = DateTime.tryParse(marketDay);
    if (day == null || !isTradingDay(day)) return false;
    final cn = chinaMarketTime(createdAt);
    final createdDay = todayKey(cn);
    final cmp = createdDay.compareTo(marketDay);
    if (cmp < 0) return true;
    if (cmp > 0) return false;
    return cn.hour * 60 + cn.minute < 15 * 60 + 5;
  }

  /// Whether at least one A-share trading day falls strictly between
  /// [fromDate] and [toDate]. Used to ensure today's `prevClose` (the close of
  /// the immediately preceding trading session) is never written onto an older
  /// snapshot across a skipped trading day.
  static bool _hasTradingDayStrictlyBetween(String fromDate, String toDate) {
    final start = DateTime.tryParse(fromDate);
    final end = DateTime.tryParse(toDate);
    if (start == null || end == null) return true;
    for (
      var d = DateTime(start.year, start.month, start.day + 1);
      d.isBefore(end);
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      if (isTradingDay(d)) return true;
    }
    return false;
  }

  List<SnapshotRow> _settleRecentPriorSnapshots({
    required List<SnapshotRow> earlier,
    required List<HoldingRow> holdings,
    required Map<int, List<TransactionRow>> flowsByHolding,
    required List<TransactionRow> transactions,
    required Map<String, PriceCacheRow> cachedPrices,
    required Map<String, double> rates,
    required Map<int, double> soldPrincipalById,
    required String todayDateKey,
    required DateTime now,
  }) {
    if (earlier.isEmpty) return const [];
    final minDateKey = todayKey(
      DateTime(now.year, now.month, now.day - _settleLookbackDays),
    );
    final recentIndices = <int>[
      for (var i = 0; i < earlier.length; i++)
        if (earlier[i].date.compareTo(minDateKey) >= 0 &&
            snapshotCalendarDate(earlier[i].date) != null)
          i,
    ];
    if (recentIndices.isEmpty) return const [];

    final firstRecentDate = DateTime.parse(earlier[recentIndices.first].date);
    final lastRecentDate = DateTime.parse(earlier[recentIndices.last].date);
    final replayCache = <int, Map<String, (double, double)>>{};
    double sharesOn(HoldingRow h, String dayKey) {
      final map = replayCache.putIfAbsent(
        h.id,
        () => const HoldingReplay().replay(
          h,
          flowsByHolding[h.id] ?? const [],
          from: firstRecentDate,
          to: lastRecentDate,
        ),
      );
      return map[dayKey]?.$1 ?? h.quantity;
    }

    // Track holdings with split/dividend flows after the latest prior snapshot
    // so ex-dividend adjusted `prevClose` never overwrites yesterday's close.
    final lastPriorDate = earlier.last.date;
    final hasCorporateActionAfterPrior = <int>{};
    for (final t in transactions) {
      final hid = t.holdingId;
      if (hid == null) continue;
      final type = TransactionType.fromStorage(t.type);
      if (type != TransactionType.split && type != TransactionType.dividend) {
        continue;
      }
      final txDay = todayKey(t.occurredAt.toLocal());
      if (txDay.compareTo(lastPriorDate) > 0 &&
          txDay.compareTo(todayDateKey) <= 0) {
        hasCorporateActionAfterPrior.add(hid);
      }
    }

    // Resolve per-holding settlement rules from current PriceCache.
    final candidates =
        <
          ({
            HoldingRow holding,
            MarketSource source,
            PriceCacheRow quote,
            String quoteDate,
          })
        >[];
    for (final h in holdings) {
      if (h.archived || h.latestPrice <= 0) continue;
      final type = AssetType.fromStorage(h.assetType);
      if (type == AssetType.liability || type.isAmountBased) continue;
      final source = MarketSource.fromStorage(h.marketSource);
      if (source != MarketSource.eastmoney && source != MarketSource.sina) {
        continue;
      }
      final q = cachedQuoteForHolding(cachedPrices, h);
      final qDate = q?.quoteDate;
      if (q == null ||
          qDate == null ||
          q.price <= 0 ||
          snapshotCalendarDate(qDate) == null) {
        continue;
      }
      candidates.add((
        holding: h,
        source: source,
        quote: q,
        quoteDate: qDate,
      ));
    }
    if (candidates.isEmpty) return const [];

    final updatedByIndex = <int, SnapshotRow>{};
    for (final idx in recentIndices) {
      final snap = earlier[idx];
      final oldValues = snapshotHoldingValues(snap);
      if (oldValues == null || oldValues.isEmpty) continue;
      final isLatestPrior = idx == earlier.length - 1;
      var changed = false;
      final nextValues = <DayHoldingValue>[];
      final candidatesById = {for (final c in candidates) c.holding.id: c};

      for (final entry in oldValues) {
        final cand = candidatesById[entry.holdingId];
        if (cand == null || entry.liability) {
          nextValues.add(entry);
          continue;
        }
        final h = cand.holding;
        final q = cand.quote;
        final qDate = cand.quoteDate;
        final source = cand.source;
        final isCny = h.currency.toUpperCase() == 'CNY';
        // Restrict in-place prior settlement to CNY-denominated securities so
        // today's FX rate never retroactively rewrites foreign-currency days.
        if (!isCny) {
          nextValues.add(entry);
          continue;
        }

        double? settledPrice;
        if (qDate.compareTo(todayDateKey) < 0 &&
            qDate.compareTo(minDateKey) >= 0 &&
            snap.date.compareTo(qDate) >= 0 &&
            (q.price - h.latestPrice).abs() <= 1e-6) {
          if (source == MarketSource.eastmoney) {
            settledPrice = q.price;
          } else if (source == MarketSource.sina &&
              _wasFrozenBeforeAShareClose(snap.createdAt, qDate)) {
            settledPrice = q.price;
          }
        } else if (isLatestPrior &&
            source == MarketSource.sina &&
            qDate == todayDateKey &&
            q.prevClose != null &&
            q.prevClose! > 0 &&
            !hasCorporateActionAfterPrior.contains(h.id) &&
            !_hasTradingDayStrictlyBetween(snap.date, todayDateKey) &&
            _wasFrozenBeforeAShareClose(snap.createdAt, snap.date)) {
          settledPrice = q.prevClose;
        }

        if (settledPrice == null) {
          nextValues.add(entry);
          continue;
        }
        final shares = sharesOn(h, snap.date);
        if (!shares.isFinite || shares <= 0) {
          nextValues.add(entry);
          continue;
        }
        final rate = valueRateOf(h, rates);
        final nextValue = shares * settledPrice * rate;
        if (!nextValue.isFinite || nextValue <= 0) {
          nextValues.add(entry);
          continue;
        }
        if ((entry.value - nextValue).abs() <= 0.005) {
          nextValues.add(entry);
          continue;
        }
        nextValues.add(entry.withValue(nextValue));
        changed = true;
      }

      if (!changed) continue;
      final assets = nextValues
          .where((v) => !v.liability)
          .fold(0.0, (s, v) => s + v.value);
      final debt = nextValues
          .where((v) => v.liability)
          .fold(0.0, (s, v) => s + v.value);
      final rawPatched = SnapshotRow(
        date: snap.date,
        currency: snap.currency,
        totalValue: assets - debt,
        totalCost: snap.totalCost,
        liabilities: debt,
        realizedProfit: snap.realizedProfit,
        profitAdjustment: snap.profitAdjustment,
        holdingValues: encodeHoldingValues(nextValues),
        createdAt: now,
      );
      final prevRow = idx == 0
          ? null
          : (updatedByIndex[idx - 1] ?? earlier[idx - 1]);
      final adj = cashFlowAdjustmentsBetween(
        prevRow,
        rawPatched,
        transactions: transactions,
        replayedPrincipal: soldPrincipalById,
      );
      if (!adj.verified) return const [];
      updatedByIndex[idx] = adj.applyTo(rawPatched);
    }

    if (updatedByIndex.isEmpty) return const [];
    final indices = updatedByIndex.keys.toList()..sort();
    return [for (final i in indices) updatedByIndex[i]!];
  }
}
