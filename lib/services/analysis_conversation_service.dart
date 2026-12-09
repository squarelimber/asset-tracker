import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/providers.dart';
import '../core/analysis_keys.dart';
import '../domain/portfolio_analysis.dart';
import 'portfolio_analysis_service.dart';

class AnalysisConversation {
  AnalysisConversation(this.data);
  final AnalysisJson data;
  List<AnalysisJson> get messages =>
      (data['messages'] as List).cast<AnalysisJson>();
  static AnalysisConversation? read(String? raw) {
    try {
      if (raw == null) return null;
      final m = jsonDecode(raw) as AnalysisJson;
      if (m['version'] != 1 ||
          m['fingerprint'] is! String ||
          m['snapshot'] is! AnalysisJson ||
          m['snapshot']['metrics'] is! List ||
          !(m['snapshot']['metrics'] as List).every(
            (r) => r is AnalysisJson && r['id'] is String && r['weight'] is num,
          ) ||
          m['messages'] is! List ||
          m['messages'].length > 40 ||
          m['messages'].length.isOdd ||
          m['newsContext'] is! AnalysisJson ||
          m['newsContext']['news'] is! List ||
          m['newsContext']['news'].length > 3 ||
          DateTime.tryParse(m['newsContext']['newsAt']?.toString() ?? '') ==
              null ||
          m['warnings'] is! List ||
          !m['warnings'].every((s) => s is String) ||
          DateTime.tryParse(m['createdAt']) == null) {
        return null;
      }
      final report = m['snapshot']['report'];
      if (report != null &&
          (report is! AnalysisJson ||
              report['facts'] is! List ||
              !(report['facts'] as List).every(
                (f) =>
                    f is AnalysisJson &&
                    f['id'] is String &&
                    f['label'] is String,
              ))) {
        return null;
      }
      for (var i = 0; i < m['messages'].length; i++) {
        final row = m['messages'][i];
        if (row is! AnalysisJson ||
            row['role'] != (i.isEven ? 'user' : 'assistant') ||
            row['content'] is! String ||
            row['content'].length > 24000) {
          return null;
        }
      }
      for (final n in m['newsContext']['news']) {
        if (n is! AnalysisJson ||
            [
              'id',
              'title',
              'source',
              'published',
              'url',
              'relation',
            ].any((k) => n[k] is! String) ||
            Uri.tryParse(n['url'])?.scheme != 'https') {
          return null;
        }
      }
      return AnalysisConversation(m);
    } catch (_) {
      return null;
    }
  }

  String exportText() => [
    '投资分析对话',
    '分析快照 · ${data['createdAt']}',
    '资讯检查时间 · ${data['newsContext']['newsAt']}',
    for (final w in data['warnings']) '数据提示 · $w',
    '【分析依据】',
    for (final m in data['snapshot']['metrics'])
      '${m['id']} · 占比 ${m['weight']}% ${m['target'] == null ? '' : ' · 目标 ${m['target']}%'}',
    for (final fact in data['snapshot']['report']?['facts'] ?? [])
      '[${fact['id']}] ${fact['label']} · ${fact['value']}',
    for (final message in messages)
      '\n【${message['role'] == 'user' ? '我的问题' : 'AI 回答'}】\n${message['content']}',
    '\n【资讯来源】',
    for (final n in data['newsContext']['news'])
      '${n['id']} · ${n['title']}\n${n['source']} · ${n['published']}\n${n['relation']}\n${n['url']}',
  ].join('\n');
}

final savedConversationProvider =
    StreamProvider.autoDispose<AnalysisConversation?>(
      (ref) => ref
          .watch(daoProvider)
          .watchSetting(analysisConversationKey)
          .map(AnalysisConversation.read),
    );

Stream<AnalysisJson> streamAnalysisConversation(
  AnalysisConnection connection,
  AnalysisJson snapshot,
  List<AnalysisJson> previous,
  String question,
  AnalysisJson? news, {
  required http.Client client,
}) async* {
  final error = validateAnalysisConnection(connection);
  if (error != null) throw AnalysisFailure(error);
  final status = await checkAnalysisConnection(connection, client: client);
  if (status['chatVersion'] != 1) {
    throw const AnalysisFailure('当前服务器尚未支持流式对话，请升级服务端。');
  }
  if (status['configured'] != true) {
    throw const AnalysisFailure('请先在服务端配置模型接口和模型名称。');
  }
  final history = [...previous];
  while (history.length > 20 ||
      history.fold<int>(0, (s, m) => s + (m['content'] as String).length) >
          35000) {
    history.removeRange(0, 2);
  }
  final request = http.Request('POST', analysisApiUri(connection.url, '/chat'))
    ..headers.addAll({
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${connection.token.trim()}',
    })
    ..body = jsonEncode({
      ...snapshot,
      'messages': [
        ...history,
        {'role': 'user', 'content': question},
      ],
      if (history.isNotEmpty) 'newsContext': news,
    });
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) {
    final raw = await response.stream.bytesToString().timeout(
      const Duration(seconds: 15),
    );
    throw analysisResponseFailure(response.statusCode, raw);
  }
  if (!(response.headers['content-type'] ?? '').contains('text/event-stream')) {
    throw const AnalysisFailure('服务器未返回对话流，请检查代理配置及服务端版本。');
  }
  var data = <String>[];
  var complete = false;
  var answerLength = 0;
  await for (final line
      in response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(const Duration(seconds: 90))) {
    if (line.startsWith('data:')) {
      data.add(line.substring(5).trimLeft());
      if (data.fold<int>(0, (sum, part) => sum + part.length) > 512 * 1024) {
        throw const AnalysisFailure('对话事件过大，请检查分析服务。');
      }
      continue;
    }
    if (line.isNotEmpty || data.isEmpty) continue;
    final raw = data.join('\n');
    data = [];
    final event = jsonDecode(raw);
    if (event is! AnalysisJson || event['type'] is! String) {
      throw const AnalysisFailure('对话流格式错误，请检查服务器日志。');
    }
    if (event['type'] == 'error') {
      throw analysisResponseFailure(502, jsonEncode(event));
    }
    if ((event['type'] == 'delta' || event['type'] == 'phase') &&
        event['text'] is! String) {
      throw const AnalysisFailure('对话流缺少正文，请检查服务器日志。');
    }
    if (event['type'] == 'context') {
      final news = event['news'];
      final newsAt = event['newsAt'];
      final newsStatus = event['newsStatus'];
      final validNews = news is List &&
          news.every(
            (n) =>
                n is Map &&
                n['id'] is String &&
                n['title'] is String &&
                n['source'] is String &&
                n['url'] is String,
          );
      if (!validNews || newsAt is! String || (newsStatus != null && newsStatus is! String)) {
        throw const AnalysisFailure('对话流缺少资讯上下文，请更新服务端。');
      }
      if (newsStatus == null) event['newsStatus'] = '';
    }
    if (event['type'] == 'delta') {
      answerLength += (event['text'] as String).length;
      if (answerLength > 24000) {
        throw const AnalysisFailure('回答超过接收限制，请缩小问题范围。');
      }
    }
    if (event['type'] == 'done') complete = true;
    yield event;
  }
  if (!complete) throw const AnalysisFailure('对话连接已中断，回答尚未完成，可以重试本条问题。');
}
