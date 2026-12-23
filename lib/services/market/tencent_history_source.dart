import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/enums.dart';
import 'history_source.dart';
import 'market_data_source.dart';

/// Tencent K-line history (the `proxy.finance.qq.com` / `ifzq.gtimg.cn`
/// gateways) — CORS-friendly replacement for the Sina K-line endpoints on
/// the web.
///
/// Symbols: sh/sz A-shares and indices, hk* (Hang Seng etc.), us* (US
/// indices), wh*CNY FX. Response rows are
/// `["date","open","close","high","low","volume",...]` under
/// `data.{symbol}.qfqday` (or `.day` for FX).
class TencentHistorySource extends HistoryDataSource {
  TencentHistorySource({http.Client? client})
      : _client = client ?? http.Client(),
        super(MarketSource.sina);

  final http.Client _client;
  final Map<String, String> _resolvedUsSymbols = {};

  /// Full endpoint URLs, tried in order. The path differs between the
  /// `proxy.finance.qq.com` gateway (`/ifzqgtimg/appstock/app/newfqkline/get`)
  /// and the legacy `*.ifzq.gtimg.cn` hosts (`/appstock/app/fqkline/get`), so
  /// the whole URL is carried here rather than just a host to swap out.
  ///
  /// `web.ifzq.gtimg.cn` began answering a WAF `501` (a JS challenge page,
  /// no data) around 2026-10-08, which is why the bare `ifzq.gtimg.cn` host
  /// became the primary one. By 2026-10-09 the WAF had caught up with that
  /// host too and *both* returned 501 — reproduced direct and through a
  /// proxy, with a browser UA and a Referer, on every `param` spelling, while
  /// `qt.gtimg.cn` quotes and the Eastmoney fund NAV endpoint stayed 200. The
  /// `proxy.finance.qq.com` gateway still serves the same qfq-adjusted
  /// `qfqday` payload, so it is queried first; the two dead hosts sit at the
  /// end to keep the feature alive if the WAF rule moves again.
  ///
  /// This is not cosmetic: a 501 comes back as an *empty* series, which the
  /// backfill used to accept as "no data" and then price every historical
  /// day of that holding with the current quote — the 2026-10-08
  /// 「今天的收益被算到 10-05」 bug.
  static const _endpoints = [
    'https://proxy.finance.qq.com/ifzqgtimg/appstock/app/newfqkline/get',
    'https://ifzq.gtimg.cn/appstock/app/fqkline/get',
    'https://web.ifzq.gtimg.cn/appstock/app/fqkline/get',
  ];

  static const _headers = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'Referer': 'https://gu.qq.com/',
  };

  /// Max rows per request accepted by the endpoint.
  static const _maxRows = 800;

  /// Calendar days per chunk (strictly below [_maxRows] even for 7-day feeds).
  static const _windowDays = 750;

  @override
  Future<DailyPriceHistory> fetch(String symbol, DateTime from, DateTime to) async {
    final result = <String, double>{};
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day);
    if (start.isAfter(end)) return result;
    final fromKey = _key(start);
    final toKey = _key(end);
    try {
      final resolvedSymbol = await _resolveHistorySymbol(symbol);
      if (resolvedSymbol == null) return result;
      var chunkStart = start;
      while (!chunkStart.isAfter(end)) {
        final nextEnd = DateTime(
          chunkStart.year,
          chunkStart.month,
          chunkStart.day + _windowDays - 1,
        );
        final chunkEnd = nextEnd.isAfter(end) ? end : nextEnd;
        final calendarDays = DateTime.utc(chunkEnd.year, chunkEnd.month, chunkEnd.day)
            .difference(DateTime.utc(chunkStart.year, chunkStart.month, chunkStart.day))
            .inDays;
        final count = (calendarDays + 20).clamp(1, _maxRows);
        _collect(
          await _request(resolvedSymbol, chunkStart, chunkEnd, count),
          result,
          fromKey,
          toKey,
        );
        chunkStart = DateTime(chunkEnd.year, chunkEnd.month, chunkEnd.day + 1);
      }
    } catch (_) {
      // Return what we have.
    }
    return result;
  }

  /// Tencent's US historical endpoint requires an exchange suffix (e.g.
  /// `usAAPL.OQ`), even when the quote endpoint accepts bare `usAAPL`.
  Future<String?> _resolveHistorySymbol(String symbol) async {
    if (!symbol.toLowerCase().startsWith('us')) return symbol;
    final ticker = symbol.substring(2).toUpperCase();
    final querySymbol = 'us$ticker';
    if (RegExp(
      r'\.(?:OQ|N|AM|PK|OB|PS)$',
      caseSensitive: false,
    ).hasMatch(ticker)) {
      return querySymbol;
    }
    final cached = _resolvedUsSymbols[querySymbol];
    if (cached != null) return cached;
    try {
      final response = await _client
          .get(Uri.https('qt.gtimg.cn', '/q=$querySymbol'))
          .timeout(marketHttpTimeout);
      if (response.statusCode != 200) return null;
      final text = latin1.decode(response.bodyBytes, allowInvalid: true);
      final match = RegExp(
        'v_${RegExp.escape(querySymbol)}="([^"]*)"',
        caseSensitive: false,
      ).firstMatch(text);
      if (match == null) return null;
      final fields = match.group(1)!.split('~');
      if (fields.length < 3) return null;
      final resolved = fields[2].trim().toUpperCase();
      final prefix = '$ticker.';
      if (!resolved.startsWith(prefix) ||
          !RegExp(r'^[A-Z0-9.\-]+$').hasMatch(resolved) ||
          resolved.length <= prefix.length) {
        return null;
      }
      final full = 'us$resolved';
      _resolvedUsSymbols[querySymbol] = full;
      return full;
    } catch (_) {
      return null;
    }
  }

  /// Rows for [symbol] in [from]..[to]. The endpoints are tried in order, but
  /// only when the request itself failed (transport error or non-200): a
  /// well-formed response is taken at face value even when it carries no
  /// rows, because a symbol can legitimately have no bars in the window.
  Future<List<List<dynamic>>> _request(
    String symbol,
    DateTime from,
    DateTime to,
    int count,
  ) async {
    for (final base in _endpoints) {
      final rows = await _requestFrom(base, symbol, from, to, count);
      if (rows != null) return rows;
    }
    return const [];
  }

  /// Rows from [base], or null when the request did not yield a usable
  /// payload (so the caller can try the next host).
  Future<List<List<dynamic>>?> _requestFrom(
    String base,
    String symbol,
    DateTime from,
    DateTime to,
    int count,
  ) async {
    try {
      final uri = Uri.parse(base).replace(queryParameters: {
        'param': '$symbol,day,${_key(from)},${_key(to)},$count,qfq',
      });
      final resp =
          await _client.get(uri, headers: _headers).timeout(marketHttpTimeout);
      if (resp.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final data = json['data']?[symbol] as Map<String, dynamic>?;
      if (data == null) return null;
      return ((data['qfqday'] ?? data['day'] ?? const []) as List)
          .cast<List<dynamic>>();
    } catch (_) {
      return null;
    }
  }

  void _collect(
    List<List<dynamic>> rows,
    Map<String, double> result,
    String fromKey,
    String toKey,
  ) {
    for (final row in rows) {
      if (row.length < 3) continue;
      final date = row[0].toString();
      if (date.compareTo(fromKey) < 0 || date.compareTo(toKey) > 0) continue;
      final close = double.tryParse(row[2].toString());
      if (close != null && close > 0) result[date] = close;
    }
  }

  static String _key(DateTime d) {
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}-$m-$day';
  }
}
