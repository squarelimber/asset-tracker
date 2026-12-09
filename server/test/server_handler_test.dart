import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:asset_sync_server/analysis_chat.dart';
import 'package:asset_sync_server/portfolio_analysis.dart';
import 'package:asset_sync_server/sync_store.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/server.dart' show buildServerHandler;

void main() {
  test('/health bypasses bearer auth while /api/sync stays protected',
      () async {
    final store = SyncStore(':memory:');
    addTearDown(store.close);
    final analysis = PortfolioAnalysisService({});
    final handler = buildServerHandler(
      store: store,
      analysis: analysis,
      chat: AnalysisChatService(analysis),
      token: 'secret-token',
    );

    final health = await handler(Request('GET', Uri.http('localhost', '/health')));
    expect(health.statusCode, 200);
    expect(await health.readAsString(), 'ok');

    final unauth = await handler(Request('GET', Uri.http('localhost', '/api/sync')));
    expect(unauth.statusCode, 401);

    final authed = await handler(Request(
      'GET',
      Uri.http('localhost', '/api/sync'),
      headers: {'authorization': 'Bearer secret-token'},
    ));
    expect(authed.statusCode, 200);
  });

  test('rate-limited 429 responses still carry CORS headers and /health cannot starve /api/sync',
      () async {
    final store = SyncStore(':memory:');
    addTearDown(store.close);
    final analysis = PortfolioAnalysisService({});
    final handler = buildServerHandler(
      store: store,
      analysis: analysis,
      chat: AnalysisChatService(analysis),
      token: 'secret-token',
      rateLimitMax: 1,
    );

    // Unauthenticated /api/sync spam returns 401 and must not consume API quota.
    final unauth1 = await handler(Request('GET', Uri.http('localhost', '/api/sync')));
    final unauth2 = await handler(Request('GET', Uri.http('localhost', '/api/sync')));
    expect(unauth1.statusCode, 401);
    expect(unauth2.statusCode, 401);

    // Exhausting /health quota must return 429 with CORS headers, yet leave /api/sync unaffected.
    final first = await handler(Request('GET', Uri.http('localhost', '/health')));
    expect(first.statusCode, 200);
    final limited = await handler(Request('GET', Uri.http('localhost', '/health')));
    expect(limited.statusCode, 429);
    expect(limited.headers['access-control-allow-origin'], '*');

    final authed = await handler(Request(
      'GET',
      Uri.http('localhost', '/api/sync'),
      headers: {'authorization': 'Bearer secret-token'},
    ));
    expect(authed.statusCode, 200);
  });

  test('PUT /api/sync rejects overflowing JSON numbers (1e309) with 400 instead of 500',
      () async {
    final store = SyncStore(':memory:');
    addTearDown(store.close);
    final analysis = PortfolioAnalysisService({});
    final handler = buildServerHandler(
      store: store,
      analysis: analysis,
      chat: AnalysisChatService(analysis),
      token: 'secret-token',
    );

    final badBaseRev = await handler(Request(
      'PUT',
      Uri.http('localhost', '/api/sync'),
      headers: {'authorization': 'Bearer secret-token'},
      body: '{"snapshot":{},"tombstones":[],"baseRev":1e309}',
    ));
    expect(badBaseRev.statusCode, 400);

    final badSnapshot = await handler(Request(
      'PUT',
      Uri.http('localhost', '/api/sync'),
      headers: {'authorization': 'Bearer secret-token'},
      body: '{"snapshot":{"a":1e309},"tombstones":[]}',
    ));
    expect(badSnapshot.statusCode, 400);
  });

  test('streamChatModel flushes buffered SSE event at EOF without trailing blank line',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await req.drain<void>();
      req.response.headers.contentType = ContentType('text', 'event-stream');
      req.response.write(
        'data: ${jsonEncode({"choices": [{"delta": {"content": "hello"}, "finish_reason": "stop"}]})}\n',
      );
      await req.response.close();
    });

    final events = await streamChatModel(
      Uri.http('127.0.0.1:${server.port}', '/chat'),
      {'messages': []},
      null,
    ).toList();
    expect(events, [
      {'text': 'hello'},
      {'finish': 'stop'},
    ]);
  });

  test('cancelling chat releases busy slot immediately even if upstream cancel stalls',
      () async {
    final upstreamCancelHold = Completer<void>();
    Stream<Json> stalledUpstream(Uri endpoint, Json body, String? key) {
      late StreamController<Json> c;
      c = StreamController<Json>(
        onListen: () {
          c.add({'text': 'partial'});
        },
        onCancel: () => upstreamCancelHold.future,
      );
      return c.stream;
    }

    final analysis = PortfolioAnalysisService({
      'ASSET_AI_ENDPOINT': 'https://example.test/v1/chat/completions',
      'ASSET_AI_MODEL': 'test-model',
    }, read: (_, {body, token}) async => const <String, dynamic>{});
    final chat = AnalysisChatService(analysis, modelStream: stalledUpstream);

    Request chatReq() => Request(
          'POST',
          Uri.http('localhost', '/api/portfolio-analysis/chat'),
          body: jsonEncode({
            'metrics': [
              {'id': 'cash', 'weight': 100},
            ],
            'codes': [],
            'limited': false,
            'messages': [
              {'role': 'user', 'content': '分析一下'},
            ],
          }),
        );

    final resp1 = await chat.handle(chatReq());
    final sub = resp1.read().listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sub.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Slot must already be free even though upstreamCancelHold has not completed.
    final resp2 = await chat.handle(chatReq());
    expect(resp2.statusCode, 200);
    upstreamCancelHold.complete();
    await resp2.read().take(1).drain<void>();
  });
}
