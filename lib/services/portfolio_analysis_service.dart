import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/providers.dart';
import '../core/analysis_keys.dart';
import '../domain/portfolio_analysis.dart';
import '../domain/target_allocation.dart';
import '../domain/investment_report.dart';
import '../core/history_sync.dart';
import '../data/asset_dao.dart';
import '../sync/sync_service.dart';

typedef AnalysisConnection = ({String url, String token});

/// Copy the connection used by v0.12.0 once. Future changes belong to AI.
Future<AnalysisConnection> loadAnalysisConnection(AssetDao dao) =>
    dao.transaction(() async {
      var url = await dao.getSetting(analysisServerUrlKey);
      if (url == null) {
        url = await dao.getSetting(SyncSettingsKeys.serverUrl) ?? '';
        await dao.setSetting(analysisServerUrlKey, url);
        await dao.setSetting(
          analysisServerTokenKey,
          await dao.getSetting(SyncSettingsKeys.token) ?? '',
        );
      }
      return (
        url: url,
        token: await dao.getSetting(analysisServerTokenKey) ?? '',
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
      throw AnalysisFailure(switch (response.statusCode) {
        401 || 403 => '访问令牌被拒绝，请核对服务器访问令牌。',
        404 => '当前服务器缺少 AI 状态接口，请升级服务端后重新检查。',
        _ => '服务器返回异常，请检查服务运行状态。',
      });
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

final analysisSnapshotProvider = FutureProvider.autoDispose<AnalysisSnapshot>((
  ref,
) async {
  final holdings = ref.watch(holdingsProvider.future);
  final rates = ref.watch(cnyRatesProvider.future);
  final cache = ref.watch(priceCacheProvider.future);
  final targets = ref.watch(targetAllocationProvider.future);
  return AnalysisSnapshot.fromLedger(
    await holdings,
    await rates,
    await cache,
    await targets,
    DateTime.now(),
  );
});

final investmentSnapshotProvider = FutureProvider.autoDispose
    .family<AnalysisSnapshot, InvestmentQuery>((ref, query) async {
      final holdings = ref.watch(holdingsProvider.future);
      final rates = ref.watch(cnyRatesProvider.future);
      final cache = ref.watch(priceCacheProvider.future);
      final targets = ref.watch(targetAllocationProvider.future);
      final history = ref.watch(snapshotsProvider.future);
      final transactions = ref.watch(transactionsProvider.future);
      final dao = ref.watch(daoProvider);
      final dirty = ref.watch(historyDirtyFlagProvider);
      final rebuild = ref.watch(historyFullRebuildFlagProvider);
      final pending =
          dirty.isLoading ||
          dirty.hasError ||
          rebuild.isLoading ||
          rebuild.hasError ||
          dirty.valueOrNull == historyDirtySet ||
          rebuild.valueOrNull == '1';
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
      return investmentSnapshot(
        holdings: await holdings,
        rates: await rates,
        quotes: await cache,
        targets: await targets,
        history: await history,
        transactions: await transactions,
        query: query,
        historyPending: pending,
        riskFree: riskFree,
        now: DateTime.now(),
      );
    });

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
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 90));
    if (result.statusCode != 200) {
      throw AnalysisFailure(switch (result.statusCode) {
        401 || 403 => '服务器拒绝访问，请核对访问令牌。',
        404 => '服务器没有组合分析接口，请更新服务端。',
        503 => '请在服务端配置 AI 模型地址和模型名。',
        429 => '服务繁忙，请稍后再试。',
        _ => '报告生成失败，请检查模型服务后重试。',
      });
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
