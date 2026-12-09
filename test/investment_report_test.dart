import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_analysis_page.dart';

import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/investment_report.dart';
import 'package:asset_tracker/services/portfolio_analysis_service.dart';
import 'package:asset_tracker/domain/portfolio_analysis.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

SnapshotRow sample(int day, double assets, double cost) => SnapshotRow(
  date: '2026-11-${day.toString().padLeft(2, '0')}',
  currency: 'CNY',
  totalValue: assets,
  totalCost: cost,
  liabilities: 0,
  createdAt: DateTime(2026, 12, 1),
  realizedProfit: 0,
  profitAdjustment: 0,
  holdingValues: encodeHoldingValues([
    DayHoldingValue(
      holdingId: 1,
      name: 'Private alias',
      type: AssetType.cash,
      value: assets,
      cost: cost,
      liability: false,
    ),
  ]),
);
void main() {
  testWidgets(
    'full report supports phone section navigation and allocation comparison',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final metrics = <AnalysisJson>[
        {'id': 'equity', 'weight': 80.0, 'target': 50.0},
        {'id': 'cash', 'weight': 20.0, 'target': 50.0},
      ];
      final data = {
        'version': 2,
        'fingerprint': 'saved',
        'generatedAt': '2026-12-03T00:00:00Z',
        'newsAt': '2026-12-03T00:00:00Z',
        'newsStatus': '',
        'news': [],
        'warnings': [],
        'metrics': metrics,
        'quoteDate': '2026-12-02',
        'insights': [
          {'text': '主要结论', 'ref': 'cash'},
        ],
        'context': {
          'scope': 'portfolio',
          'periodMonths': 3,
          'facts': [
            {'id': 'G1', 'label': '目标', 'value': '长期增值'},
          ],
        },
        'sections': [
          for (final id in reportSections.keys)
            {
              'id': id,
              'items': [
                {
                  'text': '需要结合资金用途评估。',
                  'refs': ['G1'],
                },
                {
                  'text': '可核对当前现金比例。',
                  'refs': ['cash'],
                },
              ],
            },
        ],
      };
      final report = AnalysisReport.read(jsonEncode(data))!;
      final snapshot = AnalysisSnapshot(
        metrics,
        [],
        [],
        null,
        'saved',
        true,
        false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            savedAnalysisProvider.overrideWith((ref) => Stream.value(report)),
            analysisPreviewProvider.overrideWith(
              (ref, query) async => snapshot,
            ),
          ],
          child: const MaterialApp(home: PortfolioAnalysisPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('查看已保存报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看已保存报告'));
      await tester.pumpAndSettle();
      expect(find.text('投资分析报告'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(TextButton, '调整方案'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '调整方案'));
      await tester.pumpAndSettle();
      final scenario = find.text('新增相当于当前资产 10% 的资金');
      await tester.ensureVisible(scenario);
      await tester.pumpAndSettle();
      await tester.tap(scenario);
      await tester.pumpAndSettle();
      expect(find.textContaining('当前 20% → 模拟 27.27'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  test(
    'new capital does not fabricate drawdown and simulations preserve totals',
    () {
      expect(
        estimatedDrawdown(
          [sample(1, 100, 100), sample(2, 200, 200), sample(3, 180, 200)],
          '2026-11-01',
          '2026-11-03',
        ),
        closeTo(.1, 1e-9),
      );
      expect(
        estimatedDrawdown(
          [sample(1, 100, 100), sample(3, 180, 200)],
          '2026-11-01',
          '2026-11-03',
        ),
        isNull,
      );
      final metrics = <AnalysisJson>[
        {'id': 'equity', 'weight': 80.0, 'target': 50.0},
        {'id': 'cash', 'weight': 20.0, 'target': 50.0},
      ];
      final scenarios = allocationScenarios(metrics, true);
      expect(scenarios, hasLength(3));
      expect(scenarios[1]['weights']['cash'], closeTo(30 / 1.1, 1e-8));
      for (final s in scenarios) {
        expect(
          (s['weights'] as Map).values.fold<double>(
            0,
            (a, b) => a + (b as num).toDouble(),
          ),
          closeTo(100, 1e-8),
        );
      }
      expect(allocationScenarios(metrics, false), hasLength(1));
    },
  );
  test(
    'selected scope preserves flow-neutral historical attribution and report citations',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final a = await dao.createAccount(
        AccountsCompanion.insert(name: 'Private account', type: 'general'),
      );
      final b = await dao.createAccount(
        AccountsCompanion.insert(name: 'Other account', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: a,
          name: 'Private alias',
          id: const Value(1),
          assetType: 'savings',
          quantity: const Value(110),
          costPrice: const Value(100),
          latestPrice: const Value(1),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: b,
          name: 'Other alias',
          id: const Value(2),
          assetType: 'savings',
          quantity: const Value(200),
          costPrice: const Value(200),
          latestPrice: const Value(1),
        ),
      );
      final snapshot = investmentSnapshot(
        holdings: await dao.getHoldings(),
        rates: {},
        quotes: {},
        targets: {AssetCategory.cash: 100},
        history: [sample(1, 100, 100), sample(2, 110, 100)],
        transactions: [],
        query: (
          account: a,
          months: 1,
          purpose: 'growth',
          years: 3,
          cashNeed: 10,
          loss: 20,
        ),
        historyPending: false,
        riskFree: .01,
        now: DateTime(2026, 12, 1),
      );
      final facts = snapshot.reportContext['facts'] as List;
      expect(
        facts.firstWhere(
          (f) => f['id'] == 'P11',
        )['contributionPercentagePoints'],
        10,
      );
      expect(
        facts.firstWhere((f) => f['id'] == 'P1')['value'],
        contains('10.00%'),
      );
      expect(jsonEncode(snapshot.payload(true)), isNot(contains('Private')));
      expect(
        jsonEncode(snapshot.payload(true)),
        isNot(contains('Other alias')),
      );
      final response = {
        'sections': [
          for (final id in reportSections.keys)
            {
              'id': id,
              'items': [
                {
                  'text': '按照已确认目标进行评估。',
                  'refs': ['G1'],
                },
                {
                  'text': '可先核实历史区间。',
                  'refs': ['P1'],
                },
              ],
            },
        ],
        'insights': [
          {'text': '按照已确认目标进行评估。', 'ref': 'G1'},
        ],
        'news': [],
        'newsAt': '2026-12-01T00:00:00Z',
        'generatedAt': '2026-12-01T00:00:00Z',
        'newsStatus': '',
      };
      final report = await requestAnalysis(
        Uri.parse('https://example.org/api/portfolio-analysis'),
        'token',
        snapshot,
        true,
        client: MockClient((req) async {
          if (req.method == 'GET') {
            return http.Response(
              jsonEncode({
                'service': 'asset-tracker-analysis',
                'protocol': 1,
                'configured': true,
                'endpointConfigured': true,
                'model': 'test',
                'reportVersion': 2,
              }),
              200,
            );
          }
          expect(jsonDecode(req.body)['report']['scope'], 'account');
          return http.Response.bytes(utf8.encode(jsonEncode(response)), 200);
        }),
      );
      expect(report.json['version'], 2);
      final exported = exportInvestmentReport(report);
      expect(exported, contains('【核心判断】'));
      expect(exported, contains('10.00%'));
      expect(exported, isNot(contains('localAccountId')));
      expect(exported, isNot(contains('Private account')));
      var modelRequests = 0;
      await expectLater(
        requestAnalysis(
          Uri.parse('https://example.org/api/portfolio-analysis'),
          'token',
          snapshot,
          true,
          client: MockClient((req) async {
            if (req.method == 'POST') modelRequests++;
            return http.Response(
              jsonEncode({
                'service': 'asset-tracker-analysis',
                'protocol': 1,
                'configured': true,
                'endpointConfigured': true,
                'model': 'test',
              }),
              200,
            );
          }),
        ),
        throwsA(isA<AnalysisFailure>()),
      );
      expect(modelRequests, 0);
      expect(
        AnalysisReport.read(
          jsonEncode({
            ...report.json,
            'sections': [
              {'id': 'summary', 'items': []},
            ],
          }),
        ),
        isNull,
      );
    },
  );
}
