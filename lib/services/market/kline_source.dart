import 'dart:convert';

import 'package:http/http.dart' as http;

import 'market_data_source.dart';

enum KlinePeriod { day, week, month }

typedef MarketIntraday = ({
  String date,
  double? previousClose,
  List<({int minute, double value})> points,
});

bool supportsMarketIntraday(String symbol) =>
    RegExp(r'^(?:(?:sh|sz|bj)\d{6}|hk\d{5})$').hasMatch(symbol);

/// Eastmoney secids for global commodities/gold that Tencent K-line does not serve.
const Map<String, String> _eastmoneyGlobalSecIds = {
  'hf_XAU': '122.XAU',
  'hf_GC': '101.GC00Y',
  'hf_CL': '102.CL00Y',
};

/// Sina global quote codes mapped to Tencent K-line symbols (US/HK indices & FX).
const Map<String, String> _tencentGlobalAliases = {
  'gb_ixic': 'us.IXIC',
  r'gb_$dji': 'us.DJI',
  'gb_inx': 'us.INX',
  'rt_hkHSI': 'hkHSI',
  'rt_hkHSTECH': 'hkHSTECH',
  'fx_susdcny': 'whUSDCNY',
  'fx_seurcny': 'whEURCNY',
  'fx_shkdcny': 'whHKDCNY',
  'fx_sgbpcny': 'whGBPCNY',
  'fx_sjpycny': 'whJPYCNY',
  'fx_saudcny': 'whAUDCNY',
  'fx_scadcny': 'whCADCNY',
  'fx_schfcny': 'whCHFCNY',
};

bool supportsKlineSymbol(String symbol) {
  if (_eastmoneyGlobalSecIds.containsKey(symbol) ||
      _tencentGlobalAliases.containsKey(symbol)) {
    return true;
  }
  final lower = symbol.toLowerCase();
  return const {'sh000001', 'sz399001', 'sz399006'}.contains(lower) ||
      supportsMarketIntraday(lower) ||
      lower.startsWith('us') ||
      symbol.startsWith('wh');
}

bool isFxKlineSymbol(String symbol) =>
    symbol.startsWith('fx_') || symbol.startsWith('wh');

String klineSourceLabel(String symbol) =>
    _eastmoneyGlobalSecIds.containsKey(symbol) ? '东方财富行情' : '腾讯行情';

class CandleBar {
  const CandleBar({
    required this.date,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
  });

  final DateTime date;
  final double open;
  final double high;
  final double low;
  final double close;
  final double volume;
}

/// Tencent OHLCV history. The proxy endpoint supports browser CORS.
class KlineSource {
  KlineSource({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;

  void close() {
    if (_ownsClient) _client.close();
  }

  static const _endpoints = [
    'https://proxy.finance.qq.com/ifzqgtimg/appstock/app/newfqkline/get',
    'https://ifzq.gtimg.cn/appstock/app/fqkline/get',
    'https://web.ifzq.gtimg.cn/appstock/app/fqkline/get',
  ];

  /// Tencent's latest dated minute series for mainland and HK securities.
  Future<MarketIntraday?> fetchIntraday(String symbol) async {
    final norm = symbol.trim().toLowerCase();
    if (!supportsMarketIntraday(norm)) return null;
    final lastMinute = norm.startsWith('hk') ? 960 : 900;
    for (final endpoint in const [
      'https://proxy.finance.qq.com/ifzqgtimg/appstock/app/minute/query',
      'https://web.ifzq.gtimg.cn/appstock/app/minute/query',
    ]) {
      try {
        final response = await _client
            .get(Uri.parse(endpoint).replace(queryParameters: {'code': norm}))
            .timeout(marketHttpTimeout);
        if (response.statusCode != 200) continue;
        final root = jsonDecode(utf8.decode(response.bodyBytes));
        if (root is! Map || root['code'] != 0 || root['data'] is! Map) continue;
        final security = (root['data'] as Map)[norm];
        if (security is! Map || security['data'] is! Map) continue;
        final minuteData = security['data'] as Map;
        final rawDate = minuteData['date'];
        final records = minuteData['data'];
        if (rawDate is! String ||
            !RegExp(r'^\d{8}$').hasMatch(rawDate) ||
            records is! List) {
          continue;
        }
        final date =
            '${rawDate.substring(0, 4)}-${rawDate.substring(4, 6)}-${rawDate.substring(6)}';
        if (DateTime.tryParse(date)?.toIso8601String().split('T').first !=
            date) {
          continue;
        }
        final prices = <int, double>{};
        for (final row in records) {
          if (row is! String) continue;
          final fields = row.trim().split(RegExp(r'\s+'));
          if (fields.length < 2 || !RegExp(r'^\d{4}$').hasMatch(fields.first)) {
            continue;
          }
          final time = fields.first;
          final minute = int.parse(time.substring(2));
          final minuteOfDay = int.parse(time.substring(0, 2)) * 60 + minute;
          final price = double.tryParse(fields[1]);
          if (minute >= 60 ||
              minuteOfDay < 570 ||
              minuteOfDay > lastMinute ||
              price == null ||
              !price.isFinite ||
              price <= 0) {
            continue;
          }
          prices[minuteOfDay] = price;
        }
        if (prices.isEmpty) continue;
        final quotes = security['qt'];
        final quote = quotes is Map ? quotes[norm] : null;
        // The embedded Tencent quote uses the same field order as qt.gtimg.cn.
        final previousClose = quote is List && quote.length > 4
            ? double.tryParse(quote[4].toString())
            : null;
        final minutes = prices.keys.toList()..sort();
        return (
          date: date,
          previousClose:
              previousClose != null &&
                  previousClose.isFinite &&
                  previousClose > 0
              ? previousClose
              : null,
          points: [for (final m in minutes) (minute: m, value: prices[m]!)],
        );
      } catch (_) {
        // Try the alternate host after a failed or malformed response.
      }
    }
    return null;
  }

  /// Fetch adjusted prices by default. Raw prices use the provider's `bfq`
  /// mode so recorded, unadjusted transaction prices can be charted directly.
  Future<List<CandleBar>> fetch(
    String symbol,
    KlinePeriod period, {
    bool adjusted = true,
  }) async {
    final trimmed = symbol.trim();
    final eastmoneySecId =
        _eastmoneyGlobalSecIds[trimmed] ??
        _eastmoneyGlobalSecIds.entries
            .where((e) => e.key.toLowerCase() == trimmed.toLowerCase())
            .firstOrNull
            ?.value;
    if (eastmoneySecId != null) {
      return _fetchEastmoney(eastmoneySecId, period);
    }
    final resolvedSymbol = await _resolveHistorySymbol(trimmed);
    if (resolvedSymbol == null) return const [];
    final periodName = period.name;
    final useAdjusted = adjusted && !resolvedSymbol.startsWith('wh');
    for (final endpoint in _endpoints) {
      try {
        final uri = Uri.parse(endpoint).replace(
          queryParameters: {
            'param':
                '$resolvedSymbol,$periodName,,,300,${useAdjusted ? 'qfq' : 'bfq'}',
          },
        );
        final response = await _client.get(uri).timeout(marketHttpTimeout);
        if (response.statusCode != 200) continue;
        final body = jsonDecode(utf8.decode(response.bodyBytes));
        if (body is! Map || body['code'] != 0 || body['data'] is! Map) continue;
        final data = (body['data'] as Map)[resolvedSymbol];
        if (data is! Map) continue;
        final rows = useAdjusted
            ? data['qfq$periodName'] ?? data[periodName]
            : data[periodName];
        if (rows is! List) continue;
        final barsByDate = <DateTime, CandleBar>{};
        for (final row in rows) {
          if (row is! List || row.length < 6) continue;
          final bar = _parseCandleFields(
            row[0].toString(),
            row[1].toString(),
            row[2].toString(),
            row[3].toString(),
            row[4].toString(),
            row[5].toString(),
          );
          if (bar != null) barsByDate[bar.date] = bar;
        }
        if (barsByDate.isNotEmpty) {
          final bars = barsByDate.values.toList()
            ..sort((a, b) => a.date.compareTo(b.date));
          return bars;
        }
      } catch (_) {
        // Continue to the next endpoint on transport or malformed data.
      }
    }
    return const [];
  }

  Future<List<CandleBar>> _fetchEastmoney(
    String secId,
    KlinePeriod period,
  ) async {
    final klt = switch (period) {
      KlinePeriod.day => '101',
      KlinePeriod.week => '102',
      KlinePeriod.month => '103',
    };
    try {
      final uri =
          Uri.https('push2his.eastmoney.com', '/api/qt/stock/kline/get', {
            'secid': secId,
            'fields1': 'f1,f2,f3,f4,f5,f6',
            'fields2': 'f51,f52,f53,f54,f55,f56',
            'klt': klt,
            'fqt': '0',
            'end': '20500101',
            'lmt': '300',
          });
      final response = await _client.get(uri).timeout(marketHttpTimeout);
      if (response.statusCode != 200) return const [];
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map || body['data'] is! Map) return const [];
      final klines = (body['data'] as Map)['klines'];
      if (klines is! List) return const [];
      final barsByDate = <DateTime, CandleBar>{};
      for (final row in klines) {
        if (row is! String) continue;
        final parts = row.split(',');
        if (parts.length < 6) continue;
        final bar = _parseCandleFields(
          parts[0],
          parts[1],
          parts[2],
          parts[3],
          parts[4],
          parts[5],
        );
        if (bar != null) barsByDate[bar.date] = bar;
      }
      if (barsByDate.isEmpty) return const [];
      return barsByDate.values.toList()
        ..sort((a, b) => a.date.compareTo(b.date));
    } catch (_) {
      return const [];
    }
  }

  CandleBar? _parseCandleFields(
    String rawDate,
    String rawOpen,
    String rawClose,
    String rawHigh,
    String rawLow,
    String rawVolume,
  ) {
    final date = DateTime.tryParse(rawDate);
    final open = double.tryParse(rawOpen);
    final close = double.tryParse(rawClose);
    final high = double.tryParse(rawHigh);
    final low = double.tryParse(rawLow);
    final volume = double.tryParse(rawVolume);
    if (date == null ||
        open == null ||
        !open.isFinite ||
        open <= 0 ||
        close == null ||
        !close.isFinite ||
        close <= 0 ||
        high == null ||
        !high.isFinite ||
        high <= 0 ||
        low == null ||
        !low.isFinite ||
        low <= 0 ||
        high < open ||
        high < close ||
        high < low ||
        low > open ||
        low > close ||
        volume == null ||
        !volume.isFinite ||
        volume < 0) {
      return null;
    }
    return CandleBar(
      date: date,
      open: open,
      high: high,
      low: low,
      close: close,
      volume: volume,
    );
  }

  /// Tencent's US historical endpoint needs an exchange suffix, even when
  /// its quote endpoint accepts a bare ticker. Resolve it from the provider's
  /// quote rather than guessing an exchange or displaying a partial series.
  Future<String?> _resolveHistorySymbol(String symbol) async {
    final alias =
        _tencentGlobalAliases[symbol] ??
        _tencentGlobalAliases.entries
            .where((e) => e.key.toLowerCase() == symbol.toLowerCase())
            .firstOrNull
            ?.value;
    if (alias != null) return alias;
    final lower = symbol.toLowerCase();
    if (!lower.startsWith('us')) {
      return supportsMarketIntraday(lower) ? lower : symbol;
    }
    final ticker = symbol.substring(2);
    if (ticker.startsWith('.') ||
        RegExp(
          r'\.(?:OQ|N|AM|PK|OB|PS)$',
          caseSensitive: false,
        ).hasMatch(ticker)) {
      return 'us${ticker.toUpperCase()}';
    }
    final querySymbol = 'us${ticker.toUpperCase()}';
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
      final prefix = '${ticker.toUpperCase()}.';
      if (!resolved.startsWith(prefix) ||
          !RegExp(r'^[A-Z0-9.\-]+$').hasMatch(resolved) ||
          resolved.length <= prefix.length) {
        return null;
      }
      return 'us$resolved';
    } catch (_) {
      return null;
    }
  }
}
