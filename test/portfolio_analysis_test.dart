import 'dart:convert';
import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/analysis_keys.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/portfolio_analysis.dart';
import 'package:asset_tracker/services/backup_service.dart';
import 'package:asset_tracker/services/analysis_conversation_service.dart';
import 'package:asset_tracker/services/portfolio_analysis_service.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_analysis_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final now = DateTime.utc(2026, 12, 2);
  final result = {
    'generatedAt': now.toIso8601String(),
    'newsAt': now.toIso8601String(),
    'newsStatus': '',
    'news': [],
    'insights': [
      {'ref': 'cash', 'text': '继续观察现金占比。'},
    ],
  };
  test(
    'calculation uses effective category and omits balances, private names and unconfirmed targets',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final acct = await dao.createAccount(
        AccountsCompanion.insert(name: '私有账号', type: 'general'),
      );
      Future<void> add(
        String type,
        double qty,
        double price, {
        String? symbol,
        String? category,
        String currency = 'CNY',
      }) => dao
          .createHolding(
            HoldingsCompanion.insert(
              accountId: acct,
              name: '私有备注',
              assetType: type,
              quantity: Value(qty),
              latestPrice: Value(price),
              symbol: Value(symbol),
              categoryOverride: Value(category),
              currency: Value(currency),
            ),
          )
          .then((_) {});
      await add('savings', 300, 1);
      await add('etf', 100, 2, symbol: 'sh518880', category: 'gold');
      await add('liability', 75, 1);
      final rows = await dao.getHoldings();
      final s = AnalysisSnapshot.fromLedger(rows, {}, {}, {
        AssetCategory.cash: 50,
        AssetCategory.gold: 50,
      }, now);
      expect(s.codes, ['fund:518880']);
      expect(s.rows.firstWhere((r) => r['id'] == 'cash')['weight'], 60);
      expect(s.rows.firstWhere((r) => r['id'] == 'gold')['weight'], 40);
      expect(jsonEncode(s.payload(false)), isNot(contains('target')));
      expect(jsonEncode(s.payload(true)), isNot(contains('私有')));
      final client = MockClient((req) async {
        expect(req.headers['authorization'], 'Bearer token');
        final sent = jsonDecode(req.body);
        expect(sent.keys, unorderedEquals(['codes', 'metrics', 'limited']));
        expect(req.body, isNot(contains('300')));
        return http.Response.bytes(utf8.encode(jsonEncode(result)), 200);
      });
      final report = await requestAnalysis(
        Uri.parse('https://example.org/api/portfolio-analysis'),
        'token',
        s,
        true,
        client: client,
      );
      expect(report.fingerprint, s.fingerprint);
      await dao.setSetting(analysisReportKey, jsonEncode(report.json));
      final backup = await BackupService(dao).exportJson();
      expect(backup, isNot(contains(analysisReportKey)));
      expect((await BackupService(dao).importJson(backup)).ok, isTrue);
      expect(await dao.getSetting(analysisReportKey), isNull);
      await add('savings', 100, 1, currency: 'EUR');
      final partial = AnalysisSnapshot.fromLedger(
        await dao.getHoldings(),
        {},
        {},
        {AssetCategory.cash: 50},
        now,
      );
      expect(partial.missingFx, isTrue);
      expect(jsonEncode(partial.payload(true)), isNot(contains('target')));
    },
  );
  test('on-demand worker prepares a scoped snapshot from local rows', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    final account = await dao.createAccount(
      AccountsCompanion.insert(name: 'test', type: 'general'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: account,
        name: 'cash',
        assetType: 'cash',
        quantity: const Value(100),
        latestPrice: const Value(1),
      ),
    );
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    final snapshot = await container.read(prepareInvestmentSnapshotProvider)((
      account: account,
      months: 3,
      purpose: 'income',
      years: 3,
      cashNeed: 10,
      loss: 20,
    ));
    expect(snapshot.hasAssets, true);
    expect(snapshot.reportContext['localAccountId'], account);
    expect(snapshot.reportContext['periodMonths'], 3);
    expect(snapshot.reportContext['facts'], isNotEmpty);
  });

  testWidgets(
    'opening a saved chat renders visible messages without preparing a report',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      await dao.setSetting(analysisServerUrlKey, 'https://analysis.example');
      await dao.setSetting(analysisServerTokenKey, 'test-token');
      final chat = AnalysisConversation({
        'createdAt': now.toIso8601String(),
        'warnings': [],
        'snapshot': {'metrics': []},
        'newsContext': {'news': [], 'newsStatus': ''},
        'messages': <Map<String, dynamic>>[
          for (var i = 0; i < 20; i++) ...[
            {'role': 'user', 'content': '问题 $i'},
            {
              'role': 'assistant',
              'content': List.filled(12, '回答 $i').join('\n\n'),
            },
          ],
        ],
      });
      final snapshot = AnalysisSnapshot(
        [],
        [],
        [],
        null,
        'prepared',
        true,
        false,
      );
      var previews = 0;
      var preparations = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            savedConversationProvider.overrideWith((ref) => Stream.value(chat)),
            analysisPreviewProvider.overrideWith((ref, account) async {
              previews++;
              return snapshot;
            }),
            prepareInvestmentSnapshotProvider.overrideWithValue((query) async {
              preparations++;
              return snapshot;
            }),
          ],
          child: const MaterialApp(home: PortfolioAnalysisPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(previews, 0);
      expect(preparations, 0);
      expect(
        find.byType(MarkdownBody).evaluate().length,
        inInclusiveRange(1, 5),
      );
      expect(find.text('问题 19'), findsNothing);
      await tester.tap(find.text('重新分析'));
      await tester.pumpAndSettle();
      expect(previews, 1);
      expect(preparations, 0);
      final consent = find.text('已确认以上资金需求和风险偏好');
      await tester.ensureVisible(consent);
      await tester.pumpAndSettle();
      await tester.tap(consent);
      await tester.pumpAndSettle();
      final generate = find.text('生成投资报告');
      await tester.ensureVisible(generate);
      await tester.pumpAndSettle();
      await tester.tap(generate);
      for (var i = 0; i < 20 && find.text('生成本次分析？').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(preparations, 1);
      expect(find.text('生成本次分析？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(preparations, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets(
    'offline report opens with source context and flags changed holdings',
    (tester) async {
      final snapshot = AnalysisSnapshot(
        [
          {'id': 'cash', 'weight': 100.0, 'target': 20.0},
        ],
        [],
        [],
        null,
        'changed',
        true,
        false,
      );
      final report = AnalysisReport.read(
        jsonEncode({
          ...result,
          'metrics': snapshot.rows,
          'warnings': [],
          'quoteDate': null,
          'version': 1,
          'fingerprint': 'old',
        }),
      )!;
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            analysisPreviewProvider.overrideWith(
              (ref, query) async => snapshot,
            ),
            savedAnalysisProvider.overrideWith((ref) => Stream.value(report)),
          ],
          child: const MaterialApp(home: PortfolioAnalysisPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('查看已保存报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看已保存报告'));
      await tester.pumpAndSettle();
      expect(find.text('继续观察现金占比。'), findsOneWidget);
      expect(find.textContaining('上次快照'), findsOneWidget);
      final confirm = find.text('已确认以上资金需求和风险偏好');
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('生成投资报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('生成投资报告'));
      await tester.pumpAndSettle();
      expect(find.textContaining('请先在「AI 分析设置」'), findsOneWidget);
      expect(find.text('继续观察现金占比。'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
