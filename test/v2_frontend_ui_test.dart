import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/app/theme.dart';
import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/market_session.dart';
import 'package:asset_tracker/core/ui_prefs.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/credit_card_cycle.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/domain/portfolio_calculator.dart';
import 'package:asset_tracker/domain/target_allocation.dart';
import 'package:asset_tracker/services/market/global_quote_source.dart';
import 'package:asset_tracker/ui/components/asset_overview_card.dart';
import 'package:asset_tracker/ui/components/transaction_tile.dart';
import 'package:asset_tracker/ui/pages/assets/assets_page.dart';
import 'package:asset_tracker/ui/pages/assets/balance_calibration_sheet.dart';
import 'package:asset_tracker/ui/pages/assets/instrument_detail_page.dart';
import 'package:asset_tracker/ui/pages/assets/quick_record_sheet.dart';
import 'package:asset_tracker/ui/pages/markets/markets_page.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_page.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_widgets.dart';
import 'package:asset_tracker/ui/pages/review/review_page.dart';
import 'package:asset_tracker/ui/tokens.dart';

const _sampleGlobalQuotes = [
  GlobalQuote(
    code: 'sh000001',
    name: '上证指数',
    group: 'A股',
    price: 3350.25,
    change: 18.4,
    changePct: 0.0055,
  ),
  GlobalQuote(
    code: 'gb_ixic',
    name: '纳斯达克',
    group: '欧美',
    price: 19450.10,
    change: 120.5,
    changePct: 0.0062,
  ),
  GlobalQuote(
    code: 'hf_XAU',
    name: '伦敦金',
    group: '大宗商品',
    price: 2680.50,
    change: -12.3,
    changePct: -0.0046,
    unit: '美元/盎司',
  ),
  GlobalQuote(
    code: 'fx_susdcny',
    name: '美元人民币',
    group: '货币',
    price: 7.2450,
    change: 0.008,
    changePct: 0.0011,
    fxSymbol: 'USD',
  ),
  GlobalQuote(
    code: 'rt_hkHSI',
    name: '恒生指数',
    group: '亚太',
    price: 20400.0,
    change: 210.0,
    changePct: 0.0104,
  ),
  GlobalQuote(
    code: 'rt_hkHSTECH',
    name: '恒生科技',
    group: '亚太',
    price: 4620.0,
    change: 82.0,
    changePct: 0.0181,
  ),
  GlobalQuote(
    code: 'b_KOSPI',
    name: '韩国KOSPI',
    group: '亚太',
    price: 2510.2,
    change: -14.5,
    changePct: -0.0057,
  ),
  GlobalQuote(
    code: 'b_TWSE',
    name: '台湾加权',
    group: '亚太',
    price: 22950.0,
    change: 110.0,
    changePct: 0.0048,
  ),
  GlobalQuote(
    code: 'b_SENSEX',
    name: '印度Sensex',
    group: '亚太',
    price: 79850.0,
    change: 240.0,
    changePct: 0.003,
  ),
];

void main() {
  test('all 5 presets have harmonized bank-card gradients and warm cocoa accent', () {
    for (final preset in AppColorPreset.values) {
      final p = AppPalette.forPreset(preset);
      expect(p.cardBg1, isNot(equals(p.cardBg3)));
      expect(p.cardText1, isNot(equals(p.cardBg2)));
    }
    final cocoa = AppPalette.forPreset(AppColorPreset.cocoaMoonlight);
    // Warm champagne accent (red channel clearly dominates blue channel — no cold blue).
    expect(cocoa.accent.r, greaterThan(cocoa.accent.b));
    expect(cocoa.trendFrom.r, greaterThan(cocoa.trendFrom.b));
  });

  testWidgets('AssetOverviewCard settles cleanly across all 5 presets without calendar icon', (
    tester,
  ) async {
    for (final preset in AppColorPreset.values) {
      var hidden = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.forPreset(preset),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: AssetOverviewCard(
                totalAssets: 520000,
                totalLiabilities: 20000,
                netWorth: 500000,
                todayProfit: 1820.5,
                todayPct: 0.0036,
                hidden: hidden,
                onToggleHidden: () => hidden = !hidden,
                onOpenEarnings: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('净资产'), findsOneWidget);
      expect(find.byTooltip('隐藏金额'), findsOneWidget);
      expect(find.byIcon(Icons.calendar_month_outlined), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('AssetsPage merges cross-account instruments and keeps accounts clean without operating switches', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);

    final acc1 = await dao.createAccount(
      AccountsCompanion.insert(name: '华泰证券', type: 'general'),
    );
    final acc2 = await dao.createAccount(
      AccountsCompanion.insert(name: '招商银行', type: 'bank'),
    );

    // Same ETF held across two accounts -> merged into one canonical instrument.
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc1,
        name: '黄金ETF',
        assetType: 'etf',
        symbol: const Value('sh518880'),
        quantity: const Value(1000),
        costPrice: const Value(8.5),
        latestPrice: const Value(8.9),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc2,
        name: '黄金ETF',
        assetType: 'etf',
        symbol: const Value('sh518880'),
        quantity: const Value(500),
        costPrice: const Value(8.65),
        latestPrice: const Value(8.9),
      ),
    );
    // Closed holding -> placed inside collapsible closed section.
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc1,
        name: '已清仓旧基金',
        assetType: 'mutual_fund',
        symbol: const Value('000001'),
        quantity: const Value(0),
        costPrice: const Value(1.0),
        latestPrice: const Value(1.1),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          cnyRatesProvider.overrideWith((_) async => const {'CNY': 1.0}),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const AssetsPage()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // Default tab is 账户: clean native account list with no operating switches.
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('日常收支'), findsNothing);

    // Switch to 标的 tab: cross-account merged instruments.
    await tester.tap(find.text('标的'));
    await tester.pumpAndSettle();
    expect(find.text('黄金ETF'), findsOneWidget);
    expect(find.text('2 账户合并'), findsOneWidget);
    // Tap merged instrument to open InstrumentDetailPage.
    await tester.tap(find.text('黄金ETF'));
    await tester.pumpAndSettle();
    expect(find.byType(InstrumentDetailPage), findsOneWidget);
    expect(find.text('账户分布 (2)'), findsOneWidget);
    expect(find.text('华泰证券'), findsOneWidget);
    expect(find.text('招商银行'), findsOneWidget);

    Navigator.of(tester.element(find.byType(InstrumentDetailPage))).pop();
    await tester.pumpAndSettle();

    // Switch to 流水 tab: full embedded transactions view renders inline.
    await tester.tap(find.text('流水'));
    await tester.pumpAndSettle();
    expect(find.textContaining('条流水'), findsOneWidget);

    expect(tester.takeException(), isNull);
    await db.close();
    await tester.pump();
  });

  testWidgets('BalanceCalibrationSheet calibrates balances and TransactionTile renders signed delta', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);

    final bankAcc = await dao.createAccount(
      AccountsCompanion.insert(
        name: '支付宝',
        type: 'general',
      ),
    );
    final depositId = await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: bankAcc,
        name: '余额宝',
        assetType: 'liquid_wealth',
        quantity: const Value(10000),
        costPrice: const Value(10000),
        latestPrice: const Value(1),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          cnyRatesProvider.overrideWith((_) async => const {'CNY': 1.0}),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showBalanceCalibrationSheet(context),
                child: const Text('打开校准'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('打开校准'));
    await tester.pumpAndSettle();
    expect(find.text('批量余额校准（对账模式）'), findsOneWidget);
    expect(find.textContaining('余额宝'), findsOneWidget);

    // Decreasing liquid wealth auto-selects 日常收支 (no fake investment loss).
    await tester.enterText(find.byType(TextField).first, '8500');
    await tester.pump();
    expect(find.textContaining('日常收支：同步调本金'), findsOneWidget);

    // Increasing liquid wealth auto-selects 结息/收益, and user can toggle to 日常收支 per transaction.
    await tester.enterText(find.byType(TextField).first, '12500');
    await tester.pump();
    expect(find.textContaining('+2,500.00'), findsWidgets);
    expect(find.textContaining('结息/交易摩擦：本金不变'), findsOneWidget);
    await tester.tap(find.text('日常收支'));
    await tester.pump();
    expect(find.textContaining('日常收支：同步调本金'), findsOneWidget);

    await tester.tap(find.text('确认校准'));
    await tester.pumpAndSettle();

    final updated = await dao.getHolding(depositId);
    expect(updated?.quantity, closeTo(12500, 1e-6));
    expect(updated?.costPrice, closeTo(12500, 1e-6));

    final txns = await dao.getTransactions();
    expect(txns, hasLength(1));
    expect(txns.first.type, TransactionType.calibration.storageName);
    expect(txns.first.quantity, closeTo(2500, 1e-6));
    expect(txns.first.costMoved, isTrue);

    // Verify TransactionTile shows '+' for positive calibration delta.
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('calibration-tile-scope'),
        overrides: [
          databaseProvider.overrideWithValue(db),
          hideAmountsProvider.overrideWith((_) => false),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(body: TransactionTile(txn: txns.first)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('+¥2,500.00'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await db.close();
    await tester.pump();
  });

  testWidgets('QuickRecordSheet renders 4 actions cleanly at 360x640', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => ElevatedButton(
                onPressed: () => showQuickRecordSheet(context, ref),
                child: const Text('触发记一笔'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('触发记一笔'));
    await tester.pumpAndSettle();
    expect(find.text('买入 / 卖出'), findsOneWidget);
    expect(find.text('余额校准'), findsOneWidget);
    expect(find.text('转账 / 还款'), findsOneWidget);
    expect(find.text('新增持仓'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await db.close();
    await tester.pump();
  });

  testWidgets('MarketsPage pins 4 macro cards, hides stars, cycles pill mode, and lists Asia-Pacific', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    final acc = await dao.createAccount(
      AccountsCompanion.insert(name: '证券', type: 'general'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc,
        name: '黄金ETF',
        assetType: 'etf',
        symbol: const Value('sh518880'),
        quantity: const Value(100),
        costPrice: const Value(8.0),
        latestPrice: const Value(8.8),
      ),
    );
    // Non-exchange-traded assets must be excluded from MarketsPage held list.
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc,
        name: '招银稳健理财',
        assetType: 'bank_wealth',
        marketSource: const Value('manual'),
        quantity: const Value(10000),
        costPrice: const Value(1.0),
        latestPrice: const Value(1.02),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc,
        name: '易方达场外基金',
        assetType: 'mutual_fund',
        symbol: const Value('110011'),
        marketSource: const Value('eastmoney'),
        quantity: const Value(500),
        costPrice: const Value(2.0),
        latestPrice: const Value(2.1),
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc,
        name: '银行积存金',
        assetType: 'gold',
        quantity: const Value(10),
        costPrice: const Value(550),
        latestPrice: const Value(610),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          quotesProvider.overrideWith((_) async => _sampleGlobalQuotes),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const MarketsPage()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // Core 4 macro cards pinned on 自选与持仓 tab
    expect(find.text('上证指数'), findsOneWidget);
    expect(find.text('纳斯达克'), findsOneWidget);
    expect(find.text('伦敦金'), findsOneWidget);
    expect(find.text('美元人民币'), findsOneWidget);

    // No yellow stars on list rows
    expect(find.byIcon(Icons.star), findsNothing);
    expect(find.byIcon(Icons.star_border), findsNothing);

    // Exchange-traded holding visible; OTC/bank wealth/gold excluded
    expect(find.text('黄金ETF'), findsOneWidget);
    expect(find.text('招银稳健理财'), findsNothing);
    expect(find.text('易方达场外基金'), findsNothing);
    expect(find.text('银行积存金'), findsNothing);
    expect(find.text('今日涨跌%'), findsOneWidget);
    await tester.tap(find.text('今日涨跌%'));
    await tester.pump();
    expect(find.text('今日涨跌额'), findsOneWidget);
    await tester.tap(find.text('今日涨跌额'));
    await tester.pump();
    expect(find.text('距成本价%'), findsOneWidget);
    expect(find.text('+10.00%'), findsOneWidget);

    // Switch to 全球大盘 -> 亚太 shows all expanded benchmarks
    await tester.tap(find.text('全球大盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('亚太').first);
    await tester.pumpAndSettle();
    expect(find.text('恒生科技'), findsOneWidget);
    expect(find.text('韩国KOSPI'), findsOneWidget);
    expect(find.text('台湾加权'), findsOneWidget);
    expect(find.text('印度Sensex'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await db.close();
    await tester.pump();
  });

  testWidgets('ReviewPage switches across all 3 tabs cleanly', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          historySyncProvider.overrideWith((_) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.forPreset(AppColorPreset.cocoaMoonlight),
          home: const ReviewPage(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('组合绩效'), findsOneWidget);

    await tester.tap(find.text('账户健康度'));
    await tester.pumpAndSettle();
    expect(find.text('账户健康度体检'), findsOneWidget);

    await tester.tap(find.text('AI 投顾'));
    await tester.pumpAndSettle();
    expect(find.text('模型设置'), findsOneWidget);
    expect(find.text('进入 AI 投资分析与对话'), findsNothing);
    expect(tester.takeException(), isNull);

    await db.close();
    await tester.pump();
  });

  testWidgets('AllocationCard never overflows at 360px, 415px, or 460px with 4-char categories', (
    tester,
  ) async {
    for (final width in [360.0, 415.0, 460.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1.0;

      final db = AppDatabase(NativeDatabase.memory());
      final dao = AssetDao(db);
      final acc = await dao.createAccount(
        AccountsCompanion.insert(name: '综合账户', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '招银理财',
          assetType: 'bank_wealth',
          quantity: const Value(500000),
          costPrice: const Value(1.0),
          latestPrice: const Value(1.02),
        ),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: acc,
          name: '黄金ETF',
          assetType: 'etf',
          categoryOverride: const Value('gold'),
          quantity: const Value(10000),
          costPrice: const Value(8.0),
          latestPrice: const Value(8.8),
        ),
      );
      await dao.setSetting(
        'target_allocation_v1',
        '{"bank_wealth":30,"gold":20,"equity":50}',
      );

      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey('alloc-$width'),
          overrides: [
            databaseProvider.overrideWithValue(db),
            historySyncProvider.overrideWith((_) async => null),
            cnyRatesProvider.overrideWith((_) async => const {'CNY': 1.0}),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const PortfolioPage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: 'overflow at width $width');
      await db.close();
      await tester.pump();
    }
    tester.view.reset();
  });

  test('hasActiveMarketForHoldings covers A-share, HK, US, gold and 24/7 crypto', () {
    // 2026-12-10 is Thursday.
    // 10:00 Beijing = 02:00 UTC (A-share open)
    expect(
      hasActiveMarketForHoldings(DateTime.utc(2026, 12, 10, 2, 0), const []),
      isTrue,
    );
    // 15:30 Beijing = 07:30 UTC (A-share closed, HK open until 16:00)
    expect(
      hasActiveMarketForHoldings(DateTime.utc(2026, 12, 10, 7, 30), const [
        (source: MarketSource.sina, symbol: 'sh518880', currency: 'CNY'),
      ]),
      isFalse,
    );
    expect(
      hasActiveMarketForHoldings(DateTime.utc(2026, 12, 10, 7, 30), const [
        (source: MarketSource.sina, symbol: 'hk00700', currency: 'HKD'),
      ]),
      isTrue,
    );
    // 23:00 Beijing = 15:00 UTC (10:00 EST: US open)
    expect(
      hasActiveMarketForHoldings(DateTime.utc(2026, 12, 10, 15, 0), const [
        (source: MarketSource.sina, symbol: 'usAAPL', currency: 'USD'),
      ]),
      isTrue,
    );
    // Saturday (2026-12-12): gold closed, crypto still live 24/7.
    expect(
      hasActiveMarketForHoldings(DateTime.utc(2026, 12, 12, 10, 0), const [
        (source: MarketSource.sge, symbol: 'AU9999', currency: 'CNY'),
      ]),
      isFalse,
    );
    expect(
      hasActiveMarketForHoldings(DateTime.utc(2026, 12, 12, 10, 0), const [
        (source: MarketSource.coingecko, symbol: 'bitcoin', currency: 'USD'),
      ]),
      isTrue,
    );
  });

  test('liveTodayPriceDelta tracks pure market price move and ignores cash/manual', () {
    final snapshot = SnapshotRow(
      date: '2026-12-10',
      currency: 'CNY',
      totalValue: 18500,
      totalCost: 18000,
      liabilities: 0,
      holdingValues: encodeHoldingValues(const [
        DayHoldingValue(
          holdingId: 1,
          name: '黄金ETF',
          type: AssetType.etf,
          value: 8500,
          cost: 8000,
          liability: false,
        ),
        DayHoldingValue(
          holdingId: 2,
          name: '活期现金',
          type: AssetType.cash,
          value: 10000,
          cost: 10000,
          liability: false,
        ),
      ]),
      createdAt: DateTime(2026, 12, 10, 9, 30),
    );
    final holdings = [
      HoldingRow(
        id: 1,
        accountId: 1,
        name: '黄金ETF',
        assetType: AssetType.etf.storageName,
        marketSource: MarketSource.sina.storageName,
        symbol: 'sh518880',
        quantity: 1000,
        costPrice: 8.0,
        costRecorded: true,
        latestPrice: 8.62, // +120 live move vs 8500 snapshot
        costFxRate: 1,
        currency: 'CNY',
        archived: false,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 12, 10, 9, 31),
      ),
      HoldingRow(
        id: 2,
        accountId: 1,
        name: '活期现金',
        assetType: AssetType.cash.storageName,
        marketSource: MarketSource.manual.storageName,
        quantity: 20000, // +10,000 cash deposit must NOT count as live P&L
        costPrice: 1,
        costRecorded: true,
        latestPrice: 1,
        costFxRate: 1,
        currency: 'CNY',
        archived: false,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 12, 10, 9, 31),
      ),
    ];

    final delta = liveTodayPriceDelta(
      todaySnapshot: snapshot,
      holdings: holdings,
      cnyRates: const {'CNY': 1.0},
    );
    expect(delta, closeTo(120.0, 0.001));
  });

  testWidgets('AllocationCard hides target columns when unset and updates donut center on row tap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(415, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const summary = PortfolioSummary(
      totalAssets: 100000,
      totalLiabilities: 0,
      totalCost: 90000,
      todayChange: 0,
      todayChangePct: 0,
      breakdown: [
        TypeBreakdown(type: AssetType.etf, marketValue: 60000, cost: 55000),
        TypeBreakdown(type: AssetType.gold, marketValue: 40000, cost: 35000),
      ],
      categoryBreakdown: [
        CategoryBreakdown(
          category: AssetCategory.equity,
          marketValue: 60000,
          cost: 55000,
        ),
        CategoryBreakdown(
          category: AssetCategory.gold,
          marketValue: 40000,
          cost: 35000,
        ),
      ],
    );

    final container = ProviderContainer(
      overrides: [
        hideAmountsProvider.overrideWith((ref) => false),
        targetAllocationProvider.overrideWith(
          (ref) async => const <AssetCategory, double>{},
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: AllocationCard(summary: summary)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No target plan set -> empty 目标 / 偏离 columns must be hidden.
    expect(find.text('目标'), findsNothing);
    expect(find.text('偏离'), findsNothing);
    expect(find.text('2 类'), findsOneWidget);

    // Tapping a category row highlights it and displays its % inside the donut center.
    await tester.tap(find.text('黄金'));
    await tester.pumpAndSettle();
    expect(find.text('40.00%'), findsOneWidget);
    expect(find.text('2 类'), findsNothing);

    // Tapping the same category again resets back to default summary center.
    await tester.tap(find.text('黄金').last);
    await tester.pumpAndSettle();
    expect(find.text('2 类'), findsOneWidget);
    expect(find.text('查看收益'), findsNothing);
    expect(find.text('调整目标'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('maxAllocationDeviation computes accurate percentage-point drift in 0-100 units', () {
    final dev = maxAllocationDeviation(
      categoryValues: const {
        AssetCategory.equity: 42000,
        AssetCategory.gold: 18000,
        AssetCategory.cash: 40000,
      },
      totalAssets: 100000,
      plan: const {
        AssetCategory.equity: 50,
        AssetCategory.gold: 20,
        AssetCategory.cash: 30,
      },
    );
    expect(dev, isNotNull);
    expect(dev!.category, AssetCategory.cash);
    expect(dev.devPp, 10); // 40% - 30% = +10 pp (not -2960 pp!)
  });

  test('parseRepaymentDay and nextMonthlyDueDate detect upcoming credit card bills', () {
    expect(parseRepaymentDay('招行白金卡，每月15日还款'), 15);
    expect(parseRepaymentDay('还款日：28号'), 28);
    expect(parseRepaymentDay('5号还款'), 5);
    expect(parseRepaymentDay('普通备用金'), isNull);

    expect(
      nextMonthlyDueDate(DateTime(2026, 12, 10), 12),
      DateTime(2026, 12, 12),
    );
    expect(
      nextMonthlyDueDate(DateTime(2026, 12, 10), 10),
      DateTime(2026, 12, 10),
    );
    expect(
      nextMonthlyDueDate(DateTime(2026, 12, 20), 5),
      DateTime(2027, 1, 5),
    );
  });

  test('CreditCardCycle computes exact interest-free windows and ranks best card', () {
    // Same-month repayment: statement 5th, repayment 25th.
    const cmb = CreditCardCycle(statementDay: 5, repaymentDay: 25);
    final beforeStmt = cmb.interestFreeForToday(DateTime(2026, 12, 4));
    expect(beforeStmt.days, 21);
    expect(beforeStmt.dueDate, DateTime(2026, 12, 25));

    final afterStmt = cmb.interestFreeForToday(DateTime(2026, 12, 6));
    expect(afterStmt.days, 50);
    expect(afterStmt.dueDate, DateTime(2027, 1, 25));

    // Next-month repayment: statement 20th, repayment 10th.
    const bocom = CreditCardCycle(statementDay: 20, repaymentDay: 10);
    final bocomWindow = bocom.interestFreeForToday(DateTime(2026, 12, 10));
    expect(bocomWindow.days, 31);
    expect(bocomWindow.dueDate, DateTime(2027, 1, 10));

    // Structured note format + parse + strip round-trip.
    final encoded = formatCreditCardNote(cmb, extraNote: '经典白');
    expect(encoded, '账单日5号 · 还款日25号 | 经典白');
    final parsed = parseCreditCardCycle(encoded);
    expect(parsed?.statementDay, 5);
    expect(parsed?.repaymentDay, 25);
    expect(stripCreditCardNote(encoded), '经典白');

    // Ranking on Dec 10: cmb (statement 5 -> due Jan 25 = 46 days) beats bocom (31 days).
    final ranked = rankCreditCardsForToday([
      HoldingRow(
        id: 1,
        accountId: 1,
        name: '交行信用卡',
        assetType: AssetType.liability.storageName,
        marketSource: MarketSource.manual.storageName,
        quantity: 2000,
        costPrice: 1,
        costRecorded: true,
        latestPrice: 1,
        currency: 'CNY',
        note: formatCreditCardNote(bocom),
        archived: false,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 12, 10),
      ),
      HoldingRow(
        id: 2,
        accountId: 1,
        name: '招行信用卡',
        assetType: AssetType.liability.storageName,
        marketSource: MarketSource.manual.storageName,
        quantity: 1200,
        costPrice: 1,
        costRecorded: true,
        latestPrice: 1,
        currency: 'CNY',
        note: formatCreditCardNote(cmb),
        archived: false,
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 12, 10),
      ),
    ], now: DateTime(2026, 12, 10));
    expect(ranked, hasLength(2));
    expect(ranked.first.holding.name, '招行信用卡');
    expect(ranked.first.interestFreeDays, 46);
    expect(ranked.last.interestFreeDays, 31);
  });

  testWidgets('AssetsPage supports category filter, sorting, and clean native Account Manager', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final dao = AssetDao(db);
    final acc = await dao.createAccount(
      AccountsCompanion.insert(name: '主账户', type: 'general'),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc,
        name: '黄金ETF',
        assetType: 'etf',
        categoryOverride: const Value('gold'),
        symbol: const Value('sh518880'),
        quantity: const Value(100),
        costPrice: const Value(5.0),
        costRecorded: const Value(true),
        latestPrice: const Value(8.0), // val 800, pnl +300 (+60%)
      ),
    );
    await dao.createHolding(
      HoldingsCompanion.insert(
        accountId: acc,
        name: '红利ETF',
        assetType: 'etf',
        symbol: const Value('sh510880'),
        quantity: const Value(1000),
        costPrice: const Value(2.0),
        costRecorded: const Value(true),
        latestPrice: const Value(2.1), // val 2100, pnl +100 (+5%)
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          historySyncProvider.overrideWith((_) async => null),
          cnyRatesProvider.overrideWith((_) async => const {'CNY': 1.0}),
          hideAmountsProvider.overrideWith((_) => false),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const AssetsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Default tab is 账户: clean native Account Manager without redundant calibration/legacy buttons.
    expect(find.text('主账户'), findsOneWidget);
    expect(find.text('新建账户'), findsOneWidget);
    expect(find.text('批量余额校准'), findsNothing);
    expect(find.text('账户管理 / 新增账户'), findsNothing);

    // Switch to 标的 tab to verify default sorting & category filtering.
    await tester.tap(find.text('标的'));
    await tester.pumpAndSettle();

    // Default sort by value descending: 红利ETF (2100) appears above 黄金ETF (800).
    expect(
      tester.getTopLeft(find.text('红利ETF')).dy,
      lessThan(tester.getTopLeft(find.text('黄金ETF')).dy),
    );

    // Switch sort to 累计收益: 黄金ETF (+300) moves above 红利ETF (+100).
    await tester.tap(find.text('累计收益'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('黄金ETF')).dy,
      lessThan(tester.getTopLeft(find.text('红利ETF')).dy),
    );

    // Filter by 黄金 pill hides 红利ETF.
    await tester.tap(find.text('黄金'));
    await tester.pumpAndSettle();
    expect(find.text('黄金ETF'), findsOneWidget);
    expect(find.text('红利ETF'), findsNothing);
    expect(tester.takeException(), isNull);

    await db.close();
    await tester.pump();
  });
}
