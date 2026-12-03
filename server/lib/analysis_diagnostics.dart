import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

class AnalysisProblem implements Exception {
  const AnalysisProblem(this.code, this.message,
      {this.status = 502, this.upstreamStatus, this.providerCode});
  final String code;
  final String message;
  final int status;
  final int? upstreamStatus;
  final String? providerCode;
}

AnalysisProblem upstreamProblem(int status, String raw) {
  String? code;
  try {
    final data = jsonDecode(raw);
    final value = data['error']?['code'] ?? data['error']?['type'];
    if (value is String &&
        RegExp(r'^[A-Za-z0-9_.-]{1,70}$').hasMatch(value) &&
        !value.toLowerCase().startsWith('sk-')) code = value;
  } catch (_) {}
  return AnalysisProblem(
      'MODEL_HTTP_$status',
      switch (status) {
        401 || 403 => '模型服务拒绝认证，请检查服务端 ASSET_AI_KEY 和模型访问权限。',
        402 => '模型账户余额不足，请在模型供应商后台检查余额。',
        404 => '模型接口或模型名称不存在，请检查 ASSET_AI_ENDPOINT 和 ASSET_AI_MODEL。',
        429 => '模型服务限流，请稍后重试并检查账户额度。',
        400 || 422 => '模型服务拒绝请求参数，请检查模型名称、上下文限制和接口兼容性。',
        _ => '模型服务暂不可用，请检查供应商状态后重试。',
      },
      upstreamStatus: status,
      providerCode: code);
}

AnalysisProblem describeAnalysisError(Object error, String stage) {
  if (error is AnalysisProblem) return error;
  if (error is TimeoutException)
    return const AnalysisProblem('MODEL_TIMEOUT', '模型响应超时，可重试或选择响应更快的模型。',
        status: 504);
  if (error is SocketException ||
      error is HandshakeException ||
      error is HttpException) {
    return const AnalysisProblem(
        'MODEL_CONNECTION', '无法连接模型服务，请检查服务器网络、DNS 和 TLS。');
  }
  if (stage == 'request_validation')
    return const AnalysisProblem('INVALID_REQUEST', '分析请求格式无效，请更新 APP 后重试。',
        status: 400);
  return AnalysisProblem(
      'MODEL_RESPONSE_INVALID', '模型返回内容无法解析，请核对接口是否支持 Chat Completions。');
}

class AnalysisTrace {
  AnalysisTrace({void Function(String)? logger})
      : log = logger ?? ((line) => stdout.writeln(line));
  final void Function(String) log;
  final String id = List.generate(8,
          (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'))
      .join();
  final Stopwatch clock = Stopwatch()..start();
  String stage = 'request';
  void event(String event, {Map<String, Object?> fields = const {}}) =>
      log(jsonEncode({
        'time': DateTime.now().toUtc().toIso8601String(),
        'service': 'portfolio-analysis',
        'requestId': id,
        'event': event,
        'stage': stage,
        'elapsedMs': clock.elapsedMilliseconds,
        ...fields,
      }));
  void enter(String next) {
    stage = next;
    event('stage');
  }

  Map<String, dynamic> failure(Object error, {StackTrace? stack}) {
    final p = describeAnalysisError(error, stage);
    event('failed', fields: {
      'code': p.code,
      'status': p.status,
      if (p.upstreamStatus != null) 'upstreamStatus': p.upstreamStatus,
      if (p.providerCode != null) 'providerCode': p.providerCode,
      'errorType': error.runtimeType.toString(),
      if (stack != null)
        'stack': stack.toString().split('\n').take(8).join('\n')
    });
    return {
      'error': p.message,
      'code': p.code,
      'stage': stage,
      'requestId': id
    };
  }
}
