import 'package:asset_tracker/app/app.dart';
import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/ui/pages/assets/instrument_detail_page.dart';
import 'package:asset_tracker/ui/pages/portfolio/target_allocation_dialog.dart';
import 'package:asset_tracker/ui/pages/stats/category_earnings_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _NoMarket extends MarketService {
  _NoMarket(super.dao);
  @override
  Future<MarketRefreshResult> refreshAll() async =>
      MarketRefreshResult(updated: 0, failed: 0, fetchedAt: DateTime.now());
}

Future<void> _androidBackSwipe(WidgetTester tester) async {
  Future<dynamic> sendBackGesture(String method, [Object? args]) async {
    const codec = StandardMethodCodec();
    final encoded = codec.encodeMethodCall(MethodCall(method, args));
    ByteData? response;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SystemChannels.backGesture.name,
          encoded,
          (data) => response = data,
        );
    return response == null ? null : codec.decodeEnvelope(response!);
  }

  final handled = await sendBackGesture('startBackGesture', <String, Object?>{
    'touchOffset': <double>[5.0, 400.0],
    'progress': 0.0,
    'swipeEdge': 0,
  });
  if (handled == true) {
    await sendBackGesture('updateBackGestureProgress', <String, Object?>{
      'touchOffset': <double>[120.0, 400.0],
      'progress': 0.5,
      'swipeEdge': 0,
    });
    await sendBackGesture('commitBackGesture');
  } else {
    await tester.binding.handlePopRoute();
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Android predictive back swipe closes dialogs instead of popping underlying page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      final handlesBackLog = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
              handlesBackLog.add(call.arguments as bool);
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final accountId = await dao.createAccount(
        AccountsCompanion.insert(name: '券商账户', type: 'general'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accountId,
          name: '沪深300ETF',
          assetType: 'etf',
          symbol: const Value('sh510300'),
          quantity: const Value(1000),
          costPrice: const Value(4.0),
          latestPrice: const Value(4.2),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            historySyncProvider.overrideWith((ref) async => null),
            marketServiceProvider.overrideWithValue(_NoMarket(dao)),
            cnyRatesProvider.overrideWith((ref) async => const {}),
            hideAmountsProvider.overrideWith((ref) => false),
          ],
          child: const AssetTrackerApp(),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }

      final router = GoRouter.of(tester.element(find.text('总览').first));

      // Case 1: CategoryEarningsPage -> TargetAllocationDialog -> Android back swipe
      router.push('/category-earnings');
      await tester.pumpAndSettle();
      expect(find.byType(CategoryEarningsPage), findsOneWidget);

      await tester.tap(find.text('品类目标占比'));
      await tester.pumpAndSettle();
      expect(find.byType(TargetAllocationDialog), findsOneWidget);

      await _androidBackSwipe(tester);
      expect(
        find.byType(TargetAllocationDialog),
        findsNothing,
        reason: 'Android back swipe must close TargetAllocationDialog',
      );
      expect(
        find.byType(CategoryEarningsPage),
        findsOneWidget,
        reason: 'Underlying CategoryEarningsPage must remain visible',
      );

      // Case 2: AssetsPage (default 账户 -> 标的) -> InstrumentDetailPage -> EditHoldingDialog -> Android back swipe
      router.go('/assets');
      await tester.pumpAndSettle();
      await tester.tap(find.text('标的'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('沪深300ETF'));
      await tester.pumpAndSettle();
      expect(find.byType(InstrumentDetailPage), findsOneWidget);

      await tester.tap(find.byTooltip('编辑持仓'));
      await tester.pumpAndSettle();
      expect(find.text('编辑持仓'), findsOneWidget);

      await _androidBackSwipe(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text('编辑持仓'),
        findsNothing,
        reason: 'Android back swipe must close EditHoldingDialog',
      );
      expect(
        find.byType(InstrumentDetailPage),
        findsOneWidget,
        reason: 'Underlying InstrumentDetailPage must remain visible',
      );

      // Case 2b: InstrumentDetailPage -> HoldingTransactionDialog (买入/卖出) -> Android back swipe
      await tester.tap(find.text('记一笔交易'));
      await tester.pumpAndSettle();
      expect(find.text('记一笔 · 沪深300ETF'), findsOneWidget);
      await _androidBackSwipe(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('记一笔 · 沪深300ETF'), findsNothing);
      expect(find.byType(InstrumentDetailPage), findsOneWidget);

      // Case 3: Root tab /portfolio -> QuickRecordSheet -> AddHoldingDialog
      // Must claim framework back while modal is open, close modal on swipe,
      // and yield back to Android desktop once back on root tab.
      router.go('/portfolio');
      await tester.pumpAndSettle();
      expect(handlesBackLog.last, isFalse);

      await tester.tap(find.byTooltip('记一笔'));
      await tester.pumpAndSettle();
      expect(handlesBackLog.last, isTrue);

      await tester.tap(find.text('新增持仓'));
      await tester.pumpAndSettle();
      expect(find.text('添加持仓'), findsOneWidget);
      expect(handlesBackLog.last, isTrue);

      await _androidBackSwipe(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('添加持仓'), findsNothing);
      expect(router.state.uri.path, '/portfolio');
      expect(handlesBackLog.last, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}
