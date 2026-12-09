import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/enums.dart';
import '../../core/gold.dart';
import '../../core/symbols.dart';
import '../../domain/bse_code_mapping.dart';
import 'market_data_source.dart';

const _goldAliases = {'XAU', 'AU99.99', 'AU9999', 'GOLD'};

const _fxProductNames = <String, String>{
  'USD': '美元理财',
  'EUR': '欧元理财',
  'HKD': '港元理财',
  'GBP': '英镑理财',
  'AUD': '澳元理财',
  'CAD': '加元理财',
  'JPY': '日元理财',
  'CHF': '瑞郎理财',
};

const _cryptoNames = <String, String>{
  'bitcoin': '比特币 (BTC)',
  'btc': '比特币 (BTC)',
  'ethereum': '以太坊 (ETH)',
  'eth': '以太坊 (ETH)',
  'tether': '泰达币 (USDT)',
  'usdt': '泰达币 (USDT)',
  'usd-coin': 'USD Coin (USDC)',
  'usdc': 'USD Coin (USDC)',
  'solana': 'Solana (SOL)',
  'sol': 'Solana (SOL)',
  'binancecoin': '币安币 (BNB)',
  'bnb': '币安币 (BNB)',
  'ripple': '瑞波币 (XRP)',
  'xrp': '瑞波币 (XRP)',
  'dogecoin': '狗狗币 (DOGE)',
  'doge': '狗狗币 (DOGE)',
  'cardano': 'Cardano (ADA)',
  'ada': 'Cardano (ADA)',
  'tron': '波场 (TRX)',
  'trx': '波场 (TRX)',
  'litecoin': '莱特币 (LTC)',
  'ltc': '莱特币 (LTC)',
  'polkadot': 'Polkadot (DOT)',
  'dot': 'Polkadot (DOT)',
  'sui': 'Sui (SUI)',
  'avalanche-2': 'Avalanche (AVAX)',
  'avax': 'Avalanche (AVAX)',
  'chainlink': 'Chainlink (LINK)',
  'link': 'Chainlink (LINK)',
};

final _mainlandCode = RegExp(r'^(sh|sz|bj)?(\d{6})$', caseSensitive: false);
final _hkCode = RegExp(r'^(?:hk)?(\d{5})$', caseSensitive: false);
final _usCode = RegExp(
  r'^(?:us)?([A-Za-z][A-Za-z0-9.\-]{0,11})$',
  caseSensitive: false,
);
final _cryptoIdPattern = RegExp(r'^[a-z0-9][a-z0-9\-]{1,40}$');

/// Whether [input] looks like a complete product code for [type] that can be
/// resolved to a product name.
bool canRecognizeHoldingCode(AssetType type, String input) {
  final code = input.trim();
  if (code.isEmpty) return false;
  switch (type) {
    case AssetType.stock:
    case AssetType.etf:
      return _mainlandCode.hasMatch(code) ||
          _hkCode.hasMatch(code) ||
          _usCode.hasMatch(code);
    case AssetType.mutualFund:
    case AssetType.bond:
      return _mainlandCode.hasMatch(code);
    case AssetType.gold:
      return _goldAliases.contains(code.toUpperCase());
    case AssetType.bankWealth:
      return _fxProductNames.containsKey(code.toUpperCase());
    case AssetType.crypto:
      return _cryptoIdPattern.hasMatch(code.toLowerCase());
    default:
      return false;
  }
}

/// A security returned by the market search provider.
class SecuritySearchResult {
  const SecuritySearchResult({
    required this.symbol,
    required this.code,
    required this.name,
    required this.market,
    required this.type,
  });

  /// Provider symbol for the historical quote endpoint, including exchange.
  final String symbol;
  final String code;
  final String name;
  final String market;
  final String type;
}

class SecuritySearchException implements Exception {
  const SecuritySearchException();
}

/// Search Tencent's A-share, Hong Kong and US securities catalog.
/// Its JSON endpoint allows cross-origin requests in the web application.
class SecuritySearchSource {
  SecuritySearchSource({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  static final Uri _endpoint = Uri.parse(
    'https://proxy.finance.qq.com/ifzqgtimg/appstock/smartbox/search/get',
  );
  static final Uri _eastmoneyFundEndpoint = Uri.parse(
    'https://fundmobapi.eastmoney.com/FundMNewApi/FundMNFInfo',
  );
  static final Uri _coinGeckoSearchEndpoint = Uri.parse(
    'https://api.coingecko.com/api/v3/search',
  );

  void close() {
    if (_ownsClient) _client.close();
  }

  /// Look up the exact instrument name in the namespace selected on the form.
  Future<String?> holdingName(AssetType type, String input) async {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    if (type == AssetType.gold) {
      return _goldAliases.contains(trimmed.toUpperCase())
          ? goldQuoteName
          : null;
    }
    if (type == AssetType.bankWealth) {
      return _fxProductNames[trimmed.toUpperCase()];
    }
    if (type == AssetType.crypto) {
      final lower = trimmed.toLowerCase();
      final known = _cryptoNames[lower];
      if (known != null) return known;
      if (!_cryptoIdPattern.hasMatch(lower)) return null;
      return _fetchCoinGeckoName(lower);
    }

    final code = trimmed.toLowerCase();
    final mainlandMatch = _mainlandCode.firstMatch(code);
    if (type == AssetType.mutualFund || type == AssetType.etf) {
      if (mainlandMatch != null) {
        final digits = mainlandMatch[2]!;
        final traded = exchangeFundSymbol(digits);
        if (mainlandMatch[1] != null && code != traded) return null;
        try {
          final funds = await _search(digits, includeFunds: true);
          final exchangeName = traded == null
              ? null
              : funds
                  .where(
                    (r) =>
                        r.symbol == traded &&
                        (r.type == 'ETF' || r.type == '基金'),
                  )
                  .firstOrNull
                  ?.name;
          final smartboxName =
              exchangeName ??
              funds.where((r) => r.symbol == 'jj$digits').firstOrNull?.name;
          if (smartboxName != null) return smartboxName;
        } catch (_) {
          // Fall through to the Eastmoney fund API for off-exchange funds.
        }
        if (mainlandMatch[1] == null) {
          return _fetchEastmoneyFundName(digits);
        }
        return null;
      }
      if (type == AssetType.etf) {
        return _lookupHkOrUs(trimmed);
      }
      return null;
    }

    if (type == AssetType.bond) {
      if (mainlandMatch == null) return null;
      final prefix = mainlandMatch[1];
      final digits = mainlandMatch[2]!;
      try {
        final matches = await _search(
          digits,
          includeFunds: true,
          includeBonds: true,
        );
        final bondName = matches
            .where((r) {
              if (prefix != null) return r.symbol == '$prefix$digits';
              return r.type == '债券' && r.code == digits ||
                  r.symbol == 'jj$digits';
            })
            .firstOrNull
            ?.name;
        if (bondName != null) return bondName;
      } catch (_) {
        // Fall back to Eastmoney fund lookup for bond funds.
      }
      if (prefix == null) {
        return _fetchEastmoneyFundName(digits);
      }
      return null;
    }

    if (type != AssetType.stock) return null;
    if (mainlandMatch != null) {
      final digits = mainlandMatch[2]!;
      final symbol = stockSymbolForEntry(code);
      final matches = await _search(digits, includeFunds: true);
      return matches
          .where((result) => result.symbol == symbol)
          .firstOrNull
          ?.name;
    }
    return _lookupHkOrUs(trimmed);
  }

  Future<String?> _lookupHkOrUs(String trimmed) async {
    final hkMatch = _hkCode.firstMatch(trimmed);
    if (hkMatch != null) {
      final digits = hkMatch[1]!;
      final matches = await search(digits);
      return matches.where((r) => r.symbol == 'hk$digits').firstOrNull?.name;
    }
    final usMatch = _usCode.firstMatch(trimmed);
    if (usMatch != null) {
      final ticker = usMatch[1]!.toUpperCase();
      final matches = await search(ticker);
      final exact = 'us$ticker';
      final prefix = 'us$ticker.';
      return matches
          .where(
            (r) =>
                r.market == '美股' &&
                (r.symbol == exact || r.symbol.startsWith(prefix)),
          )
          .firstOrNull
          ?.name;
    }
    return null;
  }

  Future<String?> _fetchEastmoneyFundName(String digits) async {
    try {
      final uri = _eastmoneyFundEndpoint.replace(
        queryParameters: {
          'FCODES': digits,
          'deviceid': 'Wap',
          'plat': 'Wap',
          'product': 'EFund',
          'version': '2.0.0',
        },
      );
      final response = await _client.get(uri).timeout(marketHttpTimeout);
      if (response.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map<String, dynamic>) return null;
      final rows = body['Datas'];
      if (rows is! List) return null;
      for (final row in rows) {
        if (row is! Map) continue;
        if (row['FCODE']?.toString() == digits) {
          final name = row['SHORTNAME']?.toString().trim() ?? '';
          if (name.isNotEmpty) return name;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _fetchCoinGeckoName(String coinId) async {
    try {
      final uri = _coinGeckoSearchEndpoint.replace(
        queryParameters: {'query': coinId},
      );
      final response = await _client.get(uri).timeout(marketHttpTimeout);
      if (response.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map<String, dynamic>) return null;
      final coins = body['coins'];
      if (coins is! List) return null;
      for (final coin in coins) {
        if (coin is! Map) continue;
        if (coin['id']?.toString().toLowerCase() == coinId) {
          final name = coin['name']?.toString().trim() ?? '';
          final symbol = coin['symbol']?.toString().trim().toUpperCase() ?? '';
          if (name.isEmpty) return null;
          return symbol.isEmpty ? name : '$name ($symbol)';
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<List<SecuritySearchResult>> search(String query) => _search(query);

  Future<List<SecuritySearchResult>> _search(
    String query, {
    bool includeFunds = false,
    bool includeBonds = false,
  }) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return const [];
    try {
      final response = await _client
          .get(_endpoint.replace(queryParameters: {'q': keyword}))
          .timeout(marketHttpTimeout);
      if (response.statusCode != 200) throw const SecuritySearchException();
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map || body['code'] != 0 || body['data'] is! Map) {
        throw const SecuritySearchException();
      }
      final rows = (body['data'] as Map)['stock'];
      if (rows is! List) throw const SecuritySearchException();

      final results = <SecuritySearchResult>[];
      final seen = <String>{};
      for (final row in rows) {
        if (row is! List || row.length < 5) continue;
        final exchange = row[0].toString().toLowerCase();
        var code = row[1].toString().trim();
        final name = row[2]?.toString().trim() ?? '';
        final category = row[4].toString().toUpperCase();
        final isEtf =
            category.contains('ETF') ||
            (exchange == 'hk' && category == 'GP-FUND');
        final isFund = includeFunds && (exchange == 'jj' || category == 'LOF');
        final isBond = includeBonds && category.startsWith('ZQ');
        if (name.isEmpty ||
            (!category.startsWith('GP') && !isEtf && !isFund && !isBond) ||
            category.contains('REITS')) {
          continue;
        }
        final String market;
        final String symbol;
        // The provider may return retired codes whose quote history has ended.
        // Only the exchange's published mapping can establish the successor.
        if (exchange == 'bj' && !code.startsWith('92')) {
          final currentCode = bseLegacyCodeMapping[code];
          if (currentCode == null) continue;
          code = currentCode;
        }
        if (const {'sh', 'sz', 'bj'}.contains(exchange) &&
            RegExp(r'^\d{6}$').hasMatch(code)) {
          market = isBond ? '债券' : 'A股';
          symbol = '$exchange$code';
        } else if (isFund &&
            exchange == 'jj' &&
            RegExp(r'^\d{6}$').hasMatch(code)) {
          market = '基金';
          symbol = 'jj$code';
        } else if (exchange == 'hk' && RegExp(r'^\d{5}$').hasMatch(code)) {
          market = '港股';
          symbol = 'hk$code';
        } else if (exchange == 'us' &&
            RegExp(r'^[A-Za-z0-9][A-Za-z0-9.\-]*$').hasMatch(code)) {
          market = '美股';
          // The search provider's suffix identifies the exchange and must
          // be retained: usAAPL and usAAPL.OQ are distinct historical feeds.
          symbol = 'us${code.toUpperCase()}';
        } else {
          continue;
        }
        if (seen.add(symbol)) {
          results.add(
            SecuritySearchResult(
              symbol: symbol,
              code: code,
              name: name,
              market: market,
              type: isEtf
                  ? 'ETF'
                  : (isFund ? '基金' : (isBond ? '债券' : '股票')),
            ),
          );
        }
      }
      return results;
    } catch (_) {
      throw const SecuritySearchException();
    }
  }
}
