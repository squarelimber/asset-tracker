import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:asset_tracker/core/enums.dart';
import 'package:asset_tracker/core/history_sync.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/transaction_service.dart';
import 'package:asset_tracker/domain/holding_valuation.dart';
import 'package:asset_tracker/sync/sync_api.dart';
import 'package:asset_tracker/sync/sync_service.dart';

/// In-memory stand-in for the shelf sync server, including the baseRev
/// optimistic-concurrency check (HTTP 409 on a stale revision).
class _FakeServer {
  int rev = 0;
  Map<String, dynamic> snapshot = {};
  List<dynamic> tombstones = [];
  int putCount = 0;
  int putAttempts = 0;

  /// Number of upcoming PUTs that first see a concurrent write (the
  /// revision bumps before the baseRev check), forcing the client's
  /// re-merge/retry path.
  int concurrentWrites = 0;
  bool rejectUploads = false;

  late final MockClient client = MockClient((request) async {
    if (request.method == 'GET' && request.url.path == '/api/sync') {
      return http.Response(
        jsonEncode({'rev': rev, 'snapshot': snapshot, 'tombstones': tombstones}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (request.method == 'PUT' && request.url.path == '/api/sync') {
      putAttempts++;
      if (rejectUploads) return http.Response('unavailable', 503);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (concurrentWrites > 0) {
        concurrentWrites--;
        rev++; // another device wrote while this client was merging
      }
      final baseRev = (body['baseRev'] as num?)?.toInt();
      if (baseRev != null && baseRev != rev) {
        return http.Response(jsonEncode({'rev': rev}), 409,
            headers: {'content-type': 'application/json'});
      }
      snapshot = (body['snapshot'] as Map<String, dynamic>?) ?? {};
      tombstones = (body['tombstones'] as List?) ?? const [];
      rev++;
      putCount++;
      return http.Response(jsonEncode({'rev': rev}), 200,
          headers: {'content-type': 'application/json'});
    }
    return http.Response('not found', 404);
  });
}

void main() {
  late AppDatabase db;
  late AssetDao dao;
  late _FakeServer server;
  late SyncService service;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dao = AssetDao(db);
    server = _FakeServer();
    service = SyncService(
      dao,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    await dao.setSetting(SyncSettingsKeys.serverUrl, 'http://fake:8787');
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> seedHolding({String name = '天天宝', double amount = 1000}) async {
    final accountId = await dao.createAccount(AccountsCompanion.insert(
      name: '账户',
      type: 'general',
    ));
    return dao.createHolding(HoldingsCompanion.insert(
      accountId: accountId,
      name: name,
      assetType: AssetType.bankDeposit.storageName,
      marketSource: const Value('manual'),
      quantity: Value(amount),
      costPrice: Value(amount),
      latestPrice: const Value(1),
      purchaseDate: Value(DateTime(2026, 1, 1)),
    ));
  }

  test('first sync pushes the local data and stores the revision', () async {
    await seedHolding();

    final result = await service.sync();

    expect(result.ok, isTrue);
    expect(result.rev, 1);
    expect(result.conflicts, 0);
    expect(result.changed, 0); // nothing changed locally
    expect(server.putCount, 1);
    final holdings = server.snapshot['holdings'] as List;
    expect(holdings, hasLength(1));
    expect(await dao.getSetting(SyncSettingsKeys.lastRev), '1');
  });

  test('unchanged rows in a different order do not trigger an upload', () async {
    await seedHolding();
    await seedHolding();
    final first = await service.sync();
    final accounts = server.snapshot['accounts'] as List;
    server.snapshot['accounts'] = accounts.reversed.toList();
    final second = await service.sync();
    expect(second.ok, isTrue);
    expect(second.uploaded, isFalse);
    expect(second.rev, first.rev);
    expect(server.putAttempts, 1);
    expect(await dao.getSetting(SyncSettingsKeys.lastRev), '${first.rev}');
  });

  test('offline purchases converge with both cash legs and survive retries', () async {
    final cash = await seedHolding(amount: 1000);
    final account = (await dao.getHolding(cash))!.accountId;
    final fund = await dao.createHolding(HoldingsCompanion.insert(
      accountId: account, name: 'ETF', assetType: 'etf',
    ));
    final db2 = AppDatabase(NativeDatabase.memory());
    addTearDown(db2.close);
    final otherDao = AssetDao(db2);
    final other = SyncService(otherDao,
      apiFactory: (url, token) => SyncApi(url, client: server.client),
    );
    const target = (url: 'http://fake:8787', token: null as String?);
    expect((await service.sync()).ok, isTrue);
    expect((await other.sync(target: target)).ok, isTrue);

    final first = await TransactionService(dao).record(
      accountId: account, holdingId: fund, type: TransactionType.buy,
      quantity: 2, price: 10, amount: 20, cashSourceId: cash,
    );
    final second = await TransactionService(otherDao).record(
      accountId: account, holdingId: fund, type: TransactionType.buy,
      quantity: 3, price: 20, amount: 60, cashSourceId: cash,
    );
    expect(first.ok, isTrue, reason: first.message);
    expect(second.ok, isTrue, reason: second.message);
    expect((await service.sync()).ok, isTrue);
    server.concurrentWrites = 1;
    final merged = await other.sync(target: target);
    expect(merged.ok, isTrue, reason: merged.message);
    expect((await service.sync()).ok, isTrue);
    expect((await other.sync(target: target)).ok, isTrue);
    for (final device in [dao, otherDao]) {
      final holding = (await device.getHolding(fund))!;
      expect(holding.quantity, 5);
      expect(holding.costPrice, 16);
      expect((await device.getHolding(cash))!.quantity, 920);
      expect((await device.getHolding(cash))!.costPrice, 920);
      expect(await device.getTransactions(), hasLength(2));
    }
  });

  test('an explicit sync uses the selected server instead of the saved address', () async {
    String? usedUrl;
    String? usedToken;
    final selected = SyncService(dao, apiFactory: (url, token) {
      usedUrl = url;
      usedToken = token;
      return SyncApi(url, token: token, client: server.client);
    });
    final result = await selected.sync(
      target: (url: 'https://new.example.test', token: 'demo-token'),
    );
    expect(result.ok, isTrue);
    expect(usedUrl, 'https://new.example.test');
    expect(usedToken, 'demo-token');
    expect(await dao.getSetting(SyncSettingsKeys.lastServerUrl), 'https://new.example.test');
    expect(await dao.getSetting(SyncSettingsKeys.serverUrl), 'http://fake:8787');
  });

  test('two devices can independently add holdings and opening flows', () async {
    final secondDb = AppDatabase(NativeDatabase.memory());
    addTearDown(secondDb.close);
    final secondDao = AssetDao(secondDb);
    await secondDao.setSetting(SyncSettingsKeys.serverUrl, 'http://fake:8787');
    final second = SyncService(
      secondDao,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    final account = await dao.createAccount(
      AccountsCompanion.insert(name: 'Shared', type: 'general'),
    );
    expect((await service.sync()).ok, isTrue);
    expect((await second.sync()).ok, isTrue);

    Future<int> add(AssetDao device, String name) =>
        TransactionService(device).createHolding(
          HoldingsCompanion.insert(
            accountId: account, name: name, assetType: 'cash',
            quantity: const Value(120),
          ),
        );
    final localId = await add(dao, 'Local cash');
    final remoteId = await add(secondDao, 'Other cash');
    expect(localId, isNot(remoteId));

    expect((await second.sync()).ok, isTrue);
    expect((await service.sync()).ok, isTrue);
    expect((await second.sync()).ok, isTrue);
    for (final device in [dao, secondDao]) {
      expect((await device.getHoldings()).map((row) => row.name).toSet(),
          {'Local cash', 'Other cash'});
      final rows = await device.getTransactions();
      expect(rows.map((row) => row.holdingId).toSet(), {localId, remoteId});
      expect(rows.every((row) => row.opensHolding == true), isTrue);
    }
  });

  test('sync repairs identifiable legacy ID collisions and keeps their links', () async {
    final secondDb = AppDatabase(NativeDatabase.memory());
    addTearDown(secondDb.close);
    final secondDao = AssetDao(secondDb);
    await secondDao.setSetting(SyncSettingsKeys.serverUrl, 'http://fake:8787');
    final second = SyncService(
      secondDao,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    Future<void> seed(AssetDao device, String label, int day) async {
      final date = DateTime(2026, 1, day);
      await device.createAccount(AccountsCompanion.insert(
        id: const Value(1), name: label, type: 'general', createdAt: Value(date),
      ));
      await device.createHolding(HoldingsCompanion.insert(
        id: const Value(1), accountId: 1, name: label, assetType: 'cash',
        quantity: Value(day * 100.0), createdAt: Value(date),
      ));
      await device.createTransaction(TransactionsCompanion.insert(
        id: const Value(1), accountId: 1, holdingId: const Value(1),
        cashTargetId: const Value(1), type: 'income',
        amount: day * 100.0, occurredAt: date,
      ));
      await device.upsertSnapshot(SnapshotsCompanion.insert(
        date: date.toIso8601String().substring(0, 10),
        totalValue: day * 100.0,
        totalCost: day * 100.0,
        realizedProfit: const Value(4.25),
        profitAdjustment: const Value(-3.5),
        holdingValues: Value(encodeHoldingValues([
          DayHoldingValue(
            holdingId: 1, name: label, type: AssetType.cash,
            value: day * 100.0, cost: day * 100.0, liability: false,
            realizedProfit: 4.25, profitAdjustment: -3.5,
          ),
        ])),
        createdAt: Value(date),
      ));
    }
    await seed(dao, 'First device', 2);
    await seed(secondDao, 'Second device', 3);
    expect((await second.sync()).ok, isTrue);
    expect((await service.sync()).ok, isTrue);
    expect((await second.sync()).ok, isTrue);
    for (final device in [dao, secondDao]) {
      final accounts = {for (final row in await device.getAccounts()) row.id: row};
      final holdings = {for (final row in await device.getHoldings()) row.id: row};
      expect(accounts.values.map((row) => row.name).toSet(),
          {'First device', 'Second device'});
      expect(holdings, hasLength(2));
      for (final snapshot in await device.getSnapshots()) {
        final detail = snapshotHoldingValues(snapshot);
        expect(detail, isNotNull);
        expect(detail!.single.holdingId, holdings.values.singleWhere(
          (holding) => holding.name == detail.single.name,
        ).id);
        expect(detail.single.realizedProfit, 4.25);
        expect(detail.single.profitAdjustment, -3.5);
      }
      final rows = await device.getTransactions();
      expect(rows, hasLength(2));
      for (final row in rows) {
        final holding = holdings[row.holdingId]!;
        expect(row.cashTargetId, holding.id);
        expect(row.accountId, holding.accountId);
        expect(accounts[row.accountId]!.name, holding.name);
        expect(row.amount, holding.quantity);
      }
    }
  });

  test('a corrected legacy income retains one ID and one balance across sync', () async {
    final holding = await seedHolding(amount: 100);
    final account = (await dao.getHolding(holding))!.accountId;
    final id = await dao.createTransaction(TransactionsCompanion.insert(
      id: const Value(1),
      accountId: account,
      cashTargetId: Value(holding),
      type: TransactionType.income.storageName,
      amount: 100,
      costMovedAmount: const Value(100),
      occurredAt: DateTime(2026, 1, 2),
      updatedAt: Value(DateTime(2026, 1, 2)),
    ));
    expect((await service.sync()).ok, isTrue);
    final secondDb = AppDatabase(NativeDatabase.memory());
    addTearDown(secondDb.close);
    final secondDao = AssetDao(secondDb);
    final second = SyncService(secondDao,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    const target = (url: 'http://fake:8787', token: null as String?);
    expect((await second.sync(target: target)).ok, isTrue);

    final ledger = TransactionService(dao);
    final original = (await dao.getTransaction(id))!;
    final preview = await ledger.previewCorrection(original, amount: 120);
    final saved = await ledger.saveCorrection(preview);
    expect(saved.ok, isTrue, reason: saved.message);
    final uploaded = await service.sync();
    expect(uploaded.ok, isTrue, reason: uploaded.message);
    expect((await second.sync(target: target)).ok, isTrue);
    expect((await service.sync()).ok, isTrue);

    for (final device in [dao, secondDao]) {
      final row = (await device.getTransactions()).single;
      expect(row.id, id);
      expect(row.amount, 120);
      expect((await device.getHolding(holding))!.quantity, 120);
    }
    expect(server.snapshot['transactions'], hasLength(1));
  });

  test('same-time purchases from different cash holdings survive sync', () async {
    final firstCash = await seedHolding(amount: 100);
    final account = (await dao.getHolding(firstCash))!.accountId;
    final secondCash = await dao.createHolding(HoldingsCompanion.insert(
      accountId: account, name: 'Second cash', assetType: 'cash',
      quantity: const Value(100), costPrice: const Value(100),
    ));
    final fund = await dao.createHolding(HoldingsCompanion.insert(
      accountId: account, name: 'Fund', assetType: 'etf',
    ));
    final otherDb = AppDatabase(NativeDatabase.memory());
    addTearDown(otherDb.close);
    final otherDao = AssetDao(otherDb);
    final other = SyncService(otherDao,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    const target = (url: 'http://fake:8787', token: null as String?);
    expect((await service.sync()).ok, isTrue);
    expect((await other.sync(target: target)).ok, isTrue);
    final when = DateTime(2026, 7, 20, 10);
    final tiedVersion = DateTime.now().add(const Duration(seconds: 5));
    for (final (device, source) in [(dao, firstCash), (otherDao, secondCash)]) {
      final result = await TransactionService(device).record(
        accountId: account, holdingId: fund, cashSourceId: source,
        type: TransactionType.buy, quantity: 10, price: 1, amount: 10,
        occurredAt: when,
      );
      expect(result.ok, isTrue, reason: result.message);
      for (final id in [firstCash, secondCash, fund]) {
        await device.updateHolding((await device.getHolding(id))!, now: tiedVersion);
      }
    }
    expect((await service.sync()).ok, isTrue);
    final merged = await other.sync(target: target);
    expect(merged.ok, isTrue, reason: merged.message);
    expect((await service.sync()).ok, isTrue);

    for (final device in [dao, otherDao]) {
      expect((await device.getTransactions()).map((row) => row.cashSourceId),
          unorderedEquals([firstCash, secondCash]));
      expect((await device.getHolding(fund))!.quantity, 20);
      expect((await device.getHolding(firstCash))!.quantity, 90);
      expect((await device.getHolding(secondCash))!.quantity, 90);
    }
  });

  test(
    'downloaded changes still schedule a rebuild when the upload fails',
    () async {
      final id = await seedHolding(name: '旧名称');
      final first = await service.sync();
      expect(first.ok, isTrue);
      final rows = server.snapshot['holdings'] as List;
      (rows.single as Map)['name'] = '远端新名称';
      (rows.single as Map)['updatedAt'] = DateTime.now()
          .add(const Duration(days: 1))
          .toIso8601String();
      await dao.createAccount(AccountsCompanion.insert(name: 'local', type: 'general'));
      server.rejectUploads = true;

      final result = await service.sync();
      expect(result.ok, isFalse);
      expect((await dao.getHolding(id))!.name, '远端新名称');
      expect(result.changed, 1);
      expect(result.dataChanged, isTrue);
      expect(result.localMerged, isTrue);
      expect(result.uploaded, isFalse);
      expect(result.message, contains('HTTP 503'));
      expect(await dao.getSetting(historySyncDirtyKey), historyDirtySet);
    },
  );

  test('remote rows are pulled into an empty local database', () async {
    // Seed the server from another device first.
    final serverDb = AppDatabase(NativeDatabase.memory());
    final serverDao = AssetDao(serverDb);
    await serverDao.setSetting(SyncSettingsKeys.serverUrl, 'http://fake:8787');
    final otherService = SyncService(
      serverDao,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    final accountId = await serverDao.createAccount(AccountsCompanion.insert(
      name: '远端账户',
      type: 'general',
    ));
    await serverDao.createHolding(HoldingsCompanion.insert(
      accountId: accountId,
      name: '远端基金',
      assetType: AssetType.mutualFund.storageName,
      marketSource: const Value('manual'),
      quantity: const Value(100),
      costPrice: const Value(2.5),
      latestPrice: const Value(2.6),
      purchaseDate: Value(DateTime(2026, 1, 1)),
    ));
    await otherService.sync();
    await serverDb.close();

    final result = await service.sync();

    expect(result.ok, isTrue);
    final holdings = await dao.getHoldings();
    expect(holdings, hasLength(1));
    expect(holdings.single.name, '远端基金');
    final accounts = await dao.getAccounts();
    expect(accounts.single.name, '远端账户');
  });

  test('deletion on one device does not resurrect on another', () async {
    final holdingId = await seedHolding(name: '要删除的');

    // Device A syncs and deletes.
    await service.sync();
    await dao.deleteHolding(holdingId);
    final deleteResult = await service.sync();
    expect(deleteResult.ok, isTrue);
    expect(server.tombstones, isNotEmpty);
    expect(deleteResult.uploaded, isTrue);
    expect((await service.sync()).uploaded, isFalse);

    // Device B (fresh local) syncs twice: first pull creates the row
    // ... actually the tombstone should win on the FIRST sync too.
    final dbB = AppDatabase(NativeDatabase.memory());
    final daoB = AssetDao(dbB);
    await daoB.setSetting(SyncSettingsKeys.serverUrl, 'http://fake:8787');
    final serviceB = SyncService(
      daoB,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    await serviceB.sync();
    expect(await daoB.getHoldings(), isEmpty);
    await dbB.close();
  });

  test('conflicting edits on both devices are resolved by LWW', () async {
    final holdingId = await seedHolding(name: '原名', amount: 1000);
    await service.sync();
    final now = DateTime.now();

    // Device A changes the amount (newer).
    final h = (await dao.getHolding(holdingId))!;
    await dao.updateHolding(
      HoldingRow(costRecorded: false, 
        id: h.id,
        accountId: h.accountId,
        name: h.name,
        assetType: h.assetType,
        marketSource: h.marketSource,
        symbol: h.symbol,
        quantity: 2000,
        costPrice: h.costPrice,
        latestPrice: h.latestPrice,
        costFxRate: h.costFxRate,
        purchaseDate: h.purchaseDate,
        riskLevel: h.riskLevel,
        currency: h.currency,
        note: h.note,
        archived: h.archived,
        createdAt: h.createdAt,
        updatedAt: now,
      ),
      now: now,
    );

    // Device B (with an older copy) changes the name (older).
    final dbB = AppDatabase(NativeDatabase.memory());
    final daoB = AssetDao(dbB);
    await daoB.setSetting(SyncSettingsKeys.serverUrl, 'http://fake:8787');
    final serviceB = SyncService(
      daoB,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    await serviceB.sync(); // pulls the original row
    final hB = (await daoB.getHolding(holdingId))!;
    final older = now.subtract(const Duration(hours: 2));
    await daoB.updateHolding(
      HoldingRow(costRecorded: false, 
        id: hB.id,
        accountId: hB.accountId,
        name: hB.name,
        assetType: hB.assetType,
        marketSource: hB.marketSource,
        symbol: hB.symbol,
        quantity: hB.quantity,
        costPrice: hB.costPrice,
        latestPrice: hB.latestPrice,
        costFxRate: hB.costFxRate,
        purchaseDate: hB.purchaseDate,
        riskLevel: hB.riskLevel,
        currency: hB.currency,
        note: hB.note,
        archived: hB.archived,
        createdAt: hB.createdAt,
        updatedAt: older,
      ),
      now: older,
    );

    // Device A syncs its newer edit up.
    final rA = await service.sync();
    expect(rA.ok, isTrue);

    // Device B syncs: its older edit loses, the newer amount wins.
    final rB = await serviceB.sync();
    expect(rB.ok, isTrue);
    expect(rB.conflicts, greaterThan(0));
    final merged = (await daoB.getHolding(holdingId))!;
    expect(merged.quantity, 2000);
    expect(merged.name, '原名');
    await dbB.close();
  });

  test('deletion wins over an older local copy (no resurrection)', () async {
    final holdingId = await seedHolding(name: '会被删的');

    // Device B pulls the row before the deletion happens.
    final dbB = AppDatabase(NativeDatabase.memory());
    final daoB = AssetDao(dbB);
    await daoB.setSetting(SyncSettingsKeys.serverUrl, 'http://fake:8787');
    final serviceB = SyncService(
      daoB,
      apiFactory: (url, token) => SyncApi(url, token: token, client: server.client),
    );
    await service.sync(); // seed the server
    await serviceB.sync(); // B now has a local copy
    expect(await daoB.getHoldings(), hasLength(1));

    // Device A deletes the holding and syncs the tombstone up.
    await dao.deleteHolding(holdingId);
    final rA = await service.sync();
    expect(rA.ok, isTrue);

    // Device B syncs: its stale local copy must be deleted, not
    // resurrected by the merge.
    final rB = await serviceB.sync();
    expect(rB.ok, isTrue);
    expect(await daoB.getHoldings(), isEmpty);
    await dbB.close();
  });

  test('a concurrent server write is retried until the push lands', () async {
    await seedHolding();
    server.concurrentWrites = 2; // the first two pushes hit HTTP 409
    final result = await service.sync();
    expect(result.ok, isTrue);
    expect(result.rev, server.rev);
    expect(server.putAttempts, 3); // two 409s, then a successful push
    expect(server.putCount, 1);
    expect(await dao.getSetting(SyncSettingsKeys.lastRev), '${server.rev}');
  });

  test('sync fails after repeated concurrent conflicts', () async {
    await seedHolding();
    server.concurrentWrites = 5; // more conflicts than retry attempts
    final result = await service.sync();
    expect(result.ok, isFalse);
    expect(result.message, contains('冲突'));
    expect(server.putAttempts, 3); // all three attempts hit a 409
    expect(server.putCount, 0);
  });

  test('price-only updates are not reported as changes', () async {
    final holdingId = await seedHolding();
    await service.sync();
    await dao.updateHoldingPrice(holdingId, 1.25);
    final result = await service.sync();
    expect(result.ok, isTrue);
    expect(result.changed, 0);
    expect(result.conflicts, 0);
    expect(result.dataChanged, isFalse);
  });

  test('sync fails when no server URL is configured', () async {
    await dao.setSetting(SyncSettingsKeys.serverUrl, '');
    final result = await service.sync();
    expect(result.ok, isFalse);
    expect(result.message, contains('未配置'));
  });
}
