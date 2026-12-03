import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/providers.dart';
import '../core/analysis_keys.dart';
import '../domain/portfolio_analysis.dart';
import '../domain/target_allocation.dart';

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
    final report = AnalysisReport.read(
      jsonEncode({
        ...data,
        'version': 1,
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
