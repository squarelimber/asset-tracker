import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/enums.dart';
import 'history_source.dart';
import 'market_data_source.dart';

typedef ServerProxyConfigLoader =
    Future<({String url, String? token})?> Function();

/// Thin HTTP client for the self-hosted `/api/market/*` cache proxy.
class ServerMarketProxyClient {
  ServerMarketProxyClient(this._loadConfig, {http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final ServerProxyConfigLoader _loadConfig;
  final http.Client _client;
  final bool _ownsClient;

  void close() {
    if (_ownsClient) _client.close();
  }

  /// Whether a valid proxy server URL is currently configured.
  Future<bool> isConfigured() async =>
      (await _endpoint('/api/market/quotes', const {})) != null;

  Future<({Uri uri, Map<String, String> headers})?> _endpoint(
    String path,
    Map<String, String> query,
  ) async {
    final config = await _loadConfig();
    final rawUrl = config?.url.trim() ?? '';
    if (rawUrl.isEmpty) return null;
    final base = rawUrl.endsWith('/')
        ? rawUrl.substring(0, rawUrl.length - 1)
        : rawUrl;
    final parsed = Uri.tryParse('$base$path');
    if (parsed == null ||
        !(parsed.scheme == 'http' || parsed.scheme == 'https')) {
      return null;
    }
    final token = config?.token?.trim();
    return (
      uri: parsed.replace(queryParameters: query),
      headers: {
        'Accept': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      },
    );
  }

  /// Fetches live quotes via `/api/market/quotes`, chunking above 80 symbols
  /// to stay within the server's 100-symbol per-request limit. Returns null
  /// when the proxy is not configured or unavailable so callers fall back.
  Future<List<MarketQuote>?> fetchQuotes(
    MarketSource source,
    List<String> symbols,
  ) async {
    if (symbols.isEmpty) return const [];
    final allQuotes = <MarketQuote>[];
    for (final batch in MarketFetchHelper.chunk(symbols, 80)) {
      final ep = await _endpoint('/api/market/quotes', {
        'source': source.storageName,
        'symbols': batch.join(','),
      });
      if (ep == null) return null;
      try {
        final resp = await _client
            .get(ep.uri, headers: ep.headers)
            .timeout(marketHttpTimeout);
        if (resp.statusCode != 200) return null;
        final body = jsonDecode(utf8.decode(resp.bodyBytes));
        if (body is! Map<String, dynamic> || body['quotes'] is! List) {
          return null;
        }
        for (final raw in body['quotes'] as List) {
          if (raw is! Map<String, dynamic>) continue;
          final sym = (raw['symbol'] ?? '').toString();
          if (sym.isEmpty) continue;
          if (raw['ok'] != true) {
            allQuotes.add(
              MarketQuote.failure(
                sym,
                source,
                (raw['error'] ?? '无行情').toString(),
              ),
            );
            continue;
          }
          final price = (raw['price'] as num?)?.toDouble();
          if (price == null || !price.isFinite || price <= 0) {
            allQuotes.add(MarketQuote.failure(sym, source, '价格异常'));
            continue;
          }
          allQuotes.add(
            MarketQuote(
              symbol: sym,
              source: source,
              name: (raw['name'] ?? '').toString(),
              price: price,
              currency: (raw['currency'] ?? 'CNY').toString(),
              prevClose: (raw['prevClose'] as num?)?.toDouble(),
              change: (raw['change'] as num?)?.toDouble(),
              changePct: (raw['changePct'] as num?)?.toDouble(),
              quoteDate: raw['quoteDate']?.toString(),
              fetchedAt:
                  DateTime.tryParse(raw['fetchedAt']?.toString() ?? '') ??
                  DateTime.now(),
            ),
          );
        }
      } catch (_) {
        return null;
      }
    }
    return allQuotes.isEmpty ? null : allQuotes;
  }

  /// Fetches daily historical closes via `/api/market/history`, or returns null
  /// when unconfigured or unavailable.
  Future<DailyPriceHistory?> fetchHistory(
    MarketSource source,
    String symbol,
    DateTime from,
    DateTime to,
  ) async {
    final ep = await _endpoint('/api/market/history', {
      'source': source.storageName,
      'symbol': symbol,
      'from': _dateKey(from),
      'to': _dateKey(to),
    });
    if (ep == null) return null;
    try {
      final resp = await _client
          .get(ep.uri, headers: ep.headers)
          .timeout(marketHttpTimeout);
      if (resp.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(resp.bodyBytes));
      if (body is! Map<String, dynamic> || body['prices'] is! Map) return null;
      final out = <String, double>{};
      for (final entry in (body['prices'] as Map).entries) {
        final v = (entry.value as num?)?.toDouble();
        if (v != null && v.isFinite && v > 0) {
          out[entry.key.toString()] = v;
        }
      }
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }

  static String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Live quote adapter that prefers the self-hosted server cache proxy and
/// seamlessly falls back to [directFallback] when no server is configured or
/// the proxy cannot answer for one or more symbols.
class ProxyMarketDataSource extends MarketDataSource {
  ProxyMarketDataSource({
    required MarketSource source,
    required this.proxy,
    required this.directFallback,
  }) : super(source);

  final ServerMarketProxyClient proxy;
  final MarketDataSource directFallback;

  @override
  Future<List<MarketQuote>> fetch(List<String> symbols) async {
    if (symbols.isEmpty) return const [];
    final proxied = await proxy.fetchQuotes(source, symbols);
    if (proxied == null) return directFallback.fetch(symbols);

    final bySymbol = {for (final q in proxied) q.symbol.toUpperCase(): q};
    final missing = [
      for (final s in symbols)
        if (bySymbol[s.toUpperCase()] == null ||
            !bySymbol[s.toUpperCase()]!.isSuccess)
          s,
    ];
    MarketQuote withSymbol(MarketQuote q, String requested) =>
        q.symbol == requested
        ? q
        : MarketQuote(
            symbol: requested,
            source: q.source,
            name: q.name,
            price: q.price,
            currency: q.currency,
            prevClose: q.prevClose,
            change: q.change,
            changePct: q.changePct,
            quoteDate: q.quoteDate,
            fetchedAt: q.fetchedAt,
          );

    if (missing.isEmpty) {
      return [
        for (final s in symbols)
          bySymbol[s.toUpperCase()] == null
              ? MarketQuote.failure(s, source, '无行情')
              : withSymbol(bySymbol[s.toUpperCase()]!, s),
      ];
    }

    final fallbackQuotes = await directFallback.fetch(missing);
    for (final q in fallbackQuotes) {
      final key = q.symbol.toUpperCase();
      if (q.isSuccess || !bySymbol.containsKey(key)) {
        bySymbol[key] = q;
      }
    }
    return [
      for (final s in symbols)
        bySymbol[s.toUpperCase()] == null
            ? MarketQuote.failure(s, source, '无行情')
            : withSymbol(bySymbol[s.toUpperCase()]!, s),
    ];
  }
}

/// Historical price adapter that prefers `/api/market/history` and falls back
/// to [directFallback] when unconfigured or unavailable.
class ProxyHistoryDataSource extends HistoryDataSource {
  ProxyHistoryDataSource({
    required MarketSource source,
    required this.proxy,
    required this.directFallback,
  }) : super(source);

  final ServerMarketProxyClient proxy;
  final HistoryDataSource directFallback;

  @override
  Future<DailyPriceHistory> fetch(
    String symbol,
    DateTime from,
    DateTime to,
  ) async {
    final proxied = await proxy.fetchHistory(source, symbol, from, to);
    if (proxied != null && proxied.isNotEmpty) return proxied;
    return directFallback.fetch(symbol, from, to);
  }
}
