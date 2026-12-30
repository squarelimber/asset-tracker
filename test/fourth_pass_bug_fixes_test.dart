import 'dart:convert';

import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/core/gold.dart';
import 'package:asset_tracker/core/market_session.dart';
import 'package:asset_tracker/core/responsive.dart';
import 'package:asset_tracker/core/symbols.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/product_monthly_earnings.dart';
import 'package:asset_tracker/services/history_backfill_service.dart';
import 'package:asset_tracker/services/market/history_source.dart';
import 'package:asset_tracker/services/market/kline_source.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/services/market/security_search_source.dart';
import 'package:asset_tracker/services/market/sina_source.dart';
import 'package:asset_tracker/services/market/tencent_history_source.dart';
import 'package:asset_tracker/services/product_earnings_service.dart';
import 'package:asset_tracker/ui/components/kline_chart.dart';
import 'package:asset_tracker/ui/components/rebuild_history_dialog.dart';
import 'package:asset_tracker/domain/instrument_registry.dart';
import 'package:asset_tracker/ui/pages/assets/instrument_detail_page.dart';
import 'package:asset_tracker/ui/pages/holdings/holding_dialogs.dart';
import 'package:asset_tracker/ui/pages/holdings/holding_identity_fields.dart';
import 'package:asset_tracker/domain/holding_today_profit.dart';
import 'package:asset_tracker/ui/pages/holdings/invested_profit_field.dart';
import 'package:asset_tracker/ui/pages/holdings/purchase_date_field.dart';

class _FakeHistorySource extends HistoryDataSource {
  _FakeHistorySource(this.series) : super(MarketSource.sina);

  final Map<String, double> series;

  @override
  Future<DailyPriceHistory> fetch(
    String symbol,
    DateTime from,
    DateTime to,
  ) async => series;
}

class _FakeMarketService extends MarketService {
  _FakeMarketService(super.dao);

  @override
  Future<MarketRefreshResult> refreshAll() async => MarketRefreshResult(
    updated: 1,
    failed: 0,
    fetchedAt: DateTime.now(),
  );
}

class _FakeBackfillService extends HistoryBackfillService {
  _FakeBackfillService(super.dao, {required this.onBackfill});

  final VoidCallback onBackfill;

  @override
  Future<BackfillResult> backfill({
    DateTime? now,
    bool forceRebuild = false,
  }) async {
    onBackfill();
    return const BackfillResult(
      ok: true,
      days: 10,
      holdings: 1,
      message: '历史快照已重建',
    );
  }
}

void main() {
  group('Core symbol, format, responsive, and calendar fixes', () {
    test('exchangeFundSymbol excludes 6xxxxx off-exchange funds and 519xxx', () {
      expect(exchangeFundSymbol('630002'), isNull);
      expect(exchangeFundSymbol('660001'), isNull);
      expect(exchangeFundSymbol('sh600519'), isNull);
      expect(exchangeFundSymbol('519066'), isNull);
      expect(exchangeFundSymbol('sh519066'), isNull);
      expect(exchangeFundSymbol('518880'), 'sh518880');
      expect(exchangeFundSymbol('SH510300'), 'sh510300');
      expect(exchangeFundSymbol('159915'), 'sz159915');
      expect(exchangeFundSymbol('161725'), 'sz161725');
    });

    test('normalizeSinaSymbol maps 92xxxx to bj and lowercases prefixes', () {
      expect(normalizeSinaSymbol('920799'), 'bj920799');
      expect(normalizeSinaSymbol('BJ920799'), 'bj920799');
      expect(normalizeSinaSymbol('SH600519'), 'sh600519');
      expect(normalizeSinaSymbol('SZ000001'), 'sz000001');
      expect(normalizeSinaSymbol('600519'), 'sh600519');
      expect(normalizeSinaSymbol('000001'), 'sz000001');
    });

    test('Formats.plainNum handles decimals: 0 and negative zero safely', () {
      expect(Formats.plainNum(10.2, decimals: 0), '10');
      expect(Formats.plainNum(100.0, decimals: 0), '100');
      expect(Formats.plainNum(-0.0001, decimals: 3), '0');
      expect(Formats.plainNum(-0.0, decimals: 3), '0');
      expect(Formats.plainNum(8.5482, decimals: 4), '8.5482');
      expect(Formats.plainNum(8.5400, decimals: 4), '8.54');
    });

    test('Formats.annualizedReturn guards Infinity and NaN', () {
      expect(Formats.annualizedReturn(10.0, 1), isNull);
      expect(Formats.annualizedReturn(double.nan, 30), isNull);
      expect(Formats.annualizedReturn(double.infinity, 30), isNull);
      expect(Formats.annualizedReturn(0.1, 365), closeTo(0.1, 1e-9));
    });

    test('2026-02-23 is included in the static A-share holiday table', () {
      setLiveTradingDays(null);
      expect(isHoliday(DateTime(2026, 2, 23)), isTrue);
      expect(isTradingDay(DateTime(2026, 2, 23)), isFalse);
    });

    testWidgets('Responsive.isTablet is false on desktop and grid uses 3 cols', (
      tester,
    ) async {
      late bool phone;
      late bool tablet;
      late bool desktop;

      Future<void> pumpWidth(double width) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                phone = Responsive.isPhone(context);
                tablet = Responsive.isTablet(context);
                desktop = Responsive.isDesktop(context);
                return const Scaffold(
                  body: ResponsiveGrid(
                    children: [Text('A'), Text('B'), Text('C')],
                  ),
                );
              },
            ),
          ),
        );
      }

      addTearDown(tester.view.reset);

      await pumpWidth(600);
      expect((phone, tablet, desktop), (true, false, false));

      await pumpWidth(900);
      expect((phone, tablet, desktop), (false, true, false));

      await pumpWidth(1280);
      expect((phone, tablet, desktop), (false, false, true));
      // All 3 items sit in the same horizontal row on desktop.
      expect(tester.getTopLeft(find.text('A')).dy,
          tester.getTopLeft(find.text('C')).dy);
    });
  });

  group('Market source fixes', () {
    test('SinaSource treats prevClose == 0 as unknown rather than 100% gain', () async {
      final fields = List.filled(32, '0');
      fields[0] = 'NEW';
      fields[2] = '0.00'; // prevClose = 0
      fields[3] = '12.50'; // price
      fields[30] = '2026-12-09';
      final body = 'var hq_str_sh600001="${fields.join(',')}";';
      final source = SinaSource(
        client: MockClient((_) async => http.Response(body, 200)),
      );
      final quotes = await source.fetch(['sh600001']);
      expect(quotes.single.isSuccess, isTrue);
      expect(quotes.single.price, 12.5);
      expect(quotes.single.prevClose, isNull);
      expect(quotes.single.change, isNull);
      expect(quotes.single.changePct, isNull);
    });

    test('TencentHistorySource resolves bare US symbol and chunks long ranges', () async {
      final seenParams = <String>[];
      final source = TencentHistorySource(
        client: MockClient((request) async {
          if (request.url.host == 'qt.gtimg.cn') {
            return http.Response('v_usAAPL="200~Apple~AAPL.OQ~220.0~218.0";', 200);
          }
          final param = request.url.queryParameters['param']!;
          seenParams.add(param);
          final parts = param.split(',');
          final sym = parts[0];
          final start = parts[2];
          return http.Response(
            jsonEncode({
              'code': 0,
              'data': {
                sym: {
                  'qfqday': [
                    [start, '100', '105.5', '106', '99', '1000'],
                  ],
                },
              },
            }),
            200,
          );
        }),
      );

      final history = await source.fetch(
        'usAAPL',
        DateTime(2018, 1, 1),
        DateTime(2026, 6, 1),
      );
      // 8.4 years (~3073 days) with 750-day windows => 5 requests, all resolved to usAAPL.OQ.
      expect(seenParams.length, greaterThanOrEqualTo(4));
      expect(seenParams.every((p) => p.startsWith('usAAPL.OQ,day,')), isTrue);
      expect(history.length, seenParams.length);
    });
  });

  group('Product earnings merge & replay fixes', () {
    test('merging unpadded holdings with different exit dates avoids fake loss', () {
      const calc = ProductEarningsCalculator();
      final products = calc.compute([
        const HoldingSeries(
          holdingId: 1,
          name: '黄金ETF',
          type: AssetType.etf,
          closed: true,
          days: [
            HoldingDay(date: '2026-01-01', value: 1000, cost: 1000),
            HoldingDay(date: '2026-01-02', value: 1100, cost: 1000),
          ],
        ),
        const HoldingSeries(
          holdingId: 2,
          name: '黄金ETF',
          type: AssetType.etf,
          closed: false,
          days: [
            HoldingDay(date: '2026-01-01', value: 1000, cost: 1000),
            HoldingDay(date: '2026-01-02', value: 1000, cost: 1000),
            HoldingDay(date: '2026-01-03', value: 1020, cost: 1000),
          ],
        ),
      ]);
      final month = calc.monthOf(products.single, 2026, 1);
      // +100 from holding 1 on Jan 2, +20 from holding 2 on Jan 3 = +120 total.
      expect(month.profit, closeTo(120, 1e-9));
    });

    test('ProductEarningsService keeps realized gain across sell-out and re-entry', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '证券', type: 'brokerage'),
      );
      final holdingId = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '测试ETF',
          assetType: AssetType.etf.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh510300'),
          quantity: const Value(50),
          costPrice: const Value(10),
          latestPrice: const Value(10),
          purchaseDate: Value(DateTime(2026, 1, 1)),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(holdingId),
          type: TransactionType.buy.storageName,
          quantity: const Value(100),
          price: const Value(10),
          amount: 1000,
          occurredAt: DateTime(2026, 1, 1),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(holdingId),
          type: TransactionType.sell.storageName,
          quantity: const Value(100),
          price: const Value(11),
          amount: 1100,
          occurredAt: DateTime(2026, 1, 2),
        ),
      );
      await dao.createTransaction(
        TransactionsCompanion.insert(
          accountId: accId,
          holdingId: Value(holdingId),
          type: TransactionType.buy.storageName,
          quantity: const Value(50),
          price: const Value(10),
          amount: 500,
          occurredAt: DateTime(2026, 1, 4),
        ),
      );

      final service = ProductEarningsService(
        dao,
        sources: {
          MarketSource.sina: _FakeHistorySource({
            '2026-01-01': 10.0,
            '2026-01-02': 11.0,
            '2026-01-03': 10.0,
            '2026-01-04': 10.0,
          }),
        },
      );
      final products = await service.compute(
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 1, 4),
      );
      const calc = ProductEarningsCalculator();
      final jan = calc.monthOf(products.single, 2026, 1);
      // Realized +100 on Jan 2 must not be erased when re-entering on Jan 4.
      expect(jan.profit, closeTo(100, 1e-9));
    });
  });

  group('UI widget and dialog fixes', () {
    testWidgets('InvestedProfitField preserves explicit 0 principal on balance edit', (
      tester,
    ) async {
      final amount = ValueNotifier<double>(500);
      addTearDown(amount.dispose);
      double? lastInvested = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InvestedProfitField(
              amount: amount,
              initialInvested: 0,
              onChanged: (v) => lastInvested = v,
            ),
          ),
        ),
      );

      final investedField = tester.widget<TextField>(
        find.widgetWithText(TextField, '累计投入'),
      );
      final profitField = tester.widget<TextField>(
        find.widgetWithText(TextField, '当前收益'),
      );
      expect(investedField.controller!.text, '0');
      expect(profitField.controller!.text, '500');

      amount.value = 600;
      await tester.pump();
      expect(lastInvested, 0);
      expect(profitField.controller!.text, '600');
    });

    testWidgets('PurchaseDateField clamps out-of-range dates before opening picker', (
      tester,
    ) async {
      final date = ValueNotifier<DateTime?>(DateTime(2099, 1, 1));
      addTearDown(date.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PurchaseDateField(value: date)),
        ),
      );
      // Typing 10000 days pushes value before year 2000; tapping picker must not crash.
      await tester.enterText(find.byType(TextField), '10000');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.calendar_today_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('Cancel').first);
      await tester.pumpAndSettle();
    });

    testWidgets('KlineChart guards details.scale == 0 without throwing', (
      tester,
    ) async {
      final bars = [
        for (var i = 0; i < 30; i++)
          CandleBar(
            date: DateTime(2026, 1, 1).add(Duration(days: i)),
            open: 10,
            high: 11,
            low: 9,
            close: 10.5,
            volume: 1000,
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 400, child: KlineChart(bars: bars)),
          ),
        ),
      );
      final detector = tester.widget<GestureDetector>(
        find.byType(GestureDetector).first,
      );
      detector.onScaleStart?.call(ScaleStartDetails());
      expect(
        () => detector.onScaleUpdate?.call(ScaleUpdateDetails(scale: 0.0)),
        returnsNormally,
      );
    });

    testWidgets('showEditHoldingDialog handles unknown riskLevel, round-trip switch, currency warning, and FX guard', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '主账户', type: 'general'),
      );
      final id = await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '股票A',
          assetType: AssetType.stock.storageName,
          marketSource: const Value('sina'),
          symbol: const Value('sh600519'),
          quantity: const Value(100),
          costPrice: const Value(10),
          latestPrice: const Value(12),
          riskLevel: const Value('R2'), // legacy/unknown risk level
        ),
      );
      final holding = (await dao.getHolding(id))!;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            cnyRatesProvider.overrideWith((ref) async => {'USD': 7.2}),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: FilledButton(
                  onPressed: () => showEditHoldingDialog(context, ref, holding),
                  child: const Text('编辑'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();

      // Round-trip switch: stock (100, 10, 12) -> bankDeposit -> stock.
      await tester.tap(find.byType(DropdownButtonFormField<AssetType>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('银行存款').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byType(DropdownButtonFormField<AssetType>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('股票').last);
      await tester.pumpAndSettle();

      final qtyField = tester.widget<TextField>(
        find.widgetWithText(TextField, '数量 / 份额 / 克数'),
      );
      final costField = tester.widget<TextField>(
        find.widgetWithText(TextField, '成本单价'),
      );
      final priceField = tester.widget<TextField>(
        find.widgetWithText(TextField, '最新单价'),
      );
      final qty = double.parse(qtyField.controller!.text);
      final cost = double.parse(costField.controller!.text);
      final price = double.parse(priceField.controller!.text);
      // Market value (1200) and total cost (1000) are preserved.
      expect(qty * price, closeTo(1200, 1e-3));
      expect(qty * cost, closeTo(1000, 1e-1));

      // Typing a different currency immediately reveals the currency warning.
      await tester.enterText(
        find.widgetWithText(TextField, '币种 (ISO 代码)'),
        'USD',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('仅切换币种标签'), findsOneWidget);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));

      final saved = (await dao.getHolding(id))!;
      // Untouched unknown riskLevel is preserved without crashing.
      expect(saved.riskLevel, 'R2');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    testWidgets('showRebuildHistoryDialog survives trigger widget unmount', (
      tester,
    ) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final showTrigger = ValueNotifier<bool>(true);
      addTearDown(showTrigger.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            marketServiceProvider.overrideWithValue(_FakeMarketService(dao)),
            historyBackfillServiceProvider.overrideWithValue(
              _FakeBackfillService(
                dao,
                onBackfill: () => showTrigger.value = false,
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: showTrigger,
                builder: (_, visible, _) => visible
                    ? Consumer(
                        builder: (context, ref, _) => FilledButton(
                          onPressed: () =>
                              showRebuildHistoryDialog(context, ref),
                          child: const Text('重建'),
                        ),
                      )
                    : const Text('已修复'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('重建'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始重建'));
      await tester.pumpAndSettle();

      expect(find.text('已修复'), findsOneWidget);
      expect(find.text('历史快照已重建'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });

    test('liabilityTotalOf uses nativeHoldingValueOf consistently', () {
      final legacyLiability = HoldingRow(
        id: 1,
        accountId: 1,
        name: '房贷',
        assetType: AssetType.liability.storageName,
        marketSource: 'manual',
        symbol: null,
        quantity: 1,
        costPrice: 1,
        costRecorded: true,
        latestPrice: 50000,
        currency: 'CNY',
        purchaseDate: null,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        costFxRate: null,
        riskLevel: null,
        note: null,
        archived: false,
      );
      expect(liabilityTotalOf([legacyLiability], const {}), 50000);
    });

    testWidgets('InstrumentDetailPage hides manual price update on liability and avoids +- sign', (
      tester,
    ) async {
      final liability = HoldingRow(
        id: 1,
        accountId: 1,
        name: '信用卡',
        assetType: AssetType.liability.storageName,
        marketSource: 'manual',
        symbol: null,
        quantity: 3000,
        costPrice: 1,
        costRecorded: true,
        latestPrice: 1,
        currency: 'CNY',
        purchaseDate: DateTime(2026, 1, 1),
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        costFxRate: null,
        riskLevel: null,
        note: null,
        archived: false,
      );
      final zeroCostLoss = HoldingRow(
        id: 2,
        accountId: 1,
        name: '零本金负余额',
        assetType: AssetType.cash.storageName,
        marketSource: 'manual',
        symbol: null,
        quantity: -50,
        costPrice: 0,
        costRecorded: true,
        latestPrice: 1,
        currency: 'CNY',
        purchaseDate: DateTime(2026, 1, 1),
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        costFxRate: null,
        riskLevel: null,
        note: null,
        archived: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hideAmountsProvider.overrideWith((ref) => false),
            holdingsProvider.overrideWith(
              (ref) => Stream.value([liability, zeroCostLoss]),
            ),
            accountsProvider.overrideWith((ref) => Stream.value(const [])),
            transactionsProvider.overrideWith((ref) => Stream.value(const [])),
            snapshotsProvider.overrideWith((ref) => Stream.value(const [])),
            cnyRatesProvider.overrideWith((ref) async => const {}),
            priceCacheProvider.overrideWith((ref) async => {}),
          ],
          child: MaterialApp(
            home: InstrumentDetailPage(
              instrumentKey: instrumentKeyForHolding(liability),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('更新单价'), findsNothing);
      expect(find.text('更新净值'), findsNothing);
      expect(find.text('K线 / 分时'), findsNothing);
      expect(find.textContaining('+-'), findsNothing);
    });
  });

  group('Auto product name lookup feature', () {
    test('resolves off-exchange funds (Eastmoney fallback), HK, US, bonds, gold, FX, and crypto', () async {
      final source = SecuritySearchSource(
        client: MockClient((request) async {
          if (request.url.host == 'fundmobapi.eastmoney.com') {
            final code = request.url.queryParameters['FCODES'];
            if (code == '630002' || code == '110022' || code == '400030') {
              final names = {
                '630002': '华商盛世成长混合',
                '110022': '易方达消费行业股票',
                '400030': '东方添益债券',
              };
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'Datas': [
                      {'FCODE': code, 'SHORTNAME': names[code]},
                    ],
                  }),
                ),
                200,
              );
            }
            return http.Response('{"Datas":[]}', 200);
          }
          if (request.url.host == 'api.coingecko.com') {
            return http.Response(
              jsonEncode({
                'coins': [
                  {'id': 'pepe', 'name': 'Pepe', 'symbol': 'PEPE'},
                ],
              }),
              200,
            );
          }
          final q = request.url.queryParameters['q'];
          final rows = switch (q) {
            '00700' => [
              ['hk', '00700', '腾讯控股', '', 'GP'],
            ],
            'AAPL' => [
              ['us', 'AAPL.OQ', '苹果', '', 'GP'],
            ],
            '019742' => [
              ['sh', '019742', '24国债09', '', 'ZQ-GZ'],
            ],
            _ => <List<String>>[],
          };
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'code': 0,
                'data': {'stock': rows},
              }),
            ),
            200,
          );
        }),
      );
      addTearDown(source.close);

      // Off-exchange funds fall back to Eastmoney when Tencent smartbox misses them.
      expect(await source.holdingName(AssetType.mutualFund, '630002'), '华商盛世成长混合');
      expect(await source.holdingName(AssetType.mutualFund, '110022'), '易方达消费行业股票');
      // HK & US stocks.
      expect(await source.holdingName(AssetType.stock, 'hk00700'), '腾讯控股');
      expect(await source.holdingName(AssetType.stock, '00700'), '腾讯控股');
      expect(await source.holdingName(AssetType.stock, 'usAAPL'), '苹果');
      expect(await source.holdingName(AssetType.stock, 'AAPL'), '苹果');
      // Exchange bond + bond fund fallback.
      expect(await source.holdingName(AssetType.bond, '019742'), '24国债09');
      expect(await source.holdingName(AssetType.bond, '400030'), '东方添益债券');
      // Instant local names (gold, FX bank wealth, popular crypto) + CoinGecko fallback.
      expect(await source.holdingName(AssetType.gold, 'AU99.99'), goldQuoteName);
      expect(await source.holdingName(AssetType.bankWealth, 'USD'), '美元理财');
      expect(await source.holdingName(AssetType.crypto, 'bitcoin'), '比特币 (BTC)');
      expect(await source.holdingName(AssetType.crypto, 'pepe'), 'Pepe (PEPE)');
    });

    testWidgets('HoldingSymbolLookupField suggests name chip on edit and fills on tap', (
      tester,
    ) async {
      final source = SecuritySearchSource(
        client: MockClient((request) async {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'code': 0,
                'data': {
                  'stock': [
                    ['sh', '518880', '黄金ETF', '', 'ETF'],
                  ],
                },
              }),
            ),
            200,
          );
        }),
      );
      addTearDown(source.close);
      final symbolCtrl = TextEditingController();
      final nameCtrl = TextEditingController(text: '旧名称');
      addTearDown(symbolCtrl.dispose);
      addTearDown(nameCtrl.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HoldingSymbolLookupField(
              type: AssetType.etf,
              symbol: symbolCtrl,
              name: nameCtrl,
              source: source,
            ),
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), '518880');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Custom name is not silently overwritten; a suggestion chip is shown.
      expect(nameCtrl.text, '旧名称');
      final chip = find.text('识别到「黄金ETF」· 点击填入');
      expect(chip, findsOneWidget);

      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(nameCtrl.text, '黄金ETF');
      expect(chip, findsNothing);
    });
  });
}
