import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../data/asset_dao.dart';
import '../../../domain/holding_kline.dart';
import '../../../services/market/market_data_source.dart';
import '../../../services/market/tencent_quote_source.dart';

/// Persisted settings key for the user's market watchlist (non-held symbols).
const marketWatchlistSettingKey = 'market_watchlist';

class WatchlistItem {
  const WatchlistItem({
    required this.symbol,
    required this.name,
    this.market,
  });

  final String symbol;
  final String name;
  final String? market;

  Map<String, dynamic> toJson() => {
    'symbol': symbol,
    'name': name,
    if (market != null) 'market': market,
  };

  static WatchlistItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final symbol = raw['symbol']?.toString().trim() ?? '';
    final name = raw['name']?.toString().trim() ?? '';
    if (symbol.isEmpty || name.isEmpty) return null;
    final market = raw['market']?.toString().trim();
    return WatchlistItem(
      symbol: symbol,
      name: name,
      market: (market == null || market.isEmpty) ? null : market,
    );
  }
}

List<WatchlistItem> parseWatchlistJson(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final items = <WatchlistItem>[];
    final seen = <String>{};
    for (final entry in decoded) {
      final item = WatchlistItem.fromJson(entry);
      if (item == null) continue;
      final key = canonicalKlineSymbol(item.symbol);
      if (key.isNotEmpty && seen.add(key)) items.add(item);
    }
    return items;
  } catch (_) {
    return const [];
  }
}

final marketWatchlistProvider = StreamProvider<List<WatchlistItem>>((ref) {
  return ref
      .watch(daoProvider)
      .watchSetting(marketWatchlistSettingKey)
      .map(parseWatchlistJson);
});

Future<bool> toggleWatchlistItem(AssetDao dao, WatchlistItem item) async {
  final current = parseWatchlistJson(
    await dao.getSetting(marketWatchlistSettingKey),
  );
  final exists = current.any((e) => klineSymbolsMatch(e.symbol, item.symbol));
  final next = exists
      ? [
          for (final e in current)
            if (!klineSymbolsMatch(e.symbol, item.symbol)) e,
        ]
      : [...current, item];
  await dao.setSetting(
    marketWatchlistSettingKey,
    jsonEncode([for (final e in next) e.toJson()]),
  );
  return !exists;
}

Future<void> removeWatchlistSymbol(AssetDao dao, String symbol) async {
  final current = parseWatchlistJson(
    await dao.getSetting(marketWatchlistSettingKey),
  );
  final next = [
    for (final e in current)
      if (!klineSymbolsMatch(e.symbol, symbol)) e,
  ];
  await dao.setSetting(
    marketWatchlistSettingKey,
    jsonEncode([for (final e in next) e.toJson()]),
  );
}

/// Live quotes for watchlisted securities via Tencent (CORS-safe on web & native).
final watchlistQuotesProvider = FutureProvider<Map<String, MarketQuote>>((
  ref,
) async {
  final items = await ref.watch(marketWatchlistProvider.future);
  if (items.isEmpty) return const {};
  final symbols = [for (final item in items) item.symbol];
  final source = TencentQuoteSource(source: MarketSource.sina);
  try {
    final quotes = await source.fetch(symbols);
    return {
      for (final q in quotes)
        if (q.isSuccess) q.symbol.toLowerCase(): q,
    };
  } catch (_) {
    return const {};
  } finally {
    source.close();
  }
});
