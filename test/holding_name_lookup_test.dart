import 'dart:async';
import 'dart:convert';

import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/services/market/security_search_source.dart';
import 'package:asset_tracker/ui/pages/holdings/holding_identity_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response jsonResponse(Object data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

http.Response stockResponse(String code, String name) => jsonResponse({
  'code': 0,
  'data': {
    'stock': [
      ['sz', '000001', '其他股票', '', 'GP-A'],
      ['sh', code, name, '', 'GP-A'],
    ],
  },
});

void main() {
  test('stock and fund codes resolve against the selected market', () async {
    final source = SecuritySearchSource(
      client: MockClient((request) async {
        return jsonResponse({
          'code': 0,
          'data': {
            'stock': [
              ['sh', '600519', '贵州茅台', '', 'GP-A'],
              ['sz', '000001', '其他股票', '', 'GP-A'],
              ['jj', '000001', '基金简称', '', 'KJ'],
              ['sh', '510300', '沪深300ETF', '', 'ETF'],
            ],
          },
        });
      }),
    );
    expect(await source.holdingName(AssetType.stock, 'SH600519'), '贵州茅台');
    expect(await source.holdingName(AssetType.stock, '000001'), '其他股票');
    expect(await source.holdingName(AssetType.mutualFund, '000001'), '基金简称');
    expect(
      await source.holdingName(AssetType.mutualFund, 'sh510300'),
      '沪深300ETF',
    );
    expect(await source.holdingName(AssetType.stock, '600518'), isNull);
    expect(await source.holdingName(AssetType.mutualFund, '999999'), isNull);
  });

  testWidgets('only the current code may fill an untouched name', (
    tester,
  ) async {
    final requests = <String, Completer<http.Response>>{};
    final source = SecuritySearchSource(
      client: MockClient((request) {
        final pending = Completer<http.Response>();
        requests[request.url.queryParameters['q']!] = pending;
        return pending.future;
      }),
    );
    final code = TextEditingController();
    final name = TextEditingController();
    Future<void> show(AssetType type) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HoldingIdentityFields(
            type: type,
            symbol: code,
            name: name,
            source: source,
          ),
        ),
      ),
    );
    Future<void> enterCode(String value) async {
      await tester.enterText(find.byType(TextField).first, value);
      await tester.pump(const Duration(milliseconds: 400));
    }

    await show(AssetType.stock);
    await enterCode('600');
    expect(requests, isEmpty);
    await enterCode('600519');
    await enterCode('600520');
    requests['600520']!.complete(stockResponse('600520', '新代码名称'));
    await tester.pumpAndSettle();
    requests['600519']!.complete(stockResponse('600519', '旧代码名称'));
    await tester.pumpAndSettle();
    expect(name.text, '新代码名称');
    await show(AssetType.cash);
    expect(name.text, isEmpty);
    await show(AssetType.stock);
    await enterCode('600521');
    expect(name.text, isEmpty);
    requests['600521']!.complete(http.Response('unavailable', 503));
    await tester.pumpAndSettle();
    expect(find.text('未能识别名称，请手动填写'), findsOneWidget);
    await enterCode('600522');
    await tester.enterText(find.byType(TextField).last, '我的别名');
    requests['600522']!.complete(stockResponse('600522', '官方简称'));
    await tester.pumpAndSettle();
    expect(name.text, '我的别名');
    await enterCode('600523');
    expect(requests.containsKey('600523'), isFalse);
    await show(AssetType.cash);
    expect(name.text, '我的别名');
    await tester.pumpWidget(const SizedBox.shrink());
    name.dispose();
    code.dispose();
  });
}
