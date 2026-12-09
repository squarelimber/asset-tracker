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
    // For today's date, only consider it covered if today's actual price row
    // is already stored (avoids caching a pre-close/unsettled today forever).
    final headCovered = cov != null && cov.from.compareTo(fromKey) <= 0;
    final tailCovered =
        cov != null &&
        cov.to.compareTo(toKey) >= 0 &&
        (toKey.compareTo(today) < 0 || cached.containsKey(toKey));

    if (headCovered && tailCovered && cached.isNotEmpty) {
      return cached;
    }

    final merged = Map<String, double>.from(cached);
    var newCovFrom = cov?.from;
    var newCovTo = cov?.to;

    Future<void> fetchSlice(DateTime sliceFrom, DateTime sliceTo) async {
      final fetched = await upstream.fetch(symbol, sliceFrom, sliceTo);
      if (fetched.isEmpty) return;
      await dao.upsertPriceHistory(source.storageName, symbol, fetched);
      for (final entry in fetched.entries) {
        if (entry.key.compareTo(fromKey) >= 0 &&
            entry.key.compareTo(toKey) <= 0) {
          merged[entry.key] = entry.value;
        }
      }
      final sFrom = todayKey(sliceFrom);
      final sTo = todayKey(sliceTo);
      final effectiveTo = sTo.compareTo(today) >= 0 && !fetched.containsKey(today)
          ? todayKey(_clock().subtract(const Duration(days: 1)))
          : sTo;
      if (newCovFrom == null || sFrom.compareTo(newCovFrom!) < 0) {
        newCovFrom = sFrom;
      }
      if (newCovTo == null || effectiveTo.compareTo(newCovTo!) > 0) {
        newCovTo = effectiveTo;
      }
    }

    if (cov == null) {
      await fetchSlice(fromDate, toDate);
    } else {
      if (!headCovered) {
        final covFromDate = DateTime.parse(cov.from);
        final headEnd = covFromDate.isBefore(toDate) ? covFromDate : toDate;
        await fetchSlice(fromDate, headEnd);
      }
      if (!tailCovered) {
        final covToDate = DateTime.parse(cov.to);
        // 3-day overlap handles late-published mutual fund NAVs cleanly.
        final tailStart = covToDate.subtract(const Duration(days: 3));
        final effectiveStart =
            tailStart.isAfter(fromDate) ? tailStart : fromDate;
        try {
          await fetchSlice(effectiveStart, toDate);
        } catch (_) {
          // If historical days are already cached locally and only the latest
          // incremental tail failed (e.g., offline), serve the cached series;
          // otherwise propagate so backfill failure guards still trigger.
          if (merged.isEmpty) rethrow;
        }
      }
    }

    if (newCovFrom != null && newCovTo != null) {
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
