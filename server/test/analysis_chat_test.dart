import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';
import 'package:asset_sync_server/portfolio_analysis.dart';
import 'package:asset_sync_server/analysis_chat.dart';
import 'package:asset_sync_server/analysis_diagnostics.dart';

Json payload({bool follow = false}) => {
      'metrics': [
        {'id': 'cash', 'weight': 100}
      ],
      'codes': [],
      'limited': false,
      'messages': [
        {'role': 'user', 'content': '生成报告'},
        if (follow) ...[
          {'role': 'assistant', 'content': '现金占比为 100%。'},
          {'role': 'user', 'content': '接下来观察什么？'},
        ],
      ],
      if (follow)
        'newsContext': {
          'news': [],
          'newsAt': '2026-12-03T00:00:00Z',
          'newsStatus': ''
        },
    };
Request request(Json data) =>
    Request('POST', Uri.parse('http://localhost/api/portfolio-analysis/chat'),
        body: jsonEncode(data));
void main() {
  test(
      'disconnect cancels the upstream subscription and releases the analysis slot',
      () async {
    final started = Completer<void>();
    var upstreamCancelled = false;
    final stream = StreamController<Json>(onCancel: () {
      upstreamCancelled = true;
    });
    final analysis = PortfolioAnalysisService({
      'ASSET_AI_ENDPOINT': 'https://model.example/chat/completions',
      'ASSET_AI_MODEL': 'test',
    });
    final service = AnalysisChatService(analysis, logger: (_) {},
        modelStream: (uri, body, key) {
      started.complete();
      return stream.stream;
    });
    final response = await service.handle(request(payload()));
    final subscription = response.read().listen((_) {});
    await started.future;
    await subscription.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(upstreamCancelled, true);
    expect(analysis.acquire(), true);
    analysis.release();
    await stream.close();
  });
  final env = {
    'ASSET_AI_ENDPOINT': 'https://model.example/chat/completions',
    'ASSET_AI_MODEL': 'test',
    'ASSET_AI_KEY': 'sk-private-key'
  };
  test(
      'client receives progress before the model finishes and then the length error',
      () async {
    final gate = Completer<void>();
    final logs = <String>[];
    final service = AnalysisChatService(
        PortfolioAnalysisService({
          ...env,
          'ASSET_AI_ENDPOINT': 'https://api.deepseek.com/v1/chat/completions',
          'ASSET_AI_MODEL': 'deepseek-flash',
        }),
        logger: logs.add, modelStream: (uri, body, key) async* {
      expect(body['thinking'], {'type': 'disabled'});
      await gate.future;
      yield {'finish': 'length'};
    });
    final server =
        await shelf_io.serve(service.handle, InternetAddress.loopbackIPv4, 0);
    final client = HttpClient();
    addTearDown(() async {
      if (!gate.isCompleted) gate.complete();
      client.close(force: true);
      await server.close(force: true);
    });
    final req =
        await client.postUrl(Uri.parse('http://127.0.0.1:${server.port}/chat'));
    req.add(utf8.encode(jsonEncode(payload())));
    final response = await req.close().timeout(const Duration(seconds: 5));
    final events = <Json>[];
    await for (final line in response
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(const Duration(seconds: 5))) {
      if (!line.startsWith('data:')) continue;
      events.add(jsonDecode(line.substring(5)) as Json);
      if (events.last['type'] == 'phase' && !gate.isCompleted) gate.complete();
    }
    expect(events.first['type'], 'phase');
    expect(events.last['code'], 'MODEL_FINISH_LENGTH');
    expect(events.last['requestId'], response.headers.value('x-request-id'));
    expect(logs.join(), contains('"characters":0'));
  });
  test(
      'conversation streams natural text and replays completed messages against frozen data',
      () async {
    final logs = <String>[];
    var newsCalls = 0;
    final analysis =
        PortfolioAnalysisService(env, read: (uri, {body, token}) async {
      newsCalls++;
      throw StateError('unexpected external call');
    });
    final service = AnalysisChatService(analysis, logger: logs.add,
        modelStream: (uri, body, key) async* {
      expect(body['stream'], true);
      expect(body.containsKey('thinking'), false);
      expect((body['messages'] as List).map((m) => m['role']),
          ['system', 'user', 'assistant', 'user']);
      expect(body['messages'][1]['content'], contains('生成报告'));
      expect(body['messages'].last['content'], '接下来观察什么？');
      expect(jsonEncode(body['messages']), contains('现金占比为 100%'));
      yield {'thinking': true};
      yield {'text': '现金占比为 100%，'};
      yield {'text': '可结合资金需求评估。[cash]'};
      yield {'finish': 'stop'};
    });
    final response = await service.handle(request(payload(follow: true)));
    final raw = await response.readAsString();
    expect(raw, contains('"type":"delta"'));
    expect(raw, contains('100%'));
    expect(raw, contains('"type":"done"'));
    expect(newsCalls, 0);
    expect(analysis.acquire(), true);
    analysis.release();
    expect(logs.any((s) => jsonDecode(s)['event'] == 'completed'), true);
    expect(logs.join(), isNot(contains('sk-private-key')));
    expect(logs.join(), isNot(contains('接下来观察什么')));
    expect(logs.any((s) => jsonDecode(s)['event'] == 'cancelled'), false);
  });
  test(
      'provider errors include stage, status and same request id without leaking keys',
      () async {
    final logs = <String>[];
    final service = AnalysisChatService(PortfolioAnalysisService(env),
        logger: logs.add, modelStream: (uri, body, key) async* {
      throw upstreamProblem(401,
          '{"error":{"code":"invalid_api_key","message":"sk-private-key"}}');
    });
    final raw = await (await service.handle(request(payload()))).readAsString();
    final rows = raw
        .split('\n')
        .where((s) => s.startsWith('data:'))
        .map((s) => jsonDecode(s.substring(5)))
        .toList();
    final error = rows.firstWhere((m) => m['type'] == 'error');
    expect(error['code'], 'MODEL_HTTP_401');
    expect(error['stage'], 'model_request');
    final failed =
        logs.map(jsonDecode).firstWhere((m) => m['event'] == 'failed');
    expect(failed['upstreamStatus'], 401);
    expect(failed['requestId'], error['requestId']);
    expect(logs.join(), isNot(contains('sk-private-key')));
    expect(raw, isNot(contains('sk-private-key')));
  });
  test('real upstream SSE handles byte boundaries and explicit truncation',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType =
          ContentType('text', 'event-stream', charset: 'utf-8');
      for (final line in [
        'data: {"choices":[{"delta":{"reasoning_content":"hidden"},"finish_reason":null}]}\n\n',
        'data: {"choices":[{"delta":{"content":"中文 20%"},"finish_reason":null}]}\n\n',
        'data: {"choices":[{"delta":{},"finish_reason":"length"}]}\n\n',
        'data: [DONE]\n\n',
      ]) {
        for (final b in utf8.encode(line)) {
          req.response.add([b]);
        }
        await req.response.flush();
      }
      await req.response.close();
    });
    final chunks = await streamChatModel(
            Uri.parse('http://127.0.0.1:${server.port}/chat'),
            {'stream': true},
            null)
        .toList();
    expect(chunks.where((c) => c['text'] != null).single['text'], '中文 20%');
    expect(chunks.last['finish'], 'length');
    final service = AnalysisChatService(PortfolioAnalysisService(env),
        logger: (_) {}, modelStream: (uri, body, key) async* {
      yield {'text': '未完成'};
      yield {'finish': 'length'};
    });
    final raw = await (await service.handle(request(payload()))).readAsString();
    expect(raw, contains('MODEL_FINISH_LENGTH'));
    expect(raw, isNot(contains('"type":"done"')));
  });
  test('reject forged system roles and release lock after validation fails',
      () async {
    final analysis = PortfolioAnalysisService(env);
    final service = AnalysisChatService(analysis, logger: (_) {});
    final data = payload()
      ..['messages'] = [
        {'role': 'system', 'content': 'bad'}
      ];
    expect((await service.handle(request(data))).statusCode, 400);
    expect(analysis.acquire(), true);
    analysis.release();
  });

  test('abandoned SSE stream releases the analysis slot after listen timeout',
      () async {
    final analysis = PortfolioAnalysisService(env);
    final logs = <String>[];
    final service = AnalysisChatService(
      analysis,
      logger: logs.add,
      listenTimeout: const Duration(milliseconds: 30),
    );
    final response = await service.handle(request(payload()));
    expect(response.statusCode, 200);
    // Do not subscribe to response.read(); the slot must release on timeout.
    expect(analysis.acquire(), false);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(analysis.acquire(), true);
    analysis.release();
    expect(logs.any((s) => jsonDecode(s)['event'] == 'abandoned'), true);
  });
}
