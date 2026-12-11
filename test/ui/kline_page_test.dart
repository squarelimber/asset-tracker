import 'dart:convert';

import 'package:asset_tracker/services/market/kline_source.dart';
import 'package:asset_tracker/ui/pages/markets/kline_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('搜索到的证券保留代码和名称，不切换成指数', (tester) async {
    final requests = <String>[];
    final client = MockClient((request) async {
      final param = request.url.queryParameters['param']!;
      requests.add(param);
      return http.Response(
        jsonEncode({
          'code': 0,
          'data': {
            'usAAPL.OQ': {
              'day': [
                ['2026-11-10', '200', '201', '202', '199', '100'],
              ],
            },
          },
        }),
        200,
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: KlinePage(
          initialSymbol: 'usAAPL.OQ',
          initialName: '苹果',
          source: KlineSource(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('苹果'), findsOneWidget);
    expect(find.text('证券 K 线'), findsOneWidget);
    expect(requests.single, startsWith('usAAPL.OQ,day,'));
    expect(find.text('上证指数'), findsNothing);
  });

  testWidgets('K 线加载并切换指数和周期', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final requests = <String>[];
    final client = MockClient((request) async {
      final param = request.url.queryParameters['param']!;
      requests.add(param);
      final parts = param.split(',');
      return http.Response(
        jsonEncode({
          'code': 0,
          'data': {
            parts[0]: {
              parts[1]: [
                ['2026-11-06', '3300', '3330', '3340', '3290', '50000'],
                ['2026-11-09', '3330', '3350', '3360', '3320', '60000'],
              ],
            },
          },
        }),
        200,
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: KlinePage(source: KlineSource(client: client)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('3,350'), findsOneWidget);
    expect(find.textContaining('2026-11-09'), findsWidgets);
    expect(requests.last, startsWith('sh000001,day,'));

    await tester.tap(find.text('周 K'));
    await tester.pumpAndSettle();
    expect(requests.last, startsWith('sh000001,week,'));
    await tester.tap(find.text('创业板指'));
    await tester.pumpAndSettle();
    expect(requests.last, startsWith('sz399006,week,'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('伦敦金与美元人民币展示完整 K 线页面与正确精度', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((request) async {
      if (request.url.host == 'push2his.eastmoney.com') {
        return http.Response(
          jsonEncode({
            'rc': 0,
            'data': {
              'code': 'XAU',
              'klines': [
                '2026-12-09,3759.06,3832.58,3854.31,3718.24,0',
                '2026-12-10,3832.58,3850.00,3860.00,3820.00,0',
              ],
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'code': 0,
          'data': {
            'whUSDCNY': {
              'day': [
                ['2026-12-09', '6.6630', '6.6700', '6.6750', '6.6600', '0'],
                ['2026-12-10', '6.6700', '6.6746', '6.6780', '6.6680', '0'],
              ],
            },
          },
        }),
        200,
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      MaterialApp(
        home: KlinePage(
          initialSymbol: 'hf_XAU',
          initialName: '伦敦金',
          source: KlineSource(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('伦敦金'), findsOneWidget);
    expect(find.text('行情 K 线'), findsOneWidget);
    expect(find.text('美元/盎司'), findsOneWidget);
    expect(find.textContaining('东方财富行情'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: KlinePage(
          initialSymbol: 'fx_susdcny',
          initialName: '美元人民币',
          source: KlineSource(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('美元人民币'), findsOneWidget);
    expect(find.text('USD/CNY'), findsOneWidget);
    expect(find.text('6.6746'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
