import 'dart:convert';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/analysis_keys.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/services/portfolio_analysis_service.dart';
import 'package:asset_tracker/sync/sync_service.dart';
import 'package:asset_tracker/ui/pages/settings/analysis_settings_page.dart';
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

  testWidgets('AI settings saves and checks independently of sync actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    await dao.setSetting(SyncSettingsKeys.serverUrl, 'https://sync.example');
    await dao.setSetting(SyncSettingsKeys.token, 'sync-token');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          analysisConnectionCheckProvider.overrideWithValue((
            connection, {
            http.Client? client,
          }) async {
            expect(connection.url, 'https://ai.example');
            return {
              'model': 'test-model',
              'configured': true,
              'endpointConfigured': true,
            };
          }),
        ],
        child: const MaterialApp(home: AnalysisSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('立即同步'), findsNothing);
    expect(find.text('启动时自动同步'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'https://ai.example');
    await tester.tap(find.text('保存并检查'));
    await tester.pumpAndSettle();
    expect(find.text('模型 · test-model'), findsOneWidget);
    expect(await dao.getSetting(analysisServerUrlKey), 'https://ai.example');
    expect(
      await dao.getSetting(SyncSettingsKeys.serverUrl),
      'https://sync.example',
    );
    expect(await dao.getSetting(SyncSettingsKeys.autoSync), isNull);
    await tester.enterText(
      find.byType(TextField).first,
      'https://changed.example',
    );
    await tester.pumpAndSettle();
    expect(find.text('尚未检查当前连接'), findsOneWidget);
    expect(find.text('模型 · test-model'), findsNothing);
  });
}
