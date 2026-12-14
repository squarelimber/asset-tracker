import 'dart:async';

import 'package:asset_tracker/app/providers.dart';
import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/services/history_backfill_service.dart';
import 'package:asset_tracker/services/market/market_service.dart';
import 'package:asset_tracker/services/snapshot_service.dart';
import 'package:asset_tracker/ui/pages/portfolio/portfolio_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledMarket extends MarketService {
  _ControlledMarket(super.dao);
  final requests = <Completer<MarketRefreshResult>>[];

  @override
  Future<MarketRefreshResult> refreshAll() {
    final request = Completer<MarketRefreshResult>();
    requests.add(request);
    return request.future;
  }
}

class _SpyBackfillService extends HistoryBackfillService {
  _SpyBackfillService(super.dao);
  int calls = 0;
  final forceFlags = <bool>[];

  @override
  Future<BackfillResult> backfill({
    DateTime? now,
    bool forceRebuild = false,
  }) async {
    calls++;
    forceFlags.add(forceRebuild);
    return const BackfillResult(
      ok: true,
      days: 1,
      holdings: 1,
      wroteToday: true,
    );
  }
}

class _SpySnapshotService extends SnapshotService {
  _SpySnapshotService(super.dao);
  final forceCalls = <bool>[];

  @override
  Future<void> ensureTodaySnapshot({bool force = false}) async {
    forceCalls.add(force);
  }
}

void main() {
  testWidgets('manual refresh reports errors and handles disposal', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    final market = _ControlledMarket(AssetDao(db));
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        marketServiceProvider.overrideWithValue(market),
        historySyncProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PortfolioPage()),
      ),
    );
    await tester.pump();
    market.requests.single.completeError(Exception('offline'));
    await tester.pump();
    expect(find.byTooltip('刷新行情'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    market.requests.last.completeError(Exception('offline'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('行情刷新失败，请稍后重试'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    final pending = market.requests.last;
    await tester.pumpWidget(const SizedBox.shrink());
    pending.completeError(Exception('offline'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop overview keeps clean app bar and refreshes via R shortcut', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final db = AppDatabase(NativeDatabase.memory());
    final market = _ControlledMarket(AssetDao(db));
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        marketServiceProvider.overrideWithValue(market),
        historySyncProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PortfolioPage()),
      ),
    );
    await tester.pump();
    market.requests.single.complete(
      MarketRefreshResult(updated: 1, failed: 0, fetchedAt: DateTime(2026, 12, 8)),
    );
    await tester.pump();

    expect(find.text('刷新行情'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(market.requests, hasLength(2));
    market.requests.last.complete(
      MarketRefreshResult(updated: 1, failed: 0, fetchedAt: DateTime(2026, 12, 8)),
    );
    await tester.pump();
  });

  testWidgets(
    'overview refresh updates today snapshot only and does not trigger history backfill',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final dao = AssetDao(db);
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '证券账户', type: 'stock'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '沪深300ETF',
          assetType: 'etf',
          marketSource: const Value('sina'),
          symbol: const Value('sh510300'),
          quantity: const Value(1000),
          costPrice: const Value(4.0),
          latestPrice: const Value(4.1),
          purchaseDate: Value(yesterday),
        ),
      );
      await dao.upsertSnapshot(
        SnapshotsCompanion.insert(
          date: todayKey(yesterday),
          currency: const Value('CNY'),
          totalValue: 4000,
          totalCost: 4000,
        ),
      );

      final market = _ControlledMarket(dao);
      final spyBackfill = _SpyBackfillService(dao);
      final spySnapshots = _SpySnapshotService(dao);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          tradingCalendarProvider.overrideWith((ref) async {}),
          marketServiceProvider.overrideWithValue(market),
          historyBackfillServiceProvider.overrideWithValue(spyBackfill),
          snapshotServiceProvider.overrideWithValue(spySnapshots),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PortfolioPage()),
        ),
      );
      await tester.pump();
      expect(market.requests, hasLength(1));
      market.requests.single.complete(
        MarketRefreshResult(updated: 1, failed: 0, fetchedAt: now),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Manual R refresh should only refresh market quotes once and force-update
      // today's snapshot — never invoke historical backfill.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      expect(market.requests, hasLength(2));
      market.requests.last.complete(
        MarketRefreshResult(updated: 1, failed: 0, fetchedAt: now),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(spyBackfill.calls, 0);
      expect(spySnapshots.forceCalls.where((f) => f).length, 2);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  test(
    'historySyncProvider skips backfill when yesterday snapshot exists even if dirty, and runs gap-only backfill when missing',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = AssetDao(db);
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
      final accId = await dao.createAccount(
        AccountsCompanion.insert(name: '证券账户', type: 'stock'),
      );
      await dao.createHolding(
        HoldingsCompanion.insert(
          accountId: accId,
          name: '沪深300ETF',
          assetType: 'etf',
          quantity: const Value(1000),
          costPrice: const Value(4.0),
          latestPrice: const Value(4.1),
          purchaseDate: Value(yesterday),
        ),
      );
      await dao.setSetting(historySyncDirtyKey, historyDirtySet);
      await dao.setSetting(historyFullRebuildKey, '1');

      // Case 1: Yesterday snapshot exists -> fast path, 0 backfill calls even
      // with dirty/fullRebuild flags set (full rebuild is manual).
      await dao.upsertSnapshot(
        SnapshotsCompanion.insert(
          date: todayKey(yesterday),
          currency: const Value('CNY'),
          totalValue: 4000,
          totalCost: 4000,
        ),
      );
      final spyBackfill1 = _SpyBackfillService(dao);
      final spySnapshots1 = _SpySnapshotService(dao);
      final c1 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          tradingCalendarProvider.overrideWith((ref) async {}),
          historyBackfillServiceProvider.overrideWithValue(spyBackfill1),
          snapshotServiceProvider.overrideWithValue(spySnapshots1),
        ],
      );
      addTearDown(c1.dispose);
      await c1.read(historySyncProvider.future);
      expect(spyBackfill1.calls, 0);
      expect(spySnapshots1.forceCalls, [false]);

      // Case 2: Yesterday snapshot missing for a pre-today holding -> gap-only
      // silent backfill with forceRebuild: false.
      await dao.deleteSnapshotsBefore(todayKey(now));
      final spyBackfill2 = _SpyBackfillService(dao);
      final spySnapshots2 = _SpySnapshotService(dao);
      final c2 = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          tradingCalendarProvider.overrideWith((ref) async {}),
          historyBackfillServiceProvider.overrideWithValue(spyBackfill2),
          snapshotServiceProvider.overrideWithValue(spySnapshots2),
        ],
      );
      addTearDown(c2.dispose);
      await c2.read(historySyncProvider.future);
      expect(spyBackfill2.calls, 1);
      expect(spyBackfill2.forceFlags, [false]);
    },
  );
}
