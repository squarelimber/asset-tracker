import 'dart:convert';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/analysis_keys.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/services/portfolio_analysis_service.dart';
import 'package:asset_tracker/sync/sync_service.dart';
import 'package:asset_tracker/ui/pages/settings/sync_settings_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'migration happens once and later AI changes stay independent',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      await dao.setSetting(SyncSettingsKeys.serverUrl, 'https://sync.example');
      await dao.setSetting(SyncSettingsKeys.token, 'sync-token');
      expect(await loadAnalysisConnection(dao), (
        url: 'https://sync.example',
        token: 'sync-token',
      ));
      await dao.setSetting(SyncSettingsKeys.serverUrl, 'https://other.example');
      expect((await loadAnalysisConnection(dao)).url, 'https://sync.example');
      await dao.setSetting(analysisServerUrlKey, 'https://ai.example');
      expect((await loadAnalysisConnection(dao)).url, 'https://ai.example');
      expect(
        await dao.getSetting(SyncSettingsKeys.serverUrl),
        'https://other.example',
      );
    },
  );

  test(
    'check uses a GET without portfolio or model calls and handles old servers',
    () async {
      const connection = (url: 'https://ai.example/prefix/', token: 'token');
      final client = MockClient((req) async {
        expect(req.method, 'GET');
        expect(req.url.path, '/prefix/api/portfolio-analysis/status');
        expect(req.body, isEmpty);
        expect(req.headers['authorization'], 'Bearer token');
        return http.Response(
          jsonEncode({
            'service': 'asset-tracker-analysis',
            'protocol': 1,
            'model': 'test-model',
            'endpointConfigured': true,
            'configured': true,
          }),
          200,
        );
      });
      expect(
        (await checkAnalysisConnection(connection, client: client))['model'],
        'test-model',
      );
      for (final code in [401, 404]) {
        await expectLater(
          checkAnalysisConnection(
            connection,
            client: MockClient((_) async => http.Response('', code)),
          ),
          throwsA(isA<AnalysisFailure>()),
        );
      }
    },
  );

  testWidgets(
    'unified server & AI page shares one config by default and supports independent AI override',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      await dao.setSetting(SyncSettingsKeys.serverUrl, 'https://sync.example');
      await dao.setSetting(SyncSettingsKeys.token, 'sync-token');

      String? checkedUrl;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            analysisConnectionCheckProvider.overrideWithValue((
              connection, {
              http.Client? client,
            }) async {
              checkedUrl = connection.url;
              return {
                'model': 'test-model',
                'configured': true,
                'endpointConfigured': true,
                'reportVersion': 2,
                'chatVersion': 1,
              };
            }),
          ],
          child: const MaterialApp(home: SyncSettingsPage(focusAi: true)),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Default unified mode: checking AI uses the shared server config.
      final checkBtn = find.text('检查连接');
      await tester.ensureVisible(checkBtn);
      await tester.tap(checkBtn);
      await tester.pumpAndSettle();
      expect(checkedUrl, 'https://sync.example');
      expect(find.text('模型 · test-model'), findsOneWidget);

      // 2. Enabling separate AI server lets AI URL save & check independently
      //    without overwriting the sync server URL.
      final separateSwitch = find.text('为 AI 单独指定服务器');
      await tester.ensureVisible(separateSwitch);
      await tester.tap(separateSwitch);
      await tester.pumpAndSettle();

      final aiUrlField = find.widgetWithText(TextField, 'AI 服务器地址');
      await tester.ensureVisible(aiUrlField);
      await tester.enterText(aiUrlField, 'https://ai.example');
      await tester.pumpAndSettle();
      expect(find.text('尚未检查当前连接'), findsOneWidget);
      expect(find.text('模型 · test-model'), findsNothing);

      final saveCheckAi = find.text('保存并检查 AI');
      await tester.ensureVisible(saveCheckAi);
      await tester.tap(saveCheckAi);
      await tester.pumpAndSettle();
      expect(checkedUrl, 'https://ai.example');
      expect(find.text('模型 · test-model'), findsOneWidget);
      expect(await dao.getSetting(analysisServerUrlKey), 'https://ai.example');
      expect(
        await dao.getSetting(SyncSettingsKeys.serverUrl),
        'https://sync.example',
      );
    },
  );
}
