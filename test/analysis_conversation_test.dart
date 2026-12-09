import 'dart:async';
import 'dart:convert';
import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/analysis_keys.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/portfolio_analysis.dart';
import 'package:asset_tracker/services/analysis_conversation_service.dart';
import 'package:asset_tracker/services/portfolio_analysis_service.dart';
import 'package:asset_tracker/ui/pages/portfolio/investment_conversation.dart';
import 'package:asset_tracker/ui/pages/portfolio/report_charts.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class StreamClient extends http.BaseClient {
  StreamClient(this.events, {this.fragment = true});
  final bool fragment;
  final List<Map<String, dynamic>> events;
  final requests = <http.BaseRequest>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    if (request.method == 'GET') {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'service': 'asset-tracker-analysis',
              'protocol': 1,
              'configured': true,
              'endpointConfigured': true,
              'model': 'test',
              'chatVersion': 1,
            }),
          ),
        ),
        200,
      );
    }
    final raw = events.map((e) => 'data: ${jsonEncode(e)}\n\n').join();
    return http.StreamedResponse(
      fragment
          ? Stream.fromIterable(utf8.encode(raw).map((b) => [b]))
          : Stream.value(utf8.encode(raw)),
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  }
}

void main() {
  testWidgets(
    'contribution charts accept numeric observations and legacy reports',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReportCharts(
              metrics: [],
              facts: [
                {
                  'label': '新快照',
                  'value': '文案已更新',
                  'contributionPercentagePoints': -1.54,
                },
                {'label': '旧快照', 'value': '对区间收益贡献 0.28 个百分点'},
              ],
            ),
          ),
        ),
      );
      expect(find.text('-1.54'), findsOneWidget);
      expect(find.text('+0.28'), findsOneWidget);
    },
  );

  test('a long answer can arrive in thousands of short deltas', () async {
    final transport = StreamClient([
      for (var i = 0; i < 8000; i++)
        {'type': 'delta', 'requestId': '0123456789abcdef', 'text': '甲乙'},
      {'type': 'done'},
    ], fragment: false);
    final events = streamAnalysisConversation(
      (url: 'https://server.example', token: 'token'),
      {'metrics': []},
      [],
      '分析',
      null,
      client: transport,
    );
    expect((await events.last)['type'], 'done');
  });
  const connection = (url: 'https://server.example', token: 'token');
  test(
    'stream client handles UTF-8 chunks and exposes request diagnostics',
    () async {
      final client = StreamClient([
        {'type': 'delta', 'text': '中文 20%'},
        {'type': 'done'},
      ]);
      final events = await streamAnalysisConversation(
        connection,
        {'metrics': []},
        [],
        '分析',
        null,
        client: client,
      ).toList();
      expect(events.first['text'], '中文 20%');
      final failed = StreamClient([
        {
          'type': 'error',
          'error': '模型密钥无效',
          'code': 'MODEL_HTTP_401',
          'requestId': '0123456789abcdef',
          'stage': 'model_request',
        },
      ]);
      await expectLater(
        streamAnalysisConversation(
          connection,
          {'metrics': []},
          [],
          '分析',
          null,
          client: failed,
        ).toList(),
        throwsA(
          isA<AnalysisFailure>().having(
            (e) => e.message,
            'request',
            contains('0123456789abcdef'),
          ),
        ),
      );
      final incomplete = StreamClient([
        {'type': 'delta', 'text': '部分回答'},
      ]);
      await expectLater(
        streamAnalysisConversation(
          connection,
          {'metrics': []},
          [],
          '分析',
          null,
          client: incomplete,
        ).toList(),
        throwsA(isA<AnalysisFailure>()),
      );
    },
  );

  testWidgets(
    'tokens render before completion, follow-up failures retry without duplicate history',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      await dao.setSetting(analysisServerUrlKey, connection.url);
      await dao.setSetting(analysisServerTokenKey, connection.token);
      final key = GlobalKey<InvestmentConversationState>();
      final calls = <List<AnalysisJson>>[];
      final streams = <StreamController<AnalysisJson>>[];
      final snapshot = AnalysisSnapshot(
        [
          {'id': 'cash', 'weight': 100.0},
        ],
        [],
        [],
        null,
        'current',
        true,
        false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            conversationStreamProvider.overrideWithValue((
              connection,
              snapshot,
              previous,
              question,
              news, {
              required http.Client client,
            }) {
              calls.add([...previous]);
              final controller = StreamController<AnalysisJson>();
              streams.add(controller);
              return controller.stream;
            }),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  InvestmentConversation(
                    key: key,
                    onNew: () {},
                    onBusy: (_) {},
                    onPhase: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final initial = key.currentState!.start(snapshot, false);
      for (var i = 0; i < 20 && streams.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(streams, hasLength(1));
      const context = {
        'type': 'context',
        'news': [],
        'newsAt': '2026-12-03T00:00:00Z',
        'newsStatus': '',
      };
      streams.first.add(context);
      streams.first.add({'type': 'delta', 'text': '现金占比 100%，'});
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is SelectableText &&
              (w.data ?? w.textSpan?.toPlainText()) == '现金占比 100%，',
        ),
        findsOneWidget,
      );
      streams.first.add({'type': 'delta', 'text': '结合资金需求评估。'});
      streams.first.add({'type': 'done'});
      streams.first.close();
      await tester.pumpAndSettle();
      expect(await initial, true);
      expect(
        AnalysisConversation.read(
          await dao.getSetting(analysisConversationKey),
        )!.messages,
        hasLength(2),
      );
      final field = find.widgetWithText(TextField, '继续追问');
      await tester.ensureVisible(field);
      await tester.enterText(field, '我需要预留多少钱？');
      await tester.pump();
      await tester.ensureVisible(find.byTooltip('发送'));
      await tester.tap(find.byTooltip('发送'));
      for (var i = 0; i < 20 && streams.length < 2; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(calls.last, hasLength(2));
      streams[1].addError(const AnalysisFailure('模型限流，请重试。'));
      streams[1].close();
      await tester.pumpAndSettle();
      expect(
        AnalysisConversation.read(
          await dao.getSetting(analysisConversationKey),
        )!.messages,
        hasLength(2),
      );
      await tester.ensureVisible(find.text('重试本条问题'));
      await tester.tap(find.text('重试本条问题'));
      for (var i = 0; i < 20 && streams.length < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(calls.last, hasLength(2));
      streams[2].add(context);
      streams[2].add({'type': 'delta', 'text': '可结合本次资金需求安排。'});
      streams[2].add({'type': 'done'});
      streams[2].close();
      await tester.pumpAndSettle();
      expect(
        AnalysisConversation.read(
          await dao.getSetting(analysisConversationKey),
        )!.messages,
        hasLength(4),
      );
      final saved = AnalysisConversation.read(
        await dao.getSetting(analysisConversationKey),
      )!;
      expect(saved.exportText(), contains('cash · 占比 100.0%'));
      await dao.deleteSetting(analysisConversationKey);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '继续追问'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  test('streamAnalysisConversation trims whitespace around bearer token',
      () async {
    final transport = StreamClient(
      [
        {'type': 'delta', 'text': '已回复'},
        {'type': 'done'},
      ],
      fragment: false,
    );
    final events = await streamAnalysisConversation(
      (url: 'http://127.0.0.1:8787', token: '  padded-token \n'),
      {
        'metrics': [
          {'id': 'cash', 'weight': 100.0},
        ],
        'codes': <String>[],
        'limited': false,
      },
      const [],
      '测试',
      null,
      client: transport,
    ).toList();
    expect(events.last['type'], 'done');
    expect(transport.requests, hasLength(2));
    for (final req in transport.requests) {
      expect(req.headers['Authorization'], 'Bearer padded-token');
    }
  });
}
