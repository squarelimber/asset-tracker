import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/history_sync.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import '../domain/holding_valuation.dart';
import '../domain/transaction_identity.dart';
import '../domain/transaction_service.dart';
import 'sync_api.dart';
import 'sync_format.dart';
import 'sync_merge.dart';

/// Outcome of one sync() run.
class SyncResult {
  const SyncResult({
    required this.ok,
    required this.rev,
    required this.conflicts,
    required this.changed,
    this.message,
    this.dataChanged = false,
    this.localMerged = false,
    this.uploaded = false,
  });

  final bool ok;
  final int rev;

  /// Keys edited on both sides, resolved by LWW.
  final int conflicts;

  /// Local rows added/updated/deleted by this sync.
  final int changed;

  /// Whether source-of-truth rows (not derived snapshots) changed locally,
  /// meaning the historical snapshots must be rebuilt.
  final bool dataChanged;
  final bool localMerged;
  final bool uploaded;

  final String? message;

  static SyncResult fail(
    String message, {
    int changed = 0,
    int conflicts = 0,
    bool dataChanged = false,
    bool localMerged = false,
    bool uploaded = false,
    int rev = 0,
  }) => SyncResult(
    ok: false,
    rev: rev,
    conflicts: conflicts,
    changed: changed,
    message: message,
    dataChanged: dataChanged,
    localMerged: localMerged,
    uploaded: uploaded,
  );
}

/// Settings keys (stored locally, not synced).
abstract final class SyncSettingsKeys {
  static const serverUrl = 'sync.serverUrl';
  static const token = 'sync.token';
  static const autoSync = 'sync.autoSync';
  static const lastRev = 'sync.lastRev';
  static const lastSyncAt = 'sync.lastSyncAt';
  static const lastServerUrl = 'sync.lastServerUrl';
  static const deviceId = 'sync.deviceId';
  static const lastEventSeq = 'sync.lastEventSeq';
}

/// Pulls the remote snapshot, merges it into the local database with
/// last-write-wins, and pushes the merged result back. The server URL and
/// token are read from the local settings on every sync.
class SyncService {
  SyncService(
    this._dao, {
    SyncApi Function(String url, String? token)? apiFactory,
  }) : _apiFactory = apiFactory ?? ((url, token) => SyncApi(url, token: token));

  final AssetDao _dao;
  final SyncApi Function(String url, String? token) _apiFactory;

  static const _formatter = SyncFormatter();

  Future<SyncResult> sync({({String url, String? token})? target}) async {
    try {
      final config = target ?? await _dao.transaction<({String url, String? token})>(
        () async => (
          url: await _dao.getSetting(SyncSettingsKeys.serverUrl) ?? '',
          token: await _dao.getSetting(SyncSettingsKeys.token),
        ),
      );
      final url = config.url.trim();
      if (url.isEmpty) {
        return SyncResult.fail('未配置同步服务器地址');
      }
      final api = _apiFactory(url, config.token);
      try {
        return await _syncWith(api, url);
      } finally {
        api.close();
      }
    } catch (e) {
      return SyncResult.fail(_failureMessage(e));
    }
  }

  String _failureMessage(Object error) =>
      error is SyncException ? error.message : '同步出错：$error';

  Future<SyncResult> _syncWith(SyncApi api, String url) async {
    const maxAttempts = 3;
    var localDataChanged = false;
    var changed = 0;
    var conflicts = 0;
    var localMerged = false;
    int? uploadedRev;
    SyncResult failure(String message) => SyncResult.fail(
      message,
      changed: changed,
      conflicts: conflicts,
      dataChanged: localDataChanged,
      localMerged: localMerged,
      uploaded: uploadedRev != null,
      rev: uploadedRev ?? 0,
    );

    try {
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        final remote = await api.fetch();
        final outcome = await _dao.transaction(() async {
          final remoteTombstones = _parseTombstones(remote.tombstones);
          final local = await _exportLocal();
          final repaired = await _repairLegacyIdCollisions(
            local,
            remote.snapshot,
            remoteTombstones: remoteTombstones,
          );
          final branch = repaired ? await _exportLocal() : local;
          final localTombstones = _parseTombstones(
            (await _dao.getTombstones()).map((t) => t.toJson()).toList(),
          );
          final mergedFromKeys = {
            for (final t in localTombstones) '${t.table}|${t.rowKey}',
          };
          final outcome = const SyncMerger().merge(
            local: branch,
            remote: remote.snapshot,
            remoteTombstones: remoteTombstones,
            localTombstones: localTombstones,
          );
          await _apply(outcome);
          final reconciled = await _reconcileConcurrentFlows(branch, remote.snapshot, outcome);
          await _replaceTombstones(
            outcome.tombstones,
            mergedFromKeys: mergedFromKeys,
          );
          // Local data has changed even if the subsequent upload fails.
          if (outcome.dataChanged || reconciled > 0) {
            await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
          }
          if (reconciled > 0 || outcome.transactionsChanged) {
            await _dao.setSetting(historyFullRebuildKey, '1');
          }
          return (outcome: outcome, repaired: repaired, reconciled: reconciled);
        });
        final merged = outcome.outcome;
        localMerged = true;
        localDataChanged =
            localDataChanged || outcome.repaired || merged.dataChanged || outcome.reconciled > 0;
        changed += merged.changed + outcome.reconciled;
        conflicts += merged.conflicts;

        var rev = remote.rev;
        if (!SyncMerger.matchesRemote(merged, remote.snapshot, remote.tombstones)) {
          final push = await api.push(
            merged.tables,
            merged.tombstones.map((t) => t.toJson()).toList(),
            baseRev: rev,
          );
          if (!push.ok) continue; // Re-fetch and re-merge the newer revision.
          rev = push.rev;
          uploadedRev = rev;
        }

        await _dao.transaction(() async {
          await _dao.setSetting(SyncSettingsKeys.lastRev, '$rev');
          await _dao.setSetting(
            SyncSettingsKeys.lastSyncAt,
            DateTime.now().toIso8601String(),
          );
          await _dao.setSetting(SyncSettingsKeys.lastServerUrl, url);
        });
        return SyncResult(
          ok: true,
          rev: rev,
          conflicts: conflicts,
          changed: changed,
          dataChanged: localDataChanged,
          localMerged: true,
          uploaded: uploadedRev != null,
        );
      }
    } catch (e) {
      return failure(_failureMessage(e));
    }
    return failure('同步冲突：服务器被并发更新，请重试');
  }

  /// Replaces local synced tables with the authoritative server snapshot
  /// (e.g. immediately after rolling back the cloud revision, so stale local
  /// LWW timestamps do not overwrite the restored revision on the next sync).
  Future<SyncResult> forcePullFromRemote({
    ({String url, String? token})? target,
  }) async {
    final config =
        target ??
        await _dao.transaction<({String url, String? token})>(
          () async => (
            url: await _dao.getSetting(SyncSettingsKeys.serverUrl) ?? '',
            token: await _dao.getSetting(SyncSettingsKeys.token),
          ),
        );
    final url = config.url.trim();
    if (url.isEmpty) {
      return SyncResult.fail('未配置同步服务器地址');
    }
    final api = _apiFactory(url, config.token);
    try {
      final remote = await api.fetch();
      final remoteTombstones = _parseTombstones(remote.tombstones);
      var imported = 0;
      await _dao.transaction(() async {
        // Clear all synced tables and local tombstones directly so we never
        // mint fresh `deletedAt = now` tombstones that would later wipe the
        // older restored rows on the next normal LWW sync.
        await _dao.deleteAllTransactions();
        await _dao.deleteAllHoldings();
        await _dao.deleteAllInstruments();
        await _dao.deleteAllAccounts();
        await _dao.deleteAllSnapshots();
        await _dao.deleteAllAlertEvents();
        await _dao.deleteAllAlertRules();
        await _dao.deleteAllTombstones();
        await _dao.deleteAllLedgerEvents();
        await _dao.deleteSetting(SyncSettingsKeys.lastEventSeq);
        for (final table in SyncTables.all) {
          final rows =
              (remote.snapshot[table] as List?)
                  ?.whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList() ??
              const <Map<String, dynamic>>[];
          for (final row in rows) {
            await _upsertLocalRow(table, row, force: true);
            imported++;
          }
        }
        for (final t in remoteTombstones) {
          await _dao.upsertTombstone(
            t.table,
            t.rowKey,
            deletedAt: t.deletedAt,
          );
        }
        await _dao.backfillInstrumentsForAllHoldings();
        final restoredSnapshots =
            (remote.snapshot[SyncTables.snapshots] as List?) ?? const [];
        final restoredHoldings =
            (remote.snapshot[SyncTables.holdings] as List?) ?? const [];
        await _dao.setSetting(
          historySyncDirtyKey,
          restoredSnapshots.isNotEmpty || restoredHoldings.isEmpty
              ? historyDirtyClear
              : historyDirtySet,
        );
        await _dao.setSetting(historyFullRebuildKey, '0');
        await _dao.setSetting(SyncSettingsKeys.lastRev, '${remote.rev}');
        await _dao.setSetting(
          SyncSettingsKeys.lastSyncAt,
          DateTime.now().toIso8601String(),
        );
        await _dao.setSetting(SyncSettingsKeys.lastServerUrl, url);
      });
      return SyncResult(
        ok: true,
        rev: remote.rev,
        conflicts: 0,
        changed: imported,
        dataChanged: true,
        localMerged: true,
        uploaded: false,
      );
    } catch (e) {
      return SyncResult.fail(_failureMessage(e));
    } finally {
      api.close();
    }
  }

  Future<int> _reconcileConcurrentFlows(
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    MergeOutcome outcome,
  ) async {
    Iterable<Map<String, dynamic>> rows(Map<String, dynamic> snapshot, String table) =>
        (snapshot[table] as List? ?? const []).whereType<Map<String, dynamic>>();
    Map<int, HoldingRow> holdings(Map<String, dynamic> snapshot) => {
      for (final row in rows(snapshot, SyncTables.holdings).map(_rowToHolding))
        row.id: row,
    };
    Map<int, TransactionRow> transactions(Map<String, dynamic> snapshot) => {
      for (final row in rows(snapshot, SyncTables.transactions).map(_rowToTransaction))
        row.id: row,
    };
    final ({List<HoldingRow> holdings, List<TransactionRow> transactions})? reconciled;
    try {
      reconciled = await TransactionService(_dao).reconcileConcurrentFlows(
        localHoldings: holdings(local),
        remoteHoldings: holdings(remote),
        localTransactions: transactions(local),
        remoteTransactions: transactions(remote),
        mergedTransactions: rows(outcome.tables, SyncTables.transactions)
            .map(_rowToTransaction).toList(),
      );
    } on ArgumentError catch (error) {
      throw SyncException('两台设备的流水无法安全对账。请核对关联记录。\n${error.message}');
    }
    if (reconciled == null) return 0;
    for (final (table, updated) in [
      (SyncTables.holdings, reconciled.holdings.map(_formatter.holdingToRow)),
      (SyncTables.transactions, reconciled.transactions.map(_formatter.transactionToRow)),
    ]) {
      final byId = {for (final row in updated) row['id']: row};
      final existing = outcome.tables[table]!;
      for (var i = 0; i < existing.length; i++) {
        final replacement = byId[existing[i]['id']];
        if (replacement != null) existing[i] = replacement;
      }
    }
    return reconciled.holdings.length + reconciled.transactions.length;
  }

  Future<Map<String, dynamic>> _exportLocal() async {
    return _formatter.snapshot(
      accounts: await _dao.getAccounts(),
      holdings: await _dao.getHoldings(),
      transactions: await _dao.getTransactions(),
      snapshots: await _dao.getSnapshots(),
      alertRules: await _dao.getAlertRules(),
    );
  }

  /// Older clients allocated every ID from a local SQLite sequence. A
  /// different immutable creation time or different transaction contents
  /// distinguishes those collisions from edits to the same synced row.
  Future<bool> _repairLegacyIdCollisions(
    Map<String, dynamic> local,
    Map<String, dynamic> remote, {
    List<TombstoneEntry> remoteTombstones = const [],
  }) async {
    final accountIds = <int, int>{};
    final holdingIds = <int, int>{};
    var repaired = false;
    bool differentCreation(Map<String, dynamic> a, Map<String, dynamic> b) {
      final aDate = parseIso(a['createdAt']);
      final bDate = parseIso(b['createdAt']);
      return aDate != null && bDate != null && !aDate.isAtSameMomentAs(bDate);
    }

    bool remappedReference(Map<String, dynamic> row, String key, Map<int, int> ids) {
      return ids.containsKey((row[key] as num?)?.toInt());
    }

    Map<int, Map<String, dynamic>> indexTable(
      Map<String, dynamic> snapshot,
      String table,
    ) => {
      for (final row in (snapshot[table] as List? ?? const [])
          .whereType<Map<String, dynamic>>())
        if (row['id'] is int) row['id'] as int: row,
    };

    final localHoldingsById = indexTable(local, SyncTables.holdings);
    final remoteHoldingsById = indexTable(remote, SyncTables.holdings);

    bool sameDedupHolding(Object? localRef, Object? remoteRef) {
      if (localRef == remoteRef) return true;
      final lid = (localRef as num?)?.toInt();
      final rid = (remoteRef as num?)?.toInt();
      if (lid == null || rid == null) return false;
      final lh = localHoldingsById[lid];
      final rh = remoteHoldingsById[rid];
      if (lh == null || rh == null) return false;
      final lk = SyncMerger.holdingDedupKey(lh);
      final rk = SyncMerger.holdingDedupKey(rh);
      return lk != null && lk == rk;
    }

    final remoteTombstoneIdsByTable = <String, Set<int>>{};
    for (final tomb in remoteTombstones) {
      final id = int.tryParse(tomb.rowKey);
      if (id != null) {
        (remoteTombstoneIdsByTable[tomb.table] ??= <int>{}).add(id);
      }
    }

    for (final table in [
      SyncTables.accounts, SyncTables.holdings, SyncTables.transactions,
      SyncTables.alertRules,
    ]) {
      final localRows = indexTable(local, table);
      final remoteRows = indexTable(remote, table);
      final remoteDeadIds = remoteTombstoneIdsByTable[table] ?? const <int>{};
      final used = {...localRows.keys, ...remoteRows.keys, ...remoteDeadIds};
      for (final entry in localRows.entries) {
        final id = entry.key;
        final row = entry.value;
        final other = remoteRows[id];
        final parentRemapped = switch (table) {
          SyncTables.holdings => remappedReference(row, 'accountId', accountIds),
          SyncTables.transactions =>
            remappedReference(row, 'accountId', accountIds) ||
                ['holdingId', 'cashSourceId', 'cashTargetId'].any(
                  (field) => remappedReference(row, field, holdingIds),
                ),
          _ => false,
        };
        if (other == null) {
          // A child of a rekeyed parent colliding with an unrelated remote
          // tombstone must also be rekeyed, or merge will delete the local row.
          if (!parentRemapped || !remoteDeadIds.contains(id)) continue;
        } else if (table == SyncTables.transactions) {
          const scalarImmutable = [
            'accountId', 'type', 'quantity', 'price', 'amount', 'currency',
          ];
          const holdingRefFields = ['holdingId', 'cashSourceId', 'cashTargetId'];
          final order = (row['recordedAtMicros'] as num?)?.toInt();
          final otherOrder = (other['recordedAtMicros'] as num?)?.toInt();
          // A holding may legitimately be repointed by sync dedup. Only
          // compare the existing numeric links on legacy transactions, and
          // allow holding refs that point to the same dedup holding identity.
          final originalKey = row['legacySyncKey'] as String?;
          final otherKey = other['legacySyncKey'] as String?;
          final incompatible = switch ((order, otherOrder, originalKey, otherKey)) {
            (final int a, final int b, _, _) => a != b,
            (_, _, final String a, final String b) => !_legacyKeysEqual(a, b),
            (_, _, final String key, null) || (_, _, null, final String key) =>
              !_matchesLegacyEdit(row, other, key),
            _ =>
              scalarImmutable.any((field) => row[field] != other[field]) ||
                  holdingRefFields.any(
                    (field) => !sameDedupHolding(row[field], other[field]),
                  ),
          };
          if (!incompatible && !parentRemapped) {
            continue;
          }
        } else if (!differentCreation(row, other) && !parentRemapped) {
          continue;
        }
        var replacement = AssetDao.newSyncId();
        while (!used.add(replacement)) {
          replacement = AssetDao.newSyncId();
        }
        switch (table) {
          case SyncTables.accounts:
            await _dao.rekeySyncAccount(id, replacement);
            accountIds[id] = replacement;
          case SyncTables.holdings:
            await _dao.rekeySyncHolding(id, replacement);
            holdingIds[id] = replacement;
          case SyncTables.transactions:
            await _dao.rekeySyncTransaction(id, replacement);
          case SyncTables.alertRules:
            await _dao.rekeySyncAlertRule(id, replacement);
        }
        repaired = true;
      }
    }
    if (!repaired) return false;
    if (holdingIds.isNotEmpty) {
      for (final snapshot in await _dao.getSnapshots()) {
        final values = snapshotHoldingValues(snapshot);
        if (values == null ||
            !values.any((value) => holdingIds.containsKey(value.holdingId))) {
          continue;
        }
        final rewritten = encodeHoldingValues([
          for (final value in values)
            DayHoldingValue(
              holdingId: holdingIds[value.holdingId] ?? value.holdingId,
              name: value.name,
              type: value.type,
              value: value.value,
              cost: value.cost,
              liability: value.liability,
              realizedProfit: value.realizedProfit,
              profitAdjustment: value.profitAdjustment,
            ),
        ]);
        await _dao.upsertSnapshot(
          snapshot.copyWith(holdingValues: Value(rewritten)).toCompanion(true),
        );
      }
    }
    await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
    return true;
  }

  static bool _matchesLegacyEdit(
    Map<String, dynamic> row,
    Map<String, dynamic> other,
    String originalKey,
  ) {
    final currentKey = legacyTransactionSyncKey(_rowToTransaction(row));
    final otherKey = legacyTransactionSyncKey(_rowToTransaction(other));
    // Legacy peers can return an already corrected row without the new key,
    // and Native vs Web JSON-encode integer-valued doubles differently
    // ("100.0" vs "100"), so compare decoded arrays numerically when needed.
    return _legacyKeysEqual(currentKey, otherKey) ||
        _legacyKeysEqual(
          originalKey,
          row['legacySyncKey'] == null ? currentKey : otherKey,
        );
  }

  static bool _legacyKeysEqual(String a, String b) {
    if (a == b) return true;
    try {
      final da = jsonDecode(a);
      final db = jsonDecode(b);
      if (da is! List || db is! List || da.length != db.length) return false;
      for (var i = 0; i < da.length; i++) {
        if (da[i] != db[i]) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _apply(MergeOutcome outcome) async {
    final deletedAccounts = {
      for (final t in outcome.tombstones)
        if (t.table == SyncTables.accounts) t.rowKey,
    };
    final deletedHoldings = {
      for (final t in outcome.tombstones)
        if (t.table == SyncTables.holdings) t.rowKey,
    };
    for (final row in outcome.tables[SyncTables.holdings] ?? const []) {
      if (deletedAccounts.contains('${row['accountId']}')) {
        throw SyncException('同步发现仍在使用的账户或持仓已被另一台设备删除，请先核对关联流水');
      }
    }
    for (final row in outcome.tables[SyncTables.transactions] ?? const []) {
      if (deletedAccounts.contains('${row['accountId']}') ||
          ['holdingId', 'cashSourceId', 'cashTargetId'].any(
            (field) => deletedHoldings.contains('${row[field]}'),
          )) {
        throw SyncException('同步发现仍在使用的账户或持仓已被另一台设备删除，请先核对关联流水');
      }
    }

    // The merged tombstones decide exactly which rows to delete. Do not
    // cascade here: holding dedup may have retargeted currently linked flows.
    // Dedup drops must NOT write a local tombstone, or the dropped holding ID
    // leaks into future syncs as a deletion against peers.
    for (final table in SyncTables.all.reversed) {
      for (final key in outcome.deletedKeys[table] ?? const <String>[]) {
        await _deleteLocalRow(
          table,
          key,
          writeTombstone: !(table == SyncTables.holdings &&
              outcome.dedupeHoldingKeys.contains(key)),
        );
      }
    }
    // Mid-sync guard: the merge decided on a snapshot taken before this
    // transaction ran. A deletion recorded locally while the sync was in
    // flight must still win over the stale merged re-insertion (otherwise
    // the row resurrects). A live row newer than its tombstone still wins.
    final localTombstones = {
      for (final t in await _dao.getTombstones()) '${t.table}|${t.rowKey}': t,
    };
    for (final table in SyncTables.all) {
      for (final row
          in outcome.tables[table] ?? const <Map<String, dynamic>>[]) {
        final tomb = localTombstones['$table|${syncRowKey(table, row)}'];
        final updatedAt = parseIso(row['updatedAt']) ?? DateTime.now();
        if (tomb != null && !updatedAt.isAfter(tomb.deletedAt)) {
          continue; // deleted locally after the merge snapshot: keep it deleted
        }
        await _upsertLocalRow(table, row);
      }
    }
  }

  Future<void> _deleteLocalRow(
    String table,
    String key, {
    bool writeTombstone = true,
  }) async {
    switch (table) {
      case SyncTables.accounts:
        {
          final id = int.tryParse(key);
          if (id == null) return;
          await _dao.deleteAccountRowOnly(id);
        }
      case SyncTables.holdings:
        {
          final id = int.tryParse(key);
          if (id == null) return;
          await _dao.deleteHoldingRowOnly(id, writeTombstone: writeTombstone);
        }
      case SyncTables.transactions:
        {
          final id = int.tryParse(key);
          if (id == null) return;
          await _dao.deleteTransaction(id);
        }
      case SyncTables.snapshots:
        {
          final parts = key.split('|');
          final date = parts[0];
          final currency = parts.length > 1 ? parts[1] : 'CNY';
          await _dao.deleteSnapshot(date, currency);
        }
      case SyncTables.alertRules:
        {
          final id = int.tryParse(key);
          if (id == null) return;
          await _dao.deleteAlertRule(id);
        }
    }
  }

  Future<void> _upsertLocalRow(
    String table,
    Map<String, dynamic> row, {
    bool force = false,
  }) async {
    final updatedAt = parseIso(row['updatedAt']) ?? DateTime.now();
    switch (table) {
      case SyncTables.accounts:
        final id = (row['id'] as num?)?.toInt();
        if (id == null) return;
        final account = await _dao.getAccount(id);
        if (account != null) {
          // Mid-sync guard: a local row edited while the sync was in flight
          // (newer updatedAt) must not be rolled back by stale merged state.
          if (!force && account.updatedAt.isAfter(updatedAt)) return;
          await _dao.updateAccount(_rowToAccount(row), now: updatedAt);
        } else {
          await _dao.createAccount(
            AccountsCompanion.insert(
              id: Value(id),
              uuid: row['uuid'] == null
                  ? const Value.absent()
                  : Value(row['uuid'].toString()),
              name: row['name']?.toString() ?? '',
              type: row['type']?.toString() ?? 'cash',
              currency: Value(row['currency']?.toString() ?? 'CNY'),
              isOperating: row['isOperating'] == null
                  ? const Value.absent()
                  : Value(row['isOperating'] == true),
              note: row['note'] == null
                  ? const Value.absent()
                  : Value(row['note'].toString()),
              createdAt: Value(parseIso(row['createdAt']) ?? DateTime.now()),
              updatedAt: Value(updatedAt),
            ),
          );
        }
      case SyncTables.holdings:
        final id = (row['id'] as num?)?.toInt();
        if (id == null) return;
        final holding = await _dao.getHolding(id);
        if (holding != null) {
          if (!force && holding.updatedAt.isAfter(updatedAt)) return;
          await _dao.updateHolding(_rowToHolding(row), now: updatedAt);
        } else {
          await _dao.createHolding(
            HoldingsCompanion.insert(
              id: Value(id),
              uuid: row['uuid'] == null
                  ? const Value.absent()
                  : Value(row['uuid'].toString()),
              instrumentUuid: row['instrumentUuid'] == null
                  ? const Value.absent()
                  : Value(row['instrumentUuid'].toString()),
              accountId: (row['accountId'] as num?)?.toInt() ?? 0,
              name: row['name']?.toString() ?? '',
              assetType: row['assetType']?.toString() ?? 'cash',
              marketSource: Value(row['marketSource']?.toString() ?? 'manual'),
              symbol: row['symbol'] == null
                  ? const Value.absent()
                  : Value(row['symbol'].toString()),
              quantity: Value((row['quantity'] as num?)?.toDouble() ?? 0),
              costPrice: Value((row['costPrice'] as num?)?.toDouble() ?? 0),
              costRecorded: Value(
                row['costRecorded'] == null
                    // Rows from a peer still on the old schema carried the "0
                    // means unset" rule; backfill the flag from exactly that.
                    ? ((row['costPrice'] as num?)?.toDouble() ?? 0) > 0
                    : row['costRecorded'] == true,
              ),
              latestPrice: Value((row['latestPrice'] as num?)?.toDouble() ?? 0),
              manualNavHistory: Value(row['manualNavHistory'] as String?),
              costFxRate: row['costFxRate'] == null
                  ? const Value.absent()
                  : Value((row['costFxRate'] as num).toDouble()),
              purchaseDate: parseIso(row['purchaseDate']) == null
                  ? const Value.absent()
                  : Value(parseIso(row['purchaseDate'])!),
              riskLevel: row['riskLevel'] == null
                  ? const Value.absent()
                  : Value(row['riskLevel'].toString()),
              categoryOverride: row['categoryOverride'] == null
                  ? const Value.absent()
                  : Value(row['categoryOverride'].toString()),
              currency: Value(row['currency']?.toString() ?? 'CNY'),
              note: row['note'] == null
                  ? const Value.absent()
                  : Value(row['note'].toString()),
              archived: Value(row['archived'] == true),
              createdAt: Value(parseIso(row['createdAt']) ?? DateTime.now()),
              updatedAt: Value(updatedAt),
            ),
          );
        }
      case SyncTables.transactions:
        final id = (row['id'] as num?)?.toInt();
        if (id == null) return;
        final incoming = _rowToTransaction(row).copyWith(updatedAt: updatedAt);
        final txn = await _dao.getTransaction(id);
        if (txn == null) {
          await _dao.createTransaction(incoming.toCompanion(false));
        } else if (force || !txn.updatedAt.isAfter(updatedAt)) {
          await _dao.updateTransaction(incoming, now: updatedAt);
        }
      case SyncTables.snapshots:
        final date = row['date']?.toString() ?? '';
        if (date.isEmpty) return;
        final currency = row['currency']?.toString() ?? 'CNY';
        await _dao.upsertSnapshot(
          SnapshotsCompanion.insert(
            date: date,
            currency: Value(currency),
            totalValue: (row['totalValue'] as num?)?.toDouble() ?? 0,
            totalCost: (row['totalCost'] as num?)?.toDouble() ?? 0,
            liabilities: Value((row['liabilities'] as num?)?.toDouble() ?? 0),
            holdingValues: Value(row['holdingValues'] as String?),
            realizedProfit: Value((row['realizedProfit'] as num?)?.toDouble()),
            profitAdjustment: Value((row['profitAdjustment'] as num?)?.toDouble()),
            createdAt: Value(parseIso(row['createdAt']) ?? DateTime.now()),
          ),
        );
      case SyncTables.alertRules:
        final id = (row['id'] as num?)?.toInt();
        if (id == null) return;
        final rule = await _dao.getAlertRule(id);
        if (rule != null) {
          if (!force && rule.updatedAt.isAfter(updatedAt)) return;
          await _dao.updateAlertRule(_rowToRule(row), now: updatedAt);
        } else {
          await _dao.createAlertRule(
            AlertRulesCompanion.insert(
              id: Value(id),
              uuid: row['uuid'] == null
                  ? const Value.absent()
                  : Value(row['uuid'].toString()),
              type: row['type']?.toString() ?? 'concentration',
              name: row['name']?.toString() ?? '',
              params: Value(row['params']?.toString() ?? '{}'),
              enabled: Value(row['enabled'] == true),
              createdAt: Value(parseIso(row['createdAt']) ?? DateTime.now()),
              updatedAt: Value(updatedAt),
            ),
          );
        }
    }
  }

  /// Merges the merged tombstone list into the local store instead of
  /// clearing and rebuilding it: a tombstone recorded locally while the
  /// sync was in flight (user deleted a row mid-sync) must survive.
  /// Local-only tombstones that the merged set no longer carries were
  /// beaten by a live row during the merge and are dropped. Tombstones
  /// older than [gcWindow] are garbage-collected — both sides have long
  /// converged on those deletions, and the lists otherwise only grow.
  Future<void> _replaceTombstones(
    List<TombstoneEntry> merged, {
    Set<String> mergedFromKeys = const {},
  }) async {
    final gcBefore = DateTime.now().subtract(const Duration(days: 180));
    final incoming = merged.where((t) => t.deletedAt.isAfter(gcBefore));
    final existing = {
      for (final t in await _dao.getTombstones()) '${t.table}|${t.rowKey}': t,
    };
    for (final t in incoming) {
      final current = existing['${t.table}|${t.rowKey}'];
      if (current == null || t.deletedAt.isAfter(current.deletedAt)) {
        await _dao.upsertTombstone(t.table, t.rowKey, deletedAt: t.deletedAt);
      }
      existing.remove('${t.table}|${t.rowKey}');
    }
    for (final entry in existing.entries) {
      final stale = entry.value;
      // Drop tombstones beaten by a live row during this merge (present in
      // [mergedFromKeys] but dropped from [merged]) as well as expired >180d
      // entries; keep only genuinely new mid-sync tombstones.
      if (stale.deletedAt.isBefore(gcBefore) ||
          mergedFromKeys.contains(entry.key)) {
        await _dao.deleteTombstoneRow(stale);
      }
    }
  }

  static List<TombstoneEntry> _parseTombstones(List<dynamic> raw) =>
      raw.map(TombstoneEntry.fromJson).whereType<TombstoneEntry>().toList();

  // Row -> data class conversions (kept here to avoid touching the DAO).
  static AccountRow _rowToAccount(Map<String, dynamic> row) => AccountRow(
    id: (row['id'] as num).toInt(),
    uuid: row['uuid'] as String?,
    name: row['name']?.toString() ?? '',
    type: row['type']?.toString() ?? 'cash',
    currency: row['currency']?.toString() ?? 'CNY',
    isOperating: row['isOperating'] as bool?,
    note: row['note'] as String?,
    createdAt: parseIso(row['createdAt']) ?? DateTime.now(),
    updatedAt: parseIso(row['updatedAt']) ?? DateTime.now(),
  );

  static HoldingRow _rowToHolding(Map<String, dynamic> row) => HoldingRow(
    id: (row['id'] as num).toInt(),
    uuid: row['uuid'] as String?,
    instrumentUuid: row['instrumentUuid'] as String?,
    accountId: (row['accountId'] as num?)?.toInt() ?? 0,
    name: row['name']?.toString() ?? '',
    assetType: row['assetType']?.toString() ?? 'cash',
    marketSource: row['marketSource']?.toString() ?? 'manual',
    symbol: row['symbol'] as String?,
    quantity: (row['quantity'] as num?)?.toDouble() ?? 0,
    costPrice: (row['costPrice'] as num?)?.toDouble() ?? 0,
    costRecorded: row['costRecorded'] == null
        ? ((row['costPrice'] as num?)?.toDouble() ?? 0) > 0
        : row['costRecorded'] == true,
    latestPrice: (row['latestPrice'] as num?)?.toDouble() ?? 0,
    manualNavHistory: row['manualNavHistory'] as String?,
    costFxRate: (row['costFxRate'] as num?)?.toDouble(),
    purchaseDate: parseIso(row['purchaseDate']),
    riskLevel: row['riskLevel'] as String?,
    categoryOverride: row['categoryOverride'] as String?,
    currency: row['currency']?.toString() ?? 'CNY',
    note: row['note'] as String?,
    archived: row['archived'] == true,
    createdAt: parseIso(row['createdAt']) ?? DateTime.now(),
    updatedAt: parseIso(row['updatedAt']) ?? DateTime.now(),
  );

  static TransactionRow _rowToTransaction(Map<String, dynamic> row) =>
      TransactionRow(
        id: (row['id'] as num).toInt(),
        uuid: row['uuid'] as String?,
        accountId: (row['accountId'] as num?)?.toInt() ?? 0,
        holdingId: (row['holdingId'] as num?)?.toInt(),
        cashSourceId: (row['cashSourceId'] as num?)?.toInt(),
        cashTargetId: (row['cashTargetId'] as num?)?.toInt(),
        type: row['type']?.toString() ?? 'transfer_in',
        quantity: (row['quantity'] as num?)?.toDouble(),
        price: (row['price'] as num?)?.toDouble(),
        amount: (row['amount'] as num?)?.toDouble() ?? 0,
        currency: row['currency']?.toString() ?? 'CNY',
        occurredAt: parseIso(row['occurredAt']) ?? DateTime.now(),
        note: row['note'] as String?,
        costMoved: row['costMoved'] == null ? true : row['costMoved'] == true,
        costMovedAmount: (row['costMovedAmount'] as num?)?.toDouble(),
        internalMove: row['internalMove'] == true,
        redemptionGroup: row['redemptionGroup'] as String?,
        opensHolding: row['opensHolding'] as bool?,
        recordedAtMicros: (row['recordedAtMicros'] as num?)?.toInt(),
        legacySyncKey: row['legacySyncKey'] as String?,
        ledgerUpdatedAt: parseIso(row['ledgerUpdatedAt']),
        externalSellPrincipal: (row['externalSellPrincipal'] as num?)?.toDouble(),
        updatedAt: parseIso(row['updatedAt']) ?? DateTime.now(),
      );

  static AlertRuleRow _rowToRule(Map<String, dynamic> row) => AlertRuleRow(
    id: (row['id'] as num).toInt(),
    uuid: row['uuid'] as String?,
    type: row['type']?.toString() ?? 'concentration',
    name: row['name']?.toString() ?? '',
    params: row['params']?.toString() ?? '{}',
    enabled: row['enabled'] == true,
    createdAt: parseIso(row['createdAt']) ?? DateTime.now(),
    updatedAt: parseIso(row['updatedAt']) ?? DateTime.now(),
  );
}
