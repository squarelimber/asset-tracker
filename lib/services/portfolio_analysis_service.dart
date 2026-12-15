import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/providers.dart';
import '../core/analysis_keys.dart';
import '../domain/portfolio_analysis.dart';
import '../domain/target_allocation.dart';
import '../domain/investment_report.dart';
import '../core/history_sync.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import '../core/enums.dart';
import '../core/symbols.dart';
import '../domain/external_sale_gains.dart';
import '../domain/transaction_identity.dart';
import '../sync/sync_service.dart';

typedef AnalysisConnection = ({String url, String token});

/// Loads the effective AI advisor server connection. Falls back to the
/// unified self-hosted sync server whenever [analysisServerUrlKey] is unset
/// or blank, without persisting an empty string that would lock out fallback.
Future<AnalysisConnection> loadAnalysisConnection(AssetDao dao) =>
    dao.transaction(() async {
      final rawUrl = await dao.getSetting(analysisServerUrlKey);
      final url = (rawUrl ?? '').trim();
      if (url.isEmpty) {
        final syncUrl = (await dao.getSetting(SyncSettingsKeys.serverUrl) ?? '')
            .trim();
        final syncToken = (await dao.getSetting(SyncSettingsKeys.token) ?? '')
            .trim();
        if (rawUrl == null && syncUrl.isNotEmpty) {
          await dao.setSetting(analysisServerUrlKey, syncUrl);
          await dao.setSetting(analysisServerTokenKey, syncToken);
        }
        return (url: syncUrl, token: syncToken);
      }
      return (
        url: url,
        token: (await dao.getSetting(analysisServerTokenKey) ?? '').trim(),
      );
    });

String? validateAnalysisConnection(AnalysisConnection connection) {
  final uri = Uri.tryParse(connection.url.trim());
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return '请填写完整的 AI 服务器地址，例如 http://192.168.1.100:8787';
  }
  if (connection.token.trim().isEmpty) return '请填写服务器访问令牌';
  return null;
}

Uri analysisApiUri(String base, [String suffix = '']) {
  final uri = Uri.parse(base.trim());
  return uri.replace(
    path:
        '${uri.path.replaceFirst(RegExp(r'/$'), '')}/api/portfolio-analysis$suffix',
  );
}

final analysisConnectionCheckProvider = Provider(
  (ref) => checkAnalysisConnection,
);

Future<AnalysisJson> checkAnalysisConnection(
  AnalysisConnection connection, {
  http.Client? client,
}) async {
  final validation = validateAnalysisConnection(connection);
  if (validation != null) throw AnalysisFailure(validation);
  final transport = client ?? http.Client();
  try {
    final response = await transport
        .get(
          analysisApiUri(connection.url, '/status'),
          headers: {'Authorization': 'Bearer ${connection.token.trim()}'},
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw analysisResponseFailure(
        response.statusCode,
        utf8.decode(response.bodyBytes),
      );
    }
    final status = jsonDecode(utf8.decode(response.bodyBytes));
    if (status is! AnalysisJson ||
        status['service'] != 'asset-tracker-analysis' ||
        status['protocol'] != 1 ||
        status['configured'] is! bool ||
        status['endpointConfigured'] is! bool ||
        status['model'] is! String) {
      throw const AnalysisFailure('返回内容无法识别，请确认填写的是 Asset Tracker 服务地址。');
    }
    return status;
  } on TimeoutException {
    throw const AnalysisFailure('连接超时，请检查服务器地址与网络。');
  } finally {
    if (client == null) transport.close();
  }
}

final analysisPreviewProvider = FutureProvider.autoDispose
    .family<AnalysisSnapshot, int?>((ref, account) async {
      final holdings = ref.watch(holdingsProvider.future);
      final rates = ref.watch(cnyRatesProvider.future);
      final cache = ref.watch(priceCacheProvider.future);
      final targets = ref.watch(targetAllocationProvider.future);
      return AnalysisSnapshot.fromLedger(
        (await holdings)
            .where((h) => account == null || h.accountId == account)
            .toList(),
        await rates,
        await cache,
        await targets,
        DateTime.now(),
      );
    });

// A generation request reads one set of inputs. Browsing a saved report and
// changing form fields never subscribe to the historical calculation.
final prepareInvestmentSnapshotProvider = Provider((ref) {
  return (InvestmentQuery query) async {
    final dao = ref.read(daoProvider);
    final market = ref.read(marketServiceProvider);
    final ledger = await dao.transaction(() async {
      final holdings = await dao.getHoldings();
      final pending =
          await dao.getSetting(historySyncDirtyKey) == historyDirtySet ||
          await dao.getSetting(historyFullRebuildKey) == '1';
      final rawRiskFree = double.tryParse(
        await dao.getSetting('risk_free_rate_annual') ?? '',
      );
      final riskFree =
          rawRiskFree != null &&
              rawRiskFree.isFinite &&
              rawRiskFree >= -0.05 &&
              rawRiskFree <= 1
          ? rawRiskFree
          : 0.01;
      return (
        holdings: holdings,
        quotes: await dao.getCachedPrices(
          holdingQuoteCacheKeys(holdings).toSet().toList(),
        ),
        targets: parseTargetAllocation(
          await dao.getSetting(targetAllocationKey),
        ),
        history: await dao.getSnapshots(),
        transactions: await dao.getTransactions(),
        query: query,
        historyPending: pending,
        riskFree: riskFree,
        now: DateTime.now(),
      );
    });
    final rates = await market.loadCnyRates([
      for (final h in ledger.holdings)
        if (h.currency != 'CNY') h.currency,
    ]);
    return compute(_calculateInvestmentSnapshot, (
      ledger,
      rates,
    ), debugLabel: 'Investment report snapshot');
  };
});

typedef _ReportLedger = ({
  List<HoldingRow> holdings,
  Map<String, PriceCacheRow> quotes,
  Map<AssetCategory, double> targets,
  List<SnapshotRow> history,
  List<TransactionRow> transactions,
  InvestmentQuery query,
  bool historyPending,
  double riskFree,
  DateTime now,
});

AnalysisSnapshot _calculateInvestmentSnapshot(
  (_ReportLedger, Map<String, double>) request,
) {
  final (input, rates) = request;
  var history = input.history;
  if (input.transactions.any(isExternalSale)) {
    final ordered = history.where((row) => row.currency == 'CNY').toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    history = ExternalSaleGains(
      input.holdings,
      input.transactions,
      input.transactions.any((t) => isExternalSale(t) && t.currency != 'CNY')
          ? rates
          : const <String, double>{},
    ).fillLegacy(ordered);
  }
  return investmentSnapshot(
    holdings: input.holdings,
    rates: rates,
    quotes: input.quotes,
    targets: input.targets,
    history: history,
    transactions: input.transactions,
    query: input.query,
    historyPending: input.historyPending,
    riskFree: input.riskFree,
    now: input.now,
  );
}

final savedAnalysisProvider = StreamProvider.autoDispose<AnalysisReport?>(
  (ref) => ref
      .watch(daoProvider)
      .watchSetting(analysisReportKey)
      .map(AnalysisReport.read),
);

class AnalysisFailure implements Exception {
  const AnalysisFailure(this.message);
  final String message;
}

AnalysisFailure analysisResponseFailure(int status, String raw) {
  try {
    final data = jsonDecode(raw);
    if (data is Map &&
        data['error'] is String &&
        data['code'] is String &&
        data['requestId'] is String) {
      final error = data['error'] as String;
      final code = data['code'] as String;
      final id = data['requestId'] as String;
      if (error.length <= 300 &&
          RegExp(r'^[A-Z0-9_]+$').hasMatch(code) &&
          RegExp(r'^[a-f0-9]{16}$').hasMatch(id)) {
        return AnalysisFailure('$error\n错误码 $code · 请求编号 $id');
      }
    }
  } catch (_) {}
  return AnalysisFailure(switch (status) {
    401 || 403 => '服务器访问令牌无效，请检查「服务器与 AI」设置。',
    404 => '当前服务器缺少此功能，请升级服务端。',
    429 => '已有分析正在生成或服务限流，请稍后重试。',
    503 => '服务端尚未配置模型接口和模型名称。',
    _ => '分析服务返回 HTTP $status，请查看服务器日志。',
  });
}

Future<AnalysisReport> requestAnalysis(
  Uri endpoint,
  String token,
  AnalysisSnapshot snapshot,
  bool useTargets, {
  http.Client? client,
}) async {
  final payload = snapshot.payload(useTargets);
  final httpClient = client ?? http.Client();
  try {
    if (snapshot.reportContext.isNotEmpty) {
      final path = endpoint.path.replaceFirst(
        RegExp(r'/api/portfolio-analysis$'),
        '',
      );
      final status = await checkAnalysisConnection((
        url: endpoint.replace(path: path).toString(),
        token: token,
      ), client: httpClient);
      if (status['reportVersion'] != 2) {
        throw const AnalysisFailure('当前服务端尚未支持完整投资报告，请升级服务端后重试。');
      }
      if (status['configured'] != true) {
        throw const AnalysisFailure('请在服务端配置 AI 模型接口和模型名称后重试。');
      }
    }
    final result = await httpClient
        .post(
          endpoint,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${token.trim()}',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 90));
    if (result.statusCode != 200) {
      throw analysisResponseFailure(
        result.statusCode,
        utf8.decode(result.bodyBytes),
      );
    }
    final data = jsonDecode(utf8.decode(result.bodyBytes)) as AnalysisJson;
    if (snapshot.reportContext.isNotEmpty && data['sections'] is! List) {
      throw const AnalysisFailure('当前服务端返回简版分析，请升级服务端以生成完整投资报告。');
    }
    final report = AnalysisReport.read(
      jsonEncode({
        ...data,
        'version': snapshot.reportContext.isEmpty ? 1 : 2,
        if (snapshot.reportContext.isNotEmpty)
          'context': snapshot.reportContext,
        'fingerprint': snapshot.fingerprint,
        'metrics': payload['metrics'],
        'quoteDate': snapshot.quoteDate,
        'warnings': snapshot.warnings,
      }),
    );
    if (report == null) throw const AnalysisFailure('报告格式或引用无效，请重试。');
    return report;
  } on TimeoutException {
    throw const AnalysisFailure('生成超时，请稍后重试。');
  } finally {
    if (client == null) httpClient.close();
  }
}
