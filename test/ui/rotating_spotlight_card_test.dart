import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/earnings_breakdown.dart';
import 'package:asset_tracker/domain/product_monthly_earnings.dart';
import 'package:asset_tracker/ui/components/rotating_spotlight_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

HoldingRow _holding({
  required int id,
  required String name,
  required AssetType type,
  required double quantity,
  required double costPrice,
  required double latestPrice,
}) => HoldingRow(
  id: id,
  accountId: 1,
  name: name,
  assetType: type.storageName,
  marketSource: MarketSource.sina.storageName,
  quantity: quantity,
  costPrice: costPrice,
  costRecorded: true,
  latestPrice: latestPrice,
  costFxRate: 1,
  currency: 'CNY',
  archived: false,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 12, 1),
);

void main() {
  testWidgets('聚焦卡展示今日最佳/今日最差/本月最佳且去掉无用提示面', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final preceding = DateTime(now.year, now.month, 0);
    String day(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final container = ProviderContainer(
      overrides: [
        hideAmountsProvider.overrideWith((ref) => false),
        spotlightHoldMsProvider.overrideWith((ref) => Stream.value(2300)),
        holdingsProvider.overrideWith((ref) => Stream.value(const <HoldingRow>[])),
        cnyRatesProvider.overrideWith((ref) async => const <String, double>{'CNY': 1.0}),
        dailyEarningsProvider.overrideWith((ref) => const []),
        earningsBreakdownProvider(today).overrideWith(
          (ref) => const EarningsBreakdown(
            date: '',
            verified: true,
            rows: [
              HoldingDayEarning(
                holdingId: 1,
                name: '现金',
                type: AssetType.cash,
                value: 5000,
                profit: 0,
              ),
              HoldingDayEarning(
                holdingId: 2,
                name: '测试ETF',
                type: AssetType.etf,
                value: 4590,
                profit: -10,
              ),
              HoldingDayEarning(
                holdingId: 3,
                name: '测试股票',
                type: AssetType.stock,
                value: 1100,
                profit: 20,
              ),
            ],
          ),
        ),
        productEarningsProvider(today.year).overrideWith(
          (ref) => [
            ProductEarnings(
              name: '月度产品',
              type: AssetType.etf,
              closed: false,
              daily: [
                (date: day(preceding), value: 1000, cost: 1000),
                (date: day(today), value: 1105, cost: 1000),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: RotatingSpotlightCard())),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('资产聚焦'), findsNothing);
    expect(find.text('现金'), findsNothing);
    expect(find.text('今日最佳'), findsOneWidget);
    expect(find.text('今日最差'), findsOneWidget);
    expect(find.text('本月最佳'), findsOneWidget);
    expect(find.text('测试ETF'), findsOneWidget);
    expect(find.text('-10.00'), findsOneWidget);
    expect(find.text('测试股票'), findsOneWidget);
    expect(find.text('+20.00'), findsOneWidget);
    expect(find.text('月度产品'), findsOneWidget);
    expect(find.text('+105.00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('手机窄屏三项平滑滚动轮换且支持隐藏金额遮罩', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final container = ProviderContainer(
      overrides: [
        spotlightHoldMsProvider.overrideWith((ref) => Stream.value(2300)),
        holdingsProvider.overrideWith((ref) => Stream.value(const <HoldingRow>[])),
        cnyRatesProvider.overrideWith((ref) async => const <String, double>{'CNY': 1.0}),
        dailyEarningsProvider.overrideWith((ref) => const []),
        earningsBreakdownProvider(today).overrideWith(
          (ref) => const EarningsBreakdown(
            date: '',
            verified: true,
            rows: [
              HoldingDayEarning(
                holdingId: 1,
                name: '测试股票',
                type: AssetType.stock,
                value: 1100,
                profit: 100,
              ),
            ],
          ),
        ),
        productEarningsProvider(
          today.year,
        ).overrideWith((ref) => const <ProductEarnings>[]),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(width: 340, child: RotatingSpotlightCard()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(AnimatedSwitcher), findsOneWidget);
    expect(find.text('今日最佳'), findsOneWidget);
    expect(find.text('资产聚焦'), findsNothing);
    expect(find.text(Formats.masked()), findsWidgets, reason: '隐藏态应显示遮罩');
    expect(find.text('+100.00'), findsNothing, reason: '隐藏态不得出现具体金额');

    container.read(hideAmountsProvider.notifier).state = false;
    await tester.pump();
    expect(find.text('+100.00'), findsWidgets, reason: '显示态应给出真实金额');
    expect(find.text(Formats.masked()), findsNothing);

    // Advance one cycle -> rolls to 今日最差, then 本月最佳, then wraps back to 今日最佳.
    await tester.pump(const Duration(milliseconds: 2400));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('今日最差'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2400));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('本月最佳'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2400));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('今日最佳'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('休市或当日无涨跌时自动补位累计最赚与最大仓位', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final container = ProviderContainer(
      overrides: [
        hideAmountsProvider.overrideWith((ref) => false),
        spotlightHoldMsProvider.overrideWith((ref) => Stream.value(2300)),
        dailyEarningsProvider.overrideWith((ref) => const []),
        earningsBreakdownProvider(
          today,
        ).overrideWith((ref) => const EarningsBreakdown(date: '', rows: [])),
        productEarningsProvider(
          today.year,
        ).overrideWith((ref) => const <ProductEarnings>[]),
        cnyRatesProvider.overrideWith((ref) async => const <String, double>{'CNY': 1.0}),
        holdingsProvider.overrideWith(
          (ref) => Stream.value([
            _holding(
              id: 1,
              name: '黄金ETF',
              type: AssetType.etf,
              quantity: 1000,
              costPrice: 5.0,
              latestPrice: 6.2,
            ),
            _holding(
              id: 2,
              name: '红利低波',
              type: AssetType.stock,
              quantity: 10000,
              costPrice: 1.0,
              latestPrice: 1.05,
            ),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: RotatingSpotlightCard())),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('本月最佳'), findsOneWidget);
    expect(find.text('累计最赚'), findsOneWidget);
    expect(find.text('最大仓位'), findsOneWidget);
    expect(find.text('黄金ETF'), findsOneWidget);
    expect(find.text('红利低波'), findsOneWidget);
    expect(find.text('+1,200.00'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
