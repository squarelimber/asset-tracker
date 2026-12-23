import '../../core/enums.dart';
import '../../core/formats.dart';
import '../../core/symbols.dart';
import '../../data/asset_dao.dart';
import 'history_source.dart';

/// Local SQLite-backed incremental cache wrapping any [HistoryDataSource].
///
/// Serves already-covered historical date windows directly from `PriceHistory`
/// in a few milliseconds (zero network calls, works completely offline), and
/// fetches only missing head/tail slices from [upstream].
class CachingHistoryDataSource extends HistoryDataSource {
  CachingHistoryDataSource({
    required this.dao,
    required this.upstream,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       super(upstream.source);

  final AssetDao dao;
  final HistoryDataSource upstream;
  final DateTime Function() _clock;

  static String _coverageKey(String instrumentKey) =>
      'price_hist_cov:$instrumentKey';

  @override
  Future<DailyPriceHistory> fetch(
    String symbol,
    DateTime from,
    DateTime to,
  ) async {
    final key = quoteCacheKey(source, symbol);
    final fromDate = DateTime(from.year, from.month, from.day);
    final toDate = DateTime(to.year, to.month, to.day);
    if (toDate.isBefore(fromDate)) return const {};

    final fromKey = todayKey(fromDate);
    final toKey = todayKey(toDate);
    final today = todayKey(_clock());

    final cov = await _readCoverage(key);
    final cached = await dao.getPriceHistory(
      source.storageName,
      symbol,
      fromDate: fromKey,
      toDate: toKey,
    );

    // Determine whether we already have full coverage for [fromKey, toKey].
    // Only off-exchange mutual funds (eastmoney) publish a single immutable
    // official NAV for today; live intraday markets (sina/sge) must never mark
    // an in-progress today bar as settled so post-close rebuilds always fetch
    // the closing bar.
    final headCovered = cov != null && cov.from.compareTo(fromKey) <= 0;
    final tailCovered =
        cov != null &&
        cov.to.compareTo(toKey) >= 0 &&
        (toKey.compareTo(today) < 0 ||
            (source == MarketSource.eastmoney && cached.containsKey(toKey)));

    if (headCovered && tailCovered && cached.isNotEmpty) {
      return cached;
    }

    final merged = Map<String, double>.from(cached);
    var newCovFrom = cov?.from;
    var newCovTo = cov?.to;

    Future<DailyPriceHistory> fetchSlice(
      DateTime sliceFrom,
      DateTime sliceTo,
    ) async {
      final fetched = await upstream.fetch(symbol, sliceFrom, sliceTo);
      if (fetched.isEmpty) return fetched;
      await dao.upsertPriceHistory(source.storageName, symbol, fetched);
      for (final entry in fetched.entries) {
        if (entry.key.compareTo(fromKey) >= 0 &&
            entry.key.compareTo(toKey) <= 0) {
          merged[entry.key] = entry.value;
        }
      }
      final sFrom = todayKey(sliceFrom);
      final rawTo = todayKey(sliceTo);
      final clampedTo = rawTo.compareTo(today) > 0 ? today : rawTo;
      final yesterday = todayKey(_clock().subtract(const Duration(days: 1)));
      var effectiveTo =
          clampedTo == today &&
              (source != MarketSource.eastmoney || !fetched.containsKey(today))
          ? yesterday
          : clampedTo;
      // Mutual funds (especially QDII or CDN-lagged NAV feeds) may not yet have
      // published the last 1-3 days even after midnight; avoid marking those
      // trailing days covered past the newest actually-published NAV date.
      if (source == MarketSource.eastmoney) {
        final recentFloor = todayKey(_clock().subtract(const Duration(days: 3)));
        if (effectiveTo.compareTo(recentFloor) >= 0) {
          final latestFetched = fetched.keys.reduce(
            (a, b) => a.compareTo(b) >= 0 ? a : b,
          );
          if (latestFetched.compareTo(effectiveTo) < 0) {
            effectiveTo = latestFetched;
          }
        }
      }
      // Never persist an inverted window (e.g. from == to == today before close).
      if (sFrom.compareTo(effectiveTo) > 0) return fetched;

      if (newCovFrom == null || newCovTo == null) {
        newCovFrom = sFrom;
        newCovTo = effectiveTo;
        return fetched;
      }
      // Only merge coverage windows when they overlap or touch (<= 1 day gap);
      // merging disjoint slices would falsely mark the unfetched middle gap as
      // cached forever. If disjoint and the new slice is strictly newer, adopt
      // the newer window; otherwise keep the existing newer coverage intact.
      final prevFromDate = DateTime.tryParse(newCovFrom!);
      final prevToDate = DateTime.tryParse(newCovTo!);
      final sliceFromDate = DateTime.tryParse(sFrom);
      final sliceToDate = DateTime.tryParse(effectiveTo);
      final contiguous =
          prevFromDate != null &&
          prevToDate != null &&
          sliceFromDate != null &&
          sliceToDate != null &&
          !sliceFromDate.isAfter(prevToDate.add(const Duration(days: 1))) &&
          !sliceToDate.isBefore(prevFromDate.subtract(const Duration(days: 1)));
      if (contiguous) {
        if (sFrom.compareTo(newCovFrom!) < 0) newCovFrom = sFrom;
        if (effectiveTo.compareTo(newCovTo!) > 0) newCovTo = effectiveTo;
      } else if (effectiveTo.compareTo(newCovTo!) > 0) {
        newCovFrom = sFrom;
        newCovTo = effectiveTo;
      }
      return fetched;
    }

    if (cov == null) {
      await fetchSlice(fromDate, toDate);
    } else {
      final covFromDate = DateTime.parse(cov.from);
      final covToDate = DateTime.parse(cov.to);
      final disjointBefore = toDate.isBefore(
        covFromDate.subtract(const Duration(days: 1)),
      );
      final disjointAfter = fromDate.isAfter(
        covToDate.add(const Duration(days: 1)),
      );
      if (disjointBefore || disjointAfter) {
        await fetchSlice(fromDate, toDate);
      } else {
        if (!headCovered) {
          final headEnd = covFromDate.isBefore(toDate) ? covFromDate : toDate;
          await fetchSlice(fromDate, headEnd);
        }
        if (!tailCovered) {
          // 3-day overlap handles late-published mutual fund NAVs and detects
          // qfq retroactive rescaling after dividends/splits.
          final tailStart = covToDate.subtract(const Duration(days: 3));
          final effectiveStart =
              tailStart.isAfter(fromDate) ? tailStart : fromDate;
          final yesterday = todayKey(
            _clock().subtract(const Duration(days: 1)),
          );
          final missingHistoricalTail = toKey.compareTo(today) < 0
              ? cov.to.compareTo(toKey) < 0
              : cov.to.compareTo(yesterday) < 0;
          DailyPriceHistory tailFetched = const {};
          try {
            tailFetched = await fetchSlice(effectiveStart, toDate);
          } catch (_) {
            // Only tolerate an offline tail failure when all historical days
            // before today are already covered (today is priced live anyway).
            if (merged.isEmpty || missingHistoricalTail) rethrow;
          }
          if (tailFetched.isEmpty && missingHistoricalTail) {
            throw StateError('无法拉取 $symbol 的最新历史行情');
          }
          // Detect qfq scale drift on overlapping Sina/Tencent bars (caused by
          // ex-dividend or split rescaling) and refresh the entire covered span
          // so old and new qfq scales are never stitched together.
          if (source == MarketSource.sina && tailFetched.isNotEmpty) {
            var qfqRescaled = false;
            for (final entry in tailFetched.entries) {
              if (entry.key.compareTo(cov.to) > 0) continue;
              final oldPrice = cached[entry.key];
              if (oldPrice != null &&
                  oldPrice > 0 &&
                  (entry.value - oldPrice).abs() / oldPrice > 0.001) {
                qfqRescaled = true;
                break;
              }
            }
            if (qfqRescaled) {
              final fullStart =
                  covFromDate.isBefore(fromDate) ? covFromDate : fromDate;
              await fetchSlice(fullStart, toDate);
            }
          }
        }
      }
    }

    if (newCovFrom != null &&
        newCovTo != null &&
        newCovFrom!.compareTo(newCovTo!) <= 0) {
      await dao.setSetting(_coverageKey(key), '$newCovFrom|$newCovTo');
    }

    return merged;
  }

  Future<({String from, String to})?> _readCoverage(String key) async {
    final raw = await dao.getSetting(_coverageKey(key));
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('|');
    if (parts.length != 2 || parts[0].length != 10 || parts[1].length != 10) {
      return null;
    }
    return (from: parts[0], to: parts[1]);
  }
}
