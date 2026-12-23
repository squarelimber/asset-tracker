import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:sqlite3/sqlite3.dart';

typedef MarketHttpGet = Future<({int statusCode, List<int> bodyBytes})> Function(
  Uri uri, {
  Map<String, String>? headers,
});

/// Server-side unified market data proxy & SQLite cache.
///
/// Serves live quotes (short TTL cache), historical daily closes (persistent
/// SQLite cache), A-share trading calendar, and security name search from a
/// single authenticated API so clients avoid CORS workarounds, repeated
/// multi-endpoint scrapes, and third-party WAF outages.
class MarketProxyService {
  MarketProxyService(
    this._db, {
    MarketHttpGet? httpGet,
    DateTime Function()? clock,
    this.quoteTtl = const Duration(seconds: 30),
    this.calendarTtl = const Duration(hours: 12),
    this.searchTtl = const Duration(minutes: 5),
  })  : _httpGet = httpGet ?? _defaultHttpGet,
        _clock = clock ?? DateTime.now {
    _initTables();
  }

  final Database _db;
  final MarketHttpGet _httpGet;
  final DateTime Function() _clock;
  final Duration quoteTtl;
  final Duration calendarTtl;
  final Duration searchTtl;

  final Map<String, ({List<Map<String, dynamic>> results, DateTime fetchedAt})>
      _searchCache = {};

  static const double _gramsPerTroyOunce = 31.1034768;
  static const _goldAliases = {'XAU', 'AU99.99', 'AU9999', 'GOLD'};
  static const _fxTencentSymbols = <String, String>{
    'USD': 'whUSDCNY',
    'EUR': 'whEURCNY',
    'HKD': 'whHKDCNY',
    'GBP': 'whGBPCNY',
    'AUD': 'whAUDCNY',
    'CAD': 'whCADCNY',
    'JPY': 'whJPYCNY',
    'CHF': 'whCHFCNY',
  };

  static const _klineEndpoints = [
    'https://proxy.finance.qq.com/ifzqgtimg/appstock/app/newfqkline/get',
    'https://ifzq.gtimg.cn/appstock/app/fqkline/get',
    'https://web.ifzq.gtimg.cn/appstock/app/fqkline/get',
  ];

  void _initTables() {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS market_quote_cache (
        cache_key TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS market_history_cache (
        source TEXT NOT NULL,
        symbol TEXT NOT NULL,
        date TEXT NOT NULL,
        close REAL NOT NULL,
        fetched_at_ms INTEGER NOT NULL,
        PRIMARY KEY (source, symbol, date)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS market_history_coverage (
        source TEXT NOT NULL,
        symbol TEXT NOT NULL,
        covered_from TEXT NOT NULL,
        covered_to TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL,
        PRIMARY KEY (source, symbol)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS market_calendar_cache (
        year INTEGER PRIMARY KEY,
        days TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      );
    ''');
  }

  /// GET /api/market/quotes?source=<sina|eastmoney|sge|forex|coingecko>&symbols=a,b
  Future<Response> handleQuotes(Request req) async {
    final source = (req.url.queryParameters['source'] ?? '').trim().toLowerCase();
    final rawSymbols = (req.url.queryParameters['symbols'] ?? '').trim();
    if (source.isEmpty || rawSymbols.isEmpty) {
      return Response.badRequest(body: 'source and symbols are required');
    }
    final symbols = rawSymbols
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();
    if (symbols.isEmpty || symbols.length > 100) {
      return Response.badRequest(body: 'symbols must have 1..100 items');
    }

    final quotes = await fetchQuotes(source, symbols);
    return _json({'source': source, 'quotes': quotes});
  }

  /// GET /api/market/history?source=<sina|eastmoney|sge|forex>&symbol=<s>&from=yyyy-MM-dd&to=yyyy-MM-dd
  Future<Response> handleHistory(Request req) async {
    final source = (req.url.queryParameters['source'] ?? '').trim().toLowerCase();
    final symbol = (req.url.queryParameters['symbol'] ?? '').trim();
    final from = (req.url.queryParameters['from'] ?? '').trim();
    final to = (req.url.queryParameters['to'] ?? '').trim();
    if (source.isEmpty || symbol.isEmpty || !_isDateKey(from) || !_isDateKey(to)) {
      return Response.badRequest(
        body: 'source, symbol, from (yyyy-MM-dd), and to (yyyy-MM-dd) are required',
      );
    }
    if (from.compareTo(to) > 0) {
      return Response.badRequest(body: 'from must be on or before to');
    }

    final prices = await fetchHistory(source, symbol, from, to);
    return _json({
      'source': source,
      'symbol': symbol,
      'from': from,
      'to': to,
      'prices': prices,
    });
  }

  /// GET /api/market/calendar?year=2026
  Future<Response> handleCalendar(Request req) async {
    final year = int.tryParse(req.url.queryParameters['year'] ?? '');
    if (year == null || year < 2000 || year > 2100) {
      return Response.badRequest(body: 'valid year (2000..2100) is required');
    }
    final days = await fetchCalendar(year);
    return _json({'year': year, 'days': days});
  }

  /// GET /api/market/search?q=<query>&includeFunds=true|false
  Future<Response> handleSearch(Request req) async {
    final query = (req.url.queryParameters['q'] ?? '').trim();
    if (query.isEmpty) {
      return _json({'query': '', 'results': const <Object>[]});
    }
    final includeFunds = req.url.queryParameters['includeFunds'] == 'true';
    final results = await searchSecurities(query, includeFunds: includeFunds);
    return _json({'query': query, 'results': results});
  }

  Future<List<Map<String, dynamic>>> fetchQuotes(
    String source,
    List<String> symbols,
  ) async {
    final nowMs = _clock().millisecondsSinceEpoch;
    final ttlMs = quoteTtl.inMilliseconds;
    final cached = <String, Map<String, dynamic>>{};
    final missing = <String>[];

    for (final s in symbols) {
      final key = _quoteCacheKey(source, s);
      final rows = _db.select(
        'SELECT payload, fetched_at_ms FROM market_quote_cache WHERE cache_key = ?;',
        [key],
      );
      if (rows.isNotEmpty) {
        final fetchedAtMs = rows.first['fetched_at_ms'] as int;
        if (nowMs - fetchedAtMs <= ttlMs) {
          cached[key] = jsonDecode(rows.first['payload'] as String)
              as Map<String, dynamic>;
          continue;
        }
      }
      missing.add(s);
    }

    if (missing.isNotEmpty) {
      final fetched = await _fetchQuotesUpstream(source, missing);
      for (final q in fetched) {
        final sym = q['symbol'] as String;
        final key = _quoteCacheKey(source, sym);
        cached[key] = q;
        if (q['ok'] == true) {
          _db.execute(
            '''
            INSERT OR REPLACE INTO market_quote_cache (cache_key, payload, fetched_at_ms)
            VALUES (?, ?, ?);
            ''',
            [key, jsonEncode(q), nowMs],
          );
        }
      }
    }

    return [
      for (final s in symbols)
        cached[_quoteCacheKey(source, s)] ?? _failureQuote(s, source, '无行情'),
    ];
  }

  Future<Map<String, double>> fetchHistory(
    String source,
    String symbol,
    String from,
    String to,
  ) async {
    final normSymbol =
        (source == 'sge' || source == 'forex') ? symbol.toUpperCase() : symbol;
    final covRows = _db.select(
      '''
      SELECT covered_from, covered_to, fetched_at_ms
      FROM market_history_coverage
      WHERE source = ? AND symbol = ?;
      ''',
      [source, normSymbol],
    );
    final now = _clock();
    final todayStr = _dateKey(now);
    final coversRequest = covRows.isNotEmpty &&
        (covRows.first['covered_from'] as String).compareTo(from) <= 0 &&
        (covRows.first['covered_to'] as String).compareTo(to) >= 0 &&
        (to.compareTo(todayStr) < 0 ||
            now.millisecondsSinceEpoch - (covRows.first['fetched_at_ms'] as int) <=
                const Duration(minutes: 15).inMilliseconds);

    if (!coversRequest) {
      final fetched = await _fetchHistoryUpstream(source, normSymbol, from, to);
      final upstream = fetched.prices;
      if (upstream.isNotEmpty) {
        final nowMs = now.millisecondsSinceEpoch;
        _db.execute('BEGIN IMMEDIATE;');
        try {
          final stmt = _db.prepare('''
            INSERT OR REPLACE INTO market_history_cache
              (source, symbol, date, close, fetched_at_ms)
            VALUES (?, ?, ?, ?, ?);
          ''');
          try {
            for (final e in upstream.entries) {
              stmt.execute([source, normSymbol, e.key, e.value, nowMs]);
            }
          } finally {
            stmt.dispose();
          }
          final yesterdayStr = _dateKey(
            DateTime(now.year, now.month, now.day - 1),
          );
          var effectiveTo = to.compareTo(todayStr) > 0 ? todayStr : to;
          if (effectiveTo == todayStr &&
              (source != 'eastmoney' || !upstream.containsKey(todayStr))) {
            effectiveTo = yesterdayStr;
          }
          if (source == 'eastmoney' && upstream.isNotEmpty) {
            final recentFloor = _dateKey(
              DateTime(now.year, now.month, now.day - 3),
            );
            if (effectiveTo.compareTo(recentFloor) >= 0) {
              final latestFetched = upstream.keys.reduce(
                (a, b) => a.compareTo(b) >= 0 ? a : b,
              );
              if (latestFetched.compareTo(effectiveTo) < 0) {
                effectiveTo = latestFetched;
              }
            }
          }
          String mergedFrom = from;
          String mergedTo = effectiveTo;
          // Only persist coverage when every page/chunk succeeded; partial
          // upstream pagination failures must never poison coverage forever.
          var shouldUpdateCoverage =
              fetched.complete && from.compareTo(effectiveTo) <= 0;
          if (shouldUpdateCoverage && covRows.isNotEmpty) {
            final prevFrom = covRows.first['covered_from'] as String;
            final prevTo = covRows.first['covered_to'] as String;
            final prevFromDate = DateTime.tryParse(prevFrom);
            final prevToDate = DateTime.tryParse(prevTo);
            final fromDate = DateTime.tryParse(from);
            final toDate = DateTime.tryParse(effectiveTo);
            // Only merge coverage windows when they overlap or touch (<=1 day
            // gap). Merging disjoint windows would falsely claim the unfetched
            // middle gap is cached; if the existing window is newer, keep it
            // intact instead of trashing recent cache coverage.
            final contiguous =
                prevFromDate != null &&
                prevToDate != null &&
                fromDate != null &&
                toDate != null &&
                !fromDate.isAfter(prevToDate.add(const Duration(days: 1))) &&
                !toDate.isBefore(prevFromDate.subtract(const Duration(days: 1)));
            if (contiguous) {
              mergedFrom = from.compareTo(prevFrom) < 0 ? from : prevFrom;
              mergedTo = effectiveTo.compareTo(prevTo) > 0
                  ? effectiveTo
                  : prevTo;
            } else if (prevTo.compareTo(effectiveTo) > 0) {
              shouldUpdateCoverage = false;
            }
          }
          if (shouldUpdateCoverage) {
            _db.execute(
              '''
              INSERT OR REPLACE INTO market_history_coverage
                (source, symbol, covered_from, covered_to, fetched_at_ms)
              VALUES (?, ?, ?, ?, ?);
              ''',
              [source, normSymbol, mergedFrom, mergedTo, nowMs],
            );
          }
          _db.execute('COMMIT;');
        } catch (_) {
          _db.execute('ROLLBACK;');
          rethrow;
        }
      }
    }

    final rows = _db.select(
      '''
      SELECT date, close FROM market_history_cache
      WHERE source = ? AND symbol = ? AND date >= ? AND date <= ?
      ORDER BY date ASC;
      ''',
      [source, normSymbol, from, to],
    );
    return {
      for (final row in rows) row['date'] as String: (row['close'] as num).toDouble(),
    };
  }

  Future<List<String>> fetchCalendar(int year) async {
    final nowMs = _clock().millisecondsSinceEpoch;
    final cached = _db.select(
      'SELECT days, fetched_at_ms FROM market_calendar_cache WHERE year = ?;',
      [year],
    );
    if (cached.isNotEmpty &&
        nowMs - (cached.first['fetched_at_ms'] as int) <=
            calendarTtl.inMilliseconds) {
      return (jsonDecode(cached.first['days'] as String) as List).cast<String>();
    }
    try {
      final uri = Uri.parse(
        'https://push2his.eastmoney.com/api/qt/stock/kline/get',
      ).replace(queryParameters: {
        'secid': '1.000001',
        'fields1': 'f1,f2,f3,f4,f5,f6',
        'fields2': 'f51',
        'klt': '101',
        'fqt': '0',
        'beg': '${year}0101',
        'end': '${year + 1}0101',
        'lmt': '366',
      });
      final resp = await _httpGet(uri);
      if (resp.statusCode == 200) {
        final body = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final klines = (body['data']?['klines'] as List?) ?? const [];
        final days = <String>{
          for (final k in klines)
            if (k is String && k.trim().isNotEmpty) k.split(',')[0].trim(),
        };
        if (days.isNotEmpty) {
          final existing = cached.isEmpty
              ? const <String>[]
              : (jsonDecode(cached.first['days'] as String) as List).cast<String>();
          final merged = <String>{...existing, ...days}.toList()..sort();
          _db.execute(
            '''
            INSERT OR REPLACE INTO market_calendar_cache (year, days, fetched_at_ms)
            VALUES (?, ?, ?);
            ''',
            [year, jsonEncode(merged), nowMs],
          );
          return merged;
        }
      }
    } catch (_) {
      // Fall back to stale cache if available.
    }
    if (cached.isNotEmpty) {
      return (jsonDecode(cached.first['days'] as String) as List).cast<String>();
    }
    return const [];
  }

  Future<List<Map<String, dynamic>>> searchSecurities(
    String query, {
    bool includeFunds = false,
  }) async {
    final key = '${includeFunds ? '1' : '0'}:${query.toLowerCase()}';
    final now = _clock();
    final hit = _searchCache[key];
    if (hit != null && now.difference(hit.fetchedAt) <= searchTtl) {
      return hit.results;
    }

    final results = <Map<String, dynamic>>[];
    final seen = <String>{};
    try {
      final uri = Uri.parse(
        'https://proxy.finance.qq.com/ifzqgtimg/appstock/smartbox/search/get',
      ).replace(queryParameters: {'q': query});
      final resp = await _httpGet(uri);
      if (resp.statusCode == 200) {
        final body = jsonDecode(utf8.decode(resp.bodyBytes));
        final rows = body is Map && body['data'] is Map
            ? body['data']['stock']
            : null;
        if (rows is List) {
          for (final row in rows) {
            if (row is! List || row.length < 5) continue;
            final exchange = row[0].toString().toLowerCase();
            final code = row[1].toString().trim();
            final name = row[2]?.toString().trim() ?? '';
            final category = row[4].toString().toUpperCase();
            if (name.isEmpty || code.isEmpty) continue;
            final symbol = exchange == 'us'
                ? 'us${code.toUpperCase()}'
                : '$exchange$code';
            if (!includeFunds && exchange == 'jj') continue;
            if (seen.add(symbol)) {
              results.add({
                'symbol': symbol,
                'code': code,
                'name': name,
                'exchange': exchange,
                'category': category,
              });
            }
          }
        }
      }
    } catch (_) {
      // Fall through to Eastmoney fund lookup for bare 6-digit codes.
    }

    if (includeFunds &&
        RegExp(r'^\d{6}$').hasMatch(query) &&
        !seen.contains('jj$query')) {
      try {
        final uri = Uri.parse(
          'https://fundmobapi.eastmoney.com/FundMNewApi/FundMNFInfo',
        ).replace(queryParameters: {
          'FCODES': query,
          'deviceid': 'Wap',
          'plat': 'Wap',
          'product': 'EFund',
          'version': '2.0.0',
        });
        final resp = await _httpGet(uri);
        if (resp.statusCode == 200) {
          final body = jsonDecode(utf8.decode(resp.bodyBytes));
          final rows = body is Map ? body['Datas'] : null;
          if (rows is List) {
            for (final row in rows) {
              if (row is Map && row['FCODE']?.toString() == query) {
                final name = row['SHORTNAME']?.toString().trim() ?? '';
                if (name.isNotEmpty && seen.add('jj$query')) {
                  results.add({
                    'symbol': 'jj$query',
                    'code': query,
                    'name': name,
                    'exchange': 'jj',
                    'category': 'FUND',
                  });
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    _searchCache.remove(key);
    _searchCache[key] = (results: results, fetchedAt: now);
    if (_searchCache.length > 200) {
      _searchCache.removeWhere(
        (_, entry) => now.difference(entry.fetchedAt) > searchTtl,
      );
      while (_searchCache.length > 200) {
        _searchCache.remove(_searchCache.keys.first);
      }
    }
    return results;
  }

  // ---------------------------------------------------------------------------
  // Upstream adapters (server-side, no CORS restrictions)
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> _fetchQuotesUpstream(
    String source,
    List<String> symbols,
  ) async {
    switch (source) {
      case 'sina':
        return _fetchTencentQuotes(source, symbols);
      case 'eastmoney':
        return _fetchEastmoneyFundQuotes(symbols);
      case 'sge':
      case 'forex':
        return _fetchGoldFxQuotes(source, symbols);
      case 'coingecko':
        return _fetchCoinGeckoQuotes(symbols);
      default:
        return [for (final s in symbols) _failureQuote(s, source, '不支持的数据源')];
    }
  }

  Future<List<Map<String, dynamic>>> _fetchTencentQuotes(
    String source,
    List<String> symbols,
  ) async {
    final nowIso = _clock().toUtc().toIso8601String();
    try {
      final resp = await _httpGet(
        Uri.parse('https://qt.gtimg.cn/q=${symbols.join(',')}'),
      );
      if (resp.statusCode != 200) {
        return [
          for (final s in symbols) _failureQuote(s, source, 'HTTP ${resp.statusCode}'),
        ];
      }
      final text = latin1.decode(resp.bodyBytes, allowInvalid: true);
      final parsed = _parseTencentText(text, source, nowIso);
      final lowerParsed = {
        for (final entry in parsed.entries) entry.key.toLowerCase(): entry.value,
      };
      Map<String, dynamic>? lookup(String s) {
        final lower = s.toLowerCase();
        var hit = parsed[s] ?? lowerParsed[lower];
        if (hit == null && lower.startsWith('us')) {
          final dot = lower.indexOf('.');
          if (dot > 2) hit = lowerParsed[lower.substring(0, dot)];
        }
        return hit == null ? null : {...hit, 'symbol': s};
      }

      return [
        for (final s in symbols) lookup(s) ?? _failureQuote(s, source, '无行情'),
      ];
    } catch (_) {
      return [for (final s in symbols) _failureQuote(s, source, '请求失败')];
    }
  }

  Future<List<Map<String, dynamic>>> _fetchGoldFxQuotes(
    String source,
    List<String> symbols,
  ) async {
    final nowIso = _clock().toUtc().toIso8601String();
    final golds = symbols.where((s) => _goldAliases.contains(s.toUpperCase())).toList();
    final fx = symbols
        .where((s) => _fxTencentSymbols.containsKey(s.toUpperCase()))
        .map((s) => s.toUpperCase())
        .toList();
    final reqCodes = <String>{
      if (golds.isNotEmpty) ...['hf_XAU', 'whUSDCNY'],
      for (final c in fx) _fxTencentSymbols[c]!,
    };
    if (reqCodes.isEmpty) {
      return [for (final s in symbols) _failureQuote(s, source, '不支持的代码')];
    }
    try {
      final resp = await _httpGet(
        Uri.parse('https://qt.gtimg.cn/q=${reqCodes.join(',')}'),
      );
      if (resp.statusCode != 200) {
        return [
          for (final s in symbols) _failureQuote(s, source, 'HTTP ${resp.statusCode}'),
        ];
      }
      final text = latin1.decode(resp.bodyBytes, allowInvalid: true);
      final parsed = _parseTencentText(text, source, nowIso);
      final usd = parsed['whUSDCNY'];
      final xau = parsed['hf_XAU'];
      final out = <Map<String, dynamic>>[];

      for (final s in symbols) {
        final upper = s.toUpperCase();
        if (_goldAliases.contains(upper)) {
          final usdPrice = (usd?['price'] as num?)?.toDouble();
          final xauPrice = (xau?['price'] as num?)?.toDouble();
          if (usdPrice == null || usdPrice <= 0 || xauPrice == null || xauPrice <= 0) {
            out.add(_failureQuote(s, source, '金价或汇率不可用'));
            continue;
          }
          final cnyPerGram = xauPrice * usdPrice / _gramsPerTroyOunce;
          final xauPrev = (xau?['prevClose'] as num?)?.toDouble();
          final prevCny = (xauPrev == null || xauPrev <= 0)
              ? null
              : xauPrev * usdPrice / _gramsPerTroyOunce;
          out.add({
            'symbol': s,
            'source': source,
            'name': '黄金 (Au99.99)',
            'price': cnyPerGram,
            'currency': 'CNY',
            'prevClose': prevCny,
            'change': prevCny == null ? null : cnyPerGram - prevCny,
            'changePct': (prevCny == null || prevCny == 0)
                ? null
                : (cnyPerGram - prevCny) / prevCny,
            'quoteDate': null,
            'fetchedAt': nowIso,
            'ok': true,
          });
        } else if (_fxTencentSymbols.containsKey(upper)) {
          final q = parsed[_fxTencentSymbols[upper]!];
          if (q == null || q['ok'] != true) {
            out.add(_failureQuote(s, source, '无行情'));
          } else {
            out.add({...q, 'symbol': upper, 'name': 'CNY/$upper'});
          }
        } else {
          out.add(_failureQuote(s, source, '不支持的代码'));
        }
      }
      return out;
    } catch (_) {
      return [for (final s in symbols) _failureQuote(s, source, '请求失败')];
    }
  }

  Future<List<Map<String, dynamic>>> _fetchEastmoneyFundQuotes(
    List<String> symbols,
  ) async {
    final nowIso = _clock().toUtc().toIso8601String();
    try {
      final codes = symbols.map(Uri.encodeComponent).join(',');
      final resp = await _httpGet(Uri.parse(
        'https://fundmobapi.eastmoney.com/FundMNewApi/FundMNFInfo'
        '?FCODES=$codes&deviceid=Wap&plat=Wap&product=EFund&version=2.0.0',
      ));
      if (resp.statusCode != 200) {
        return [
          for (final s in symbols) _failureQuote(s, 'eastmoney', 'HTTP ${resp.statusCode}'),
        ];
      }
      final body = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final rows = (body['Datas'] as List?) ?? const [];
      final byCode = <String, Map<String, dynamic>>{};
      for (final row in rows) {
        if (row is Map<String, dynamic>) {
          final code = row['FCODE']?.toString();
          if (code != null && code.isNotEmpty) byCode[code] = row;
        }
      }
      return [
        for (final s in symbols) _parseEastmoneyFundRow(s, byCode[s], nowIso),
      ];
    } catch (_) {
      return [for (final s in symbols) _failureQuote(s, 'eastmoney', '请求失败')];
    }
  }

  Future<List<Map<String, dynamic>>> _fetchCoinGeckoQuotes(
    List<String> symbols,
  ) async {
    final nowIso = _clock().toUtc().toIso8601String();
    try {
      final uri = Uri.parse('https://api.coingecko.com/api/v3/simple/price')
          .replace(queryParameters: {
        'ids': symbols.map((s) => s.toLowerCase()).toSet().join(','),
        'vs_currencies': 'cny',
        'include_24hr_change': 'true',
      });
      final resp = await _httpGet(uri);
      if (resp.statusCode != 200) {
        return [
          for (final s in symbols) _failureQuote(s, 'coingecko', 'HTTP ${resp.statusCode}'),
        ];
      }
      final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final out = <Map<String, dynamic>>[];
      for (final s in symbols) {
        final coin = data[s] ?? data[s.toLowerCase()];
        if (coin is! Map<String, dynamic>) {
          out.add(_failureQuote(s, 'coingecko', '未知币种'));
          continue;
        }
        final price = (coin['cny'] as num?)?.toDouble();
        final pct = (coin['cny_24h_change'] as num?)?.toDouble();
        if (price == null || !price.isFinite || price <= 0) {
          out.add(_failureQuote(s, 'coingecko', '无行情'));
          continue;
        }
        final validPct = pct != null && pct.isFinite && pct > -100;
        final prev = validPct ? price / (1 + pct / 100) : null;
        out.add({
          'symbol': s,
          'source': 'coingecko',
          'name': s,
          'price': price,
          'currency': 'CNY',
          'prevClose': prev,
          'change': prev == null ? null : price - prev,
          'changePct': (pct != null && pct.isFinite) ? pct / 100 : null,
          'quoteDate': null,
          'fetchedAt': nowIso,
          'ok': true,
        });
      }
      return out;
    } catch (_) {
      return [for (final s in symbols) _failureQuote(s, 'coingecko', '请求失败')];
    }
  }

  Future<({Map<String, double> prices, bool complete})> _fetchHistoryUpstream(
    String source,
    String symbol,
    String from,
    String to,
  ) async {
    switch (source) {
      case 'sina':
        return _fetchTencentKlineHistory(symbol, from, to);
      case 'eastmoney':
        return _fetchEastmoneyHistory(symbol, from, to);
      case 'forex':
        final fxCode = _fxTencentSymbols[symbol.toUpperCase()];
        if (fxCode == null) return (prices: const <String, double>{}, complete: true);
        return _fetchTencentKlineHistory(fxCode, from, to);
      case 'sge':
        if (!_goldAliases.contains(symbol.toUpperCase())) {
          return (prices: const <String, double>{}, complete: true);
        }
        final xau = await _fetchEastmoneyGlobalHistory('122.XAU', from, to);
        final usd = await _fetchTencentKlineHistory('whUSDCNY', from, to);
        if (xau.prices.isEmpty || usd.prices.isEmpty) {
          return (prices: const <String, double>{}, complete: false);
        }
        final sortedUsd = usd.prices.keys.toList()..sort();
        final out = <String, double>{};
        for (final e in xau.prices.entries) {
          final rate = _onOrBefore(sortedUsd, usd.prices, e.key);
          if (rate != null && rate > 0) {
            out[e.key] = e.value * rate / _gramsPerTroyOunce;
          }
        }
        return (prices: out, complete: xau.complete && usd.complete);
      default:
        return (prices: const <String, double>{}, complete: true);
    }
  }

  Future<({Map<String, double> prices, bool complete})> _fetchEastmoneyGlobalHistory(
    String secId,
    String from,
    String to,
  ) async {
    final result = <String, double>{};
    var complete = false;
    try {
      final uri = Uri.https(
        'push2his.eastmoney.com',
        '/api/qt/stock/kline/get',
        {
          'secid': secId,
          'fields1': 'f1,f2,f3,f4,f5,f6',
          'fields2': 'f51,f53',
          'klt': '101',
          'fqt': '0',
          'beg': from.replaceAll('-', ''),
          'end': to.replaceAll('-', ''),
          'lmt': '1000',
        },
      );
      final resp = await _httpGet(uri, headers: const {
        'Referer': 'https://quote.eastmoney.com/',
        'User-Agent': 'Mozilla/5.0',
      });
      if (resp.statusCode != 200) return (prices: result, complete: false);
      final body = jsonDecode(utf8.decode(resp.bodyBytes));
      final klines = body is Map && body['data'] is Map
          ? body['data']['klines']
          : null;
      if (klines is! List) return (prices: result, complete: false);
      for (final item in klines) {
        if (item is! String) continue;
        final parts = item.split(',');
        if (parts.length < 2) continue;
        final d = parts[0];
        if (d.compareTo(from) < 0 || d.compareTo(to) > 0) continue;
        final close = double.tryParse(parts[1]);
        if (close != null && close.isFinite && close > 0) result[d] = close;
      }
      complete = true;
    } catch (_) {
      complete = false;
    }
    return (prices: result, complete: complete);
  }

  Future<String> _resolveTencentHistorySymbol(String symbol) async {
    if (!symbol.toLowerCase().startsWith('us')) return symbol;
    final ticker = symbol.substring(2);
    if (RegExp(r'\.(?:OQ|N|AM|PK|OB|PS)$', caseSensitive: false).hasMatch(ticker)) {
      return symbol;
    }
    try {
      final resp = await _httpGet(Uri.https('qt.gtimg.cn', '/q=$symbol'));
      if (resp.statusCode != 200) return symbol;
      final text = latin1.decode(resp.bodyBytes, allowInvalid: true);
      final m = RegExp('v_${RegExp.escape(symbol)}="([^"]*)"', caseSensitive: false)
          .firstMatch(text);
      if (m == null) return symbol;
      final fields = m.group(1)!.split('~');
      if (fields.length < 3) return symbol;
      final resolved = fields[2].trim().toUpperCase();
      final prefix = '${ticker.toUpperCase()}.';
      if (resolved.startsWith(prefix) &&
          RegExp(r'^[A-Z0-9.\-]+$').hasMatch(resolved) &&
          resolved.length > prefix.length) {
        return 'us$resolved';
      }
    } catch (_) {}
    return symbol;
  }

  Future<({Map<String, double> prices, bool complete})> _fetchTencentKlineHistory(
    String symbol,
    String from,
    String to,
  ) async {
    final resolved = await _resolveTencentHistorySymbol(symbol);
    final adjMode = resolved.startsWith('wh') ? 'bfq' : 'qfq';
    final start = DateTime.parse(from);
    final end = DateTime.parse(to);
    final result = <String, double>{};
    var complete = true;
    var cursor = start;
    while (!cursor.isAfter(end)) {
      final next = DateTime(cursor.year, cursor.month, cursor.day + 749);
      final chunkEnd = next.isAfter(end) ? end : next;
      final days = chunkEnd.difference(cursor).inDays + 20;
      final count = days.clamp(1, 800);
      List<dynamic>? rows;
      for (final base in _klineEndpoints) {
        try {
          final uri = Uri.parse(base).replace(queryParameters: {
            'param': '$resolved,day,${_dateKey(cursor)},${_dateKey(chunkEnd)},$count,$adjMode',
          });
          final resp = await _httpGet(uri, headers: const {
            'Referer': 'https://gu.qq.com/',
            'User-Agent': 'Mozilla/5.0',
          });
          if (resp.statusCode != 200) continue;
          final body = jsonDecode(utf8.decode(resp.bodyBytes));
          if (body is! Map || body['data'] is! Map) continue;
          final symData = (body['data'] as Map)[resolved];
          if (symData is! Map) continue;
          final list = adjMode == 'qfq'
              ? (symData['qfqday'] ?? symData['day'])
              : (symData['day'] ?? symData['qfqday']);
          if (list is List) {
            rows = list;
            break;
          }
        } catch (_) {}
      }
      if (rows == null) {
        complete = false;
      } else {
        for (final row in rows) {
          if (row is! List || row.length < 3) continue;
          final d = row[0].toString();
          if (d.compareTo(from) < 0 || d.compareTo(to) > 0) continue;
          final close = double.tryParse(row[2].toString());
          if (close != null && close.isFinite && close > 0) result[d] = close;
        }
      }
      cursor = DateTime(chunkEnd.year, chunkEnd.month, chunkEnd.day + 1);
    }
    return (prices: result, complete: complete);
  }

  Future<({Map<String, double> prices, bool complete})> _fetchEastmoneyHistory(
    String symbol,
    String from,
    String to,
  ) async {
    final result = <String, double>{};
    var complete = true;
    try {
      const maxPages = 60;
      for (var page = 1; page <= maxPages; page++) {
        final uri = Uri.parse('https://api.fund.eastmoney.com/f10/lsjz')
            .replace(queryParameters: {
          'fundCode': symbol,
          'pageIndex': '$page',
          'pageSize': '50',
          'startDate': from,
          'endDate': to,
        });
        final resp = await _httpGet(uri, headers: const {
          'Referer': 'http://fundf10.eastmoney.com/',
          'User-Agent': 'Mozilla/5.0',
        });
        if (resp.statusCode != 200) {
          complete = false;
          break;
        }
        final body = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
        final list = (body['Data']?['LSJZList'] as List?) ?? const [];
        if (list.isEmpty) break;
        for (final item in list) {
          if (item is! Map) continue;
          final d = item['FSRQ']?.toString() ?? '';
          final nav = double.tryParse(item['DWJZ']?.toString() ?? '');
          if (_isDateKey(d) && nav != null && nav.isFinite && nav > 0) {
            result[d] = nav;
          }
        }
        if (list.length < 50) break;
        if (page == maxPages) complete = false;
      }
    } catch (_) {
      complete = false;
    }
    return (prices: result, complete: complete);
  }

  Map<String, Map<String, dynamic>> _parseTencentText(
    String text,
    String source,
    String nowIso,
  ) {
    final out = <String, Map<String, dynamic>>{};
    final regex = RegExp(r'v_([^\s=]+)="([^"]*)"');
    for (final m in regex.allMatches(text)) {
      final code = m.group(1)!;
      final raw = m.group(2)!;
      if (code.startsWith('hf_')) {
        final f = raw.split(',');
        if (f.length < 8) continue;
        final price = double.tryParse(f[0]);
        final prev = double.tryParse(f[7]);
        final pct = double.tryParse(f[1]);
        if (price == null || !price.isFinite || price <= 0) continue;
        final validPrev = (prev != null && prev.isFinite && prev > 0) ? prev : null;
        out[code] = {
          'symbol': code,
          'source': source,
          'name': '',
          'price': price,
          'currency': 'USD',
          'prevClose': validPrev,
          'change': validPrev == null ? null : price - validPrev,
          'changePct': (pct != null && pct.isFinite) ? pct / 100 : null,
          'quoteDate': null,
          'fetchedAt': nowIso,
          'ok': true,
        };
      } else if (code.startsWith('wh')) {
        final f = raw.split('~');
        if (f.length < 14) continue;
        final price = double.tryParse(f[3]);
        final prev = double.tryParse(f[6]);
        final chg = double.tryParse(f[12]);
        final pct = double.tryParse(f[13]);
        if (price == null || !price.isFinite || price <= 0) continue;
        out[code] = {
          'symbol': code,
          'source': source,
          'name': '',
          'price': price,
          'currency': 'CNY',
          'prevClose': (prev != null && prev.isFinite && prev > 0) ? prev : null,
          'change': (chg != null && chg.isFinite) ? chg : null,
          'changePct': (pct != null && pct.isFinite) ? pct / 100 : null,
          'quoteDate': null,
          'fetchedAt': nowIso,
          'ok': true,
        };
      } else {
        final f = raw.split('~');
        if (f.length < 33) continue;
        final price = double.tryParse(f[3]);
        final prev = double.tryParse(f[4]);
        final chg = double.tryParse(f[31]);
        final pct = double.tryParse(f[32]);
        if (price == null || !price.isFinite || price <= 0) continue;
        final lowerCode = code.toLowerCase();
        final currency = lowerCode.startsWith('hk')
            ? 'HKD'
            : lowerCode.startsWith('us')
            ? 'USD'
            : 'CNY';
        out[code] = {
          'symbol': code,
          'source': source,
          'name': '',
          'price': price,
          'currency': currency,
          'prevClose': (prev != null && prev.isFinite && prev > 0) ? prev : null,
          'change': (chg != null && chg.isFinite) ? chg : null,
          'changePct': (pct != null && pct.isFinite) ? pct / 100 : null,
          'quoteDate': _parseQuoteDate(f[30]),
          'fetchedAt': nowIso,
          'ok': true,
        };
      }
    }
    return out;
  }

  static Map<String, dynamic> _parseEastmoneyFundRow(
    String symbol,
    Map<String, dynamic>? row,
    String nowIso,
  ) {
    if (row == null) return _failureQuote(symbol, 'eastmoney', '无此基金净值');
    final nav = double.tryParse(row['NAV']?.toString() ?? '');
    if (nav == null || !nav.isFinite || nav <= 0) {
      return _failureQuote(symbol, 'eastmoney', '净值异常');
    }
    final pct = double.tryParse(row['NAVCHGRT']?.toString() ?? '');
    final validPct = pct != null && pct.isFinite && pct > -100;
    final prev = validPct ? nav / (1 + pct / 100) : null;
    return {
      'symbol': symbol,
      'source': 'eastmoney',
      'name': row['SHORTNAME']?.toString() ?? '',
      'price': nav,
      'currency': 'CNY',
      'prevClose': prev,
      'change': prev == null ? null : nav - prev,
      'changePct': (pct != null && pct.isFinite) ? pct / 100 : null,
      'quoteDate': _parseQuoteDate(row['PDATE']?.toString() ?? ''),
      'fetchedAt': nowIso,
      'ok': true,
    };
  }

  static Map<String, dynamic> _failureQuote(
    String symbol,
    String source,
    String error,
  ) =>
      {
        'symbol': symbol,
        'source': source,
        'ok': false,
        'error': error,
      };

  static String _quoteCacheKey(String source, String symbol) =>
      '$source:${(source == 'sge' || source == 'forex') ? symbol.toUpperCase() : symbol}';

  static bool _isDateKey(String s) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s);

  static String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String? _parseQuoteDate(String raw) {
    final m = RegExp(r'(\d{4})[-/](\d{2})[-/](\d{2})').firstMatch(raw);
    if (m != null) return '${m.group(1)}-${m.group(2)}-${m.group(3)}';
    final compact = RegExp(r'^(\d{4})(\d{2})(\d{2})').firstMatch(raw);
    if (compact != null) {
      return '${compact.group(1)}-${compact.group(2)}-${compact.group(3)}';
    }
    return null;
  }

  static double? _onOrBefore(
    List<String> sortedKeys,
    Map<String, double> map,
    String target,
  ) {
    double? best;
    for (final k in sortedKeys) {
      if (k.compareTo(target) > 0) break;
      best = map[k];
    }
    return best;
  }

  static Future<({int statusCode, List<int> bodyBytes})> _defaultHttpGet(
    Uri uri, {
    Map<String, String>? headers,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
      headers?.forEach((k, v) => req.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final bytes = await resp.fold<List<int>>(
        <int>[],
        (buf, chunk) => buf..addAll(chunk),
      ).timeout(const Duration(seconds: 12));
      return (statusCode: resp.statusCode, bodyBytes: bytes);
    } finally {
      client.close(force: true);
    }
  }

  static Response _json(Object body) => Response.ok(
        jsonEncode(body),
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
}
