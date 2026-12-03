import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asset_tracker/core/formats.dart';
import 'package:asset_tracker/data/asset_dao.dart';
import 'package:asset_tracker/data/database.dart';
import 'package:asset_tracker/domain/risk_metrics.dart';
import 'package:asset_tracker/domain/target_allocation.dart';
import 'package:asset_tracker/domain/transaction_identity.dart';
import 'package:asset_tracker/services/backup_service.dart';

void main() {
  late AppDatabase db;
  late AssetDao dao;
  late BackupService service;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    dao = AssetDao(db);
    service = BackupService(dao);
  });

  tearDown(() async {
    await db.close();
  });

  test('unknown versions fail preview and restore before replacing local rows', () async {
    final backup = jsonDecode(await service.exportJson()) as Map<String, dynamic>;
    await dao.createAccount(AccountsCompanion.insert(name: 'local', type: 'general'));
    for (final version in [999, '2', 0, null]) {
      final raw = jsonEncode({...backup, 'version': version});
      expect(() => service.previewJson(raw), throwsFormatException);
      expect((await service.importJson(raw)).ok, isFalse);
      expect((await dao.getAccounts()).single.name, 'local');
    }
  });

  test('restore distinguishes an explicitly empty plan from legacy backups', () async {
    final empty = await service.exportJson();
    await dao.setSetting(targetAllocationKey, '{"cash":50}');
    final withPlan = await service.exportJson();
    final legacy = jsonDecode(empty) as Map<String, dynamic>;
    legacy.remove('settings');
    legacy['version'] = 1;
    expect((await service.importJson(jsonEncode(legacy))).ok, isTrue);
    expect(await dao.getSetting(targetAllocationKey), '{"cash":50}');
    expect((await service.importJson(empty)).ok, isTrue);
    expect(await dao.getSetting(targetAllocationKey), isNull);
    expect((await service.importJson(withPlan)).ok, isTrue);
    expect(await dao.getSetting(targetAllocationKey), '{"cash":50}');
  });

  test('restore preserves archived status and the usable snapshot interval', () async {
    final start = DateTime(2026, 1, 5);
    final account = await dao.createAccount(AccountsCompanion.insert(
      name: '账户', type: 'general',
    ));
    final holding = await dao.createHolding(HoldingsCompanion.insert(
      accountId: account, name: '已归档', assetType: 'etf',
      archived: const Value(true),
    ));
    await dao.createTransaction(TransactionsCompanion.insert(
      accountId: account, type: 'buy', holdingId: Value(holding),
      amount: 1000, occurredAt: start, updatedAt: Value(start),
    ));
    for (var i = 0; i < 35; i++) {
      final day = start.add(Duration(days: i, hours: 16));
      await dao.upsertSnapshot(SnapshotsCompanion.insert(
        date: todayKey(day), totalValue: 1000 + i + (i.isEven ? 0 : 2),
        totalCost: 1000, createdAt: Value(day), realizedProfit: const Value(0),
      ));
    }
    final db2 = AppDatabase(NativeDatabase.memory());
    addTearDown(db2.close);
    final restored = AssetDao(db2);
    final result = await BackupService(restored).importJson(await service.exportJson());
    expect(result.ok, isTrue, reason: result.message);
    expect((await restored.getHolding(holding))!.archived, isTrue);
    final flow = (await restored.getTransactions()).single;
    expect(flow.updatedAt.isAfter(start), isTrue);
    expect(flow.historyUpdatedAt, start);

    Future<RiskMetricsEstimate> riskOf(AssetDao device) async =>
        estimateRiskMetrics(
          await device.getSnapshots(), await device.getTransactions(),
          annualRiskFreeRate: .01, now: DateTime(2026, 3),
        );
    final before = await riskOf(dao);
    final after = await riskOf(restored);
    expect(before.sampleCount, 34);
    expect(after.sampleCount, before.sampleCount);
    expect(after.sharpe, before.sharpe);
  });

  test('round-trip preserves original ids and transfer links', () async {
    // Simulate a database with id holes: account 1 deleted, holding 3
    // deleted, so auto-increment ids do not line up with insertion order.
    await dao.createAccount(AccountsCompanion.insert(
      id: const Value(2),
      name: '支付宝',
      type: 'general',
    ));
    await dao.createAccount(AccountsCompanion.insert(
      id: const Value(6),
      name: '京东金融',
      type: 'general',
    ));
    await dao.createHolding(HoldingsCompanion.insert(
      id: const Value(4),
      accountId: 2,
      name: '余额宝',
      assetType: 'bank_deposit',
      quantity: const Value(7121),
      costPrice: const Value(6212),
      latestPrice: const Value(1),
    ));
    final cash = await dao.createHolding(HoldingsCompanion.insert(
      id: const Value(15),
      accountId: 6,
      name: '天天宝',
      assetType: 'liquid_wealth',
      quantity: const Value(96071),
      costPrice: const Value(96071),
      latestPrice: const Value(1),
    ));
    final card = await dao.createHolding(HoldingsCompanion.insert(
      id: const Value(27),
      accountId: 6,
      name: '万事达',
      assetType: 'liability',
      quantity: const Value(181),
      costPrice: const Value(1),
      latestPrice: const Value(1),
    ));
    await dao.createTransaction(TransactionsCompanion.insert(
      id: const Value(3),
      accountId: 6,
      type: 'transfer_out',
      amount: 181.16,
      cashSourceId: Value(cash),
      cashTargetId: Value(card),
      occurredAt: DateTime(2026, 8, 1),
      costMoved: const Value(false),
    ));

    final json = await service.exportJson();
    final preview = service.previewJson(json);
    expect(preview.exportedAt, isA<DateTime>());
    expect(preview.accounts, 2);
    expect(preview.holdings, 3);
    expect(preview.transactions, 1);
    expect(preview.snapshots, 0);

    // Fresh database on "another device".
    final db2 = AppDatabase(NativeDatabase.memory());
    addTearDown(db2.close);
    final dao2 = AssetDao(db2);
    final result = await BackupService(dao2).importJson(json);

    expect(result.ok, isTrue, reason: result.message);
    final accounts = await dao2.getAccounts();
    expect(accounts.map((a) => a.id).toSet(), {2, 6}); // original ids kept
    final holdings = await dao2.getHoldings();
    expect(holdings.map((h) => h.id).toSet(), {4, 15, 27});
    final yebao = holdings.firstWhere((h) => h.name == '余额宝');
    expect(yebao.accountId, 2); // linked to the right account
    final txns = await dao2.getTransactions();
    expect(txns, hasLength(1));
    final t = txns.single;
    expect(t.id, 3);
    expect(t.cashSourceId, 15); // transfer links preserved
    expect(t.cashTargetId, 27);
    expect(t.costMoved, isFalse);
  });

  test('import rejects backups with dangling references', () async {
    final broken = jsonEncode({
      'app': 'asset_tracker',
      'version': 2,
      'accounts': [
        {'id': 1, 'name': '账户', 'type': 'general', 'currency': 'CNY'},
      ],
      'holdings': [
        {
          'id': 10,
          'accountId': 99, // does not exist in the backup
          'name': '孤儿持仓',
          'assetType': 'savings',
          'marketSource': 'manual',
          'quantity': 1,
          'costPrice': 1,
          'latestPrice': 1,
          'currency': 'CNY',
        },
      ],
      'transactions': [
        {
          'id': 20,
          'accountId': 1,
          'holdingId': 42, // does not exist in the backup
          'type': 'buy',
          'amount': 10,
          'currency': 'CNY',
          'occurredAt': '2026-08-01T10:00:00',
        },
      ],
      'snapshots': const [],
      'alertRules': const [],
    });

    final result = await service.importJson(broken);

    expect(result.ok, isFalse);
    expect(result.message, contains('不存在'));
    expect(await dao.getAccounts(), isEmpty);
    expect(await dao.getHoldings(), isEmpty);
    expect(await dao.getTransactions(), isEmpty);
  });

  test('legacy backups without id fields still import', () async {
    final legacy = jsonEncode({
      'app': 'asset_tracker',
      'version': 1,
      'accounts': [
        {'name': '旧账户', 'type': 'general', 'currency': 'CNY'},
      ],
      'holdings': [
        {
          'accountId': 1,
          'name': '旧持仓',
          'assetType': 'savings',
          'marketSource': 'manual',
          'quantity': 1000,
          'costPrice': 1000,
          'latestPrice': 1,
          'currency': 'CNY',
        },
      ],
      'transactions': [
        {
          'accountId': 1,
          'type': 'income',
          'amount': 500,
          'currency': 'CNY',
          'occurredAt': '2026-08-01T10:00:00',
        },
      ],
      'snapshots': const [],
      'alertRules': const [],
    });

    final result = await service.importJson(legacy);

    expect(result.ok, isTrue, reason: result.message);
    final accounts = await dao.getAccounts();
    expect(accounts, hasLength(1));
    final holdings = await dao.getHoldings();
    expect(holdings, hasLength(1));
    expect(holdings.single.accountId, accounts.single.id); // auto-increment
    expect(await dao.getTransactions(), hasLength(1));
  });

  test('malformed backups cannot erase existing data', () async {
    await dao.createAccount(AccountsCompanion.insert(name: '保留', type: 'cash'));
    for (final payload in [
      {'app': 'asset_tracker'},
      {'app': 'asset_tracker', 'accounts': [], 'holdings': [], 'transactions': [42]},
      {'app': 'asset_tracker', 'accounts': [], 'holdings': [], 'transactions': 'invalid'},
      {'app': 'asset_tracker', 'accounts': [{'id': 'bad'}], 'holdings': [], 'transactions': []},
      {'app': 'asset_tracker', 'accounts': [], 'holdings': [{'name': 'orphan'}], 'transactions': []},
    ]) {
      final result = await service.importJson(jsonEncode(payload));
      expect(result.ok, isFalse, reason: '$payload');
      expect((await dao.getAccounts()).single.name, '保留');
    }
  });
}
