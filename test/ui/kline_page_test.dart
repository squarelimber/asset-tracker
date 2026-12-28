import 'dart:convert';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/holding_kline.dart';
import 'package:asset_tracker/services/market/kline_source.dart';
import 'package:asset_tracker/ui/pages/markets/kline_page.dart';
import 'package:asset_tracker/ui/pages/markets/watchlist_store.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

  test('canonicalKlineSymbol matches search/exchange suffixes to holdings', () {
    expect(klineSymbolsMatch('usAAPL.OQ', 'usAAPL'), isTrue);
    expect(klineSymbolsMatch('usBRK.B.N', 'usBRK.B'), isTrue);
    expect(klineSymbolsMatch('usXYZ.OB', 'usXYZ'), isTrue);
    expect(klineSymbolsMatch('usXYZ.PS', 'usXYZ'), isTrue);
    expect(klineSymbolsMatch('usBAC.P', 'usBAC'), isFalse);
    expect(klineSymbolsMatch('usBAC.P.N', 'usBAC.P'), isTrue);
    expect(klineSymbolsMatch('US.IXIC', 'us.IXIC'), isTrue);
    expect(klineSymbolsMatch('rt_hk00700', 'hk00700'), isTrue);
    expect(klineSymbolsMatch('SH510300', 'sh510300'), isTrue);
    expect(klineSymbolsMatch('usAAPL', 'usMSFT'), isFalse);
  });

  test('toggleWatchlistItem deduplicates and removes across US/HK suffixes', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = AssetDao(db);
    expect(
      await toggleWatchlistItem(
        dao,
        const WatchlistItem(symbol: 'usAAPL.OQ', name: '苹果'),
      ),
      isTrue,
    );
    // Toggling the holding-style symbol removes the search-style entry cleanly.
    expect(
      await toggleWatchlistItem(
        dao,
        const WatchlistItem(symbol: 'usAAPL', name: '苹果'),
      ),
      isFalse,
    );
    expect(
      parseWatchlistJson(await dao.getSetting(marketWatchlistSettingKey)),
      isEmpty,
    );
  });

  testWidgets('行情 K 线自动匹配本地持仓并叠加 B/S 点位，支持未复权/前复权切换与多账户筛选', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final accounts = [
      AccountRow(
        id: 1,
        name: '招商证券',
        type: 'broker',
        currency: 'CNY',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
      AccountRow(
        id: 2,
        name: '华泰证券',
        type: 'broker',
        currency: 'CNY',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    ];
    final holdings = [
      HoldingRow(
        id: 10,
        accountId: 1,
        name: '苹果',
        assetType: 'stock',
        marketSource: 'sina',
        symbol: 'AAPL',
        quantity: 10,
        costPrice: 190,
        latestPrice: 205,
        currency: 'USD',
        costRecorded: true,
        archived: false,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
      HoldingRow(
        id: 11,
        accountId: 2,
        name: '苹果',
        assetType: 'stock',
        marketSource: 'sina',
        symbol: 'usAAPL',
        quantity: 5,
        costPrice: 200,
        latestPrice: 205,
        currency: 'USD',
        costRecorded: true,
        archived: false,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    ];
    final tradesA = [
      TransactionRow(
        id: 101,
        accountId: 1,
        holdingId: 10,
        type: 'buy',
        quantity: 10,
        price: 190,
        amount: 1900,
        currency: 'USD',
        occurredAt: DateTime(2026, 11, 10, 10),
        costMoved: false,
        internalMove: false,
        updatedAt: DateTime(2026, 11, 10, 10),
      ),
    ];
    final tradesB = [
      TransactionRow(
        id: 102,
        accountId: 2,
        holdingId: 11,
        type: 'sell',
        quantity: 5,
        price: 204,
        amount: 1020,
        currency: 'USD',
        occurredAt: DateTime(2026, 11, 10, 14),
        costMoved: false,
        internalMove: false,
        updatedAt: DateTime(2026, 11, 10, 14),
      ),
    ];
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
                ['2026-11-09', '188', '195', '196', '187', '100'],
                ['2026-11-10', '195', '205', '206', '189', '120'],
              ],
            },
          },
        }),
        200,
      );
    });
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        accountsProvider.overrideWith((ref) => Stream.value(accounts)),
        holdingsProvider.overrideWith((ref) => Stream.value(holdings)),
        transactionsByHoldingProvider(
          10,
        ).overrideWith((ref) => Stream.value(tradesA)),
        transactionsByHoldingProvider(
          11,
        ).overrideWith((ref) => Stream.value(tradesB)),
        historySyncProvider.overrideWith((ref) => null),
      ],
    );
    addTearDown(() async {
      container.dispose();
      client.close();
      await db.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: KlinePage(
            initialSymbol: 'usAAPL.OQ',
            initialName: '苹果',
            source: KlineSource(client: client),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Auto-matched both accounts, defaulted to unadjusted (bfq), and merged B/S into T.
    expect(requests.single, endsWith(',bfq'));
    expect(find.text('持仓 K 线'), findsOneWidget);
    expect(find.text('我的持仓 · 2 个账户'), findsOneWidget);
    expect(find.text('全部账户'), findsOneWidget);
    expect(find.text('招商证券'), findsOneWidget);
    expect(find.text('华泰证券'), findsOneWidget);
    expect(find.text('持仓详情'), findsOneWidget);
    expect(find.text('未复权 ⇄'), findsOneWidget);
    expect(find.byTooltip('1 个交易日 · 2 笔交易'), findsOneWidget);

    // Filter to a single account: only 1 trade marker remains.
    await tester.tap(find.text('招商证券'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('1 个交易日 · 1 笔交易'), findsOneWidget);

    // Toggle to 前复权 (qfq): refetches qfq and hides B/S markers.
    await tester.tap(find.text('未复权 ⇄'));
    await tester.pumpAndSettle();
    expect(requests.last, endsWith(',qfq'));
    expect(find.text('前复权 ⇄'), findsOneWidget);
    expect(find.byTooltip('1 个交易日 · 1 笔交易'), findsNothing);

    // Toggle back to 未复权 (bfq): refetches bfq and restores markers.
    await tester.tap(find.text('前复权 ⇄'));
    await tester.pumpAndSettle();
    expect(requests.last, endsWith(',bfq'));
    expect(find.byTooltip('1 个交易日 · 1 笔交易'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
