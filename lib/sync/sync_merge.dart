import '../core/nav_history.dart';
import 'sync_format.dart';

/// A tombstone entry as transmitted over the wire.
class TombstoneEntry {
  const TombstoneEntry({
    required this.table,
    required this.rowKey,
    required this.deletedAt,
  });

  final String table;
  final String rowKey;
  final DateTime deletedAt;

  Map<String, dynamic> toJson() => {
    'table': table,
    'rowKey': rowKey,
    'deletedAt': deletedAt.toIso8601String(),
  };

  static TombstoneEntry? fromJson(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final table = '${value['table']}';
    // Only entries for a known sync table participate in merges; garbage
    // pushed by a broken client must not silently disable real deletions.
    if (!SyncTables.all.contains(table)) return null;
    // drift DataClass.toJson emits DateTime as epoch milliseconds; the
    // wire format uses ISO-8601 — accept both.
    final raw = value['deletedAt'];
    final DateTime? deletedAt;
    if (raw is num) {
      deletedAt = DateTime.fromMillisecondsSinceEpoch(raw.toInt());
    } else {
      deletedAt = parseIso(raw);
    }
    if (deletedAt == null) return null;
    return TombstoneEntry(
      table: table,
      rowKey: '${value['rowKey']}',
      deletedAt: deletedAt,
    );
  }
}

/// Merge outcome for one table.
class MergedTable {
  const MergedTable({
    required this.rows,
    required this.deleteKeys,
    required this.conflicts,
    required this.changed,
  });

  /// Rows that must exist locally after the merge (keyed map not needed).
  final List<Map<String, dynamic>> rows;

  /// Local row keys that must be deleted (a tombstone or a newer remote
  /// deletion won).
  final List<String> deleteKeys;

  /// How many keys were edited on both sides (LWW picked the newer one).
  final int conflicts;

  /// How many rows changed locally compared to before the merge.
  final int changed;
}

/// Outcome of a full snapshot merge.
class MergeOutcome {
  const MergeOutcome({
    required this.tables,
    required this.deletedKeys,
    required this.tombstones,
    required this.conflicts,
    required this.changed,
    required this.dataChanged,
    this.transactionsChanged = false,
    this.dedupeHoldingKeys = const {},
  });

  /// Merged rows per synced table.
  final Map<String, List<Map<String, dynamic>>> tables;

  /// Local row keys to delete, per table.
  final Map<String, List<String>> deletedKeys;

  /// Merged tombstone list to store locally and push to the server.
  final List<TombstoneEntry> tombstones;

  final int conflicts;
  final int changed;

  /// Whether any source-of-truth row (accounts/holdings/transactions/rules)
  /// changed locally — i.e. excluding the derived snapshots table, whose
  /// `createdAt` differences make it "change" on every merge even when the
  /// values are identical. Used to trigger a local history rebuild.
  final bool dataChanged;

  /// Whether any transaction row changed locally as a result of remote changes
  /// (e.g. a peer migrated/corrected historical flows). Triggers a full history
  /// rebuild and prevents stale pre-migration local snapshots from overwriting
  /// the remote's newer post-migration snapshots.
  final bool transactionsChanged;

  /// Holding ids dropped by entity-level dedup (see [_dedupeHoldings]).
  /// Their transactions were re-pointed to the surviving holding in
  /// [tables], so applying these deletions must NOT cascade into the flows
  /// (a cascade would tombstone them and the guard would drop the rewritten
  /// re-insertion, losing the history).
  final Set<String> dedupeHoldingKeys;
}

/// Last-write-wins merge of a local snapshot against a remote one.
///
/// Rules:
/// - Deletions are considered as the union of local and remote tombstones
///   (newer deletion time per key wins), so a locally deleted row is never
///   resurrected by the remote's still-live copy.
/// - A tombstone beats a live row when its deletion time is newer; an older
///   tombstone is dropped (the row wins and is re-created on the remote).
/// - Otherwise the row with the newer `updatedAt` wins; a row only present
///   on one side is kept/added.
/// - When both sides modified the same row with different content, the
///   conflict counter is bumped (the newer one still wins silently).
/// - `latestPrice` is volatile market data and is ignored when comparing
///   row content, so price-only differences are neither conflicts nor edits.
class SyncMerger {
  const SyncMerger();

  /// Compare the final wire rows (including reconciled flows and prices).
  /// Local change counts alone cannot detect pending uploads or deletions.
  static bool matchesRemote(
    MergeOutcome merged,
    Map<String, dynamic> snapshot,
    List<dynamic> tombstones,
  ) {
    for (final table in SyncTables.all) {
      final rows = merged.tables[table]!;
      final remote = _rowsOf(snapshot, table);
      if (rows.length != remote.length) return false;
      final byKey = {for (final row in remote) syncRowKey(table, row): row};
      if (byKey.length != rows.length) return false;
      for (final row in rows) {
        if (!_sameValue(row, byKey[syncRowKey(table, row)])) return false;
      }
    }
    if (merged.tombstones.length != tombstones.length) return false;
    final deleted = {
      for (final t in merged.tombstones) (t.table, t.rowKey): t.deletedAt,
    };
    for (final raw in tombstones) {
      final t = TombstoneEntry.fromJson(raw);
      if (t == null ||
          deleted.remove((t.table, t.rowKey))?.isAtSameMomentAs(t.deletedAt) != true) {
        return false;
      }
    }
    return true;
  }

  /// Merges [local] and [remote] snapshots with the tombstone lists.
  MergeOutcome merge({
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
    required List<TombstoneEntry> remoteTombstones,
    required List<TombstoneEntry> localTombstones,
  }) {
    // The per-key tombstone union (newer deletedAt wins) drives the merge.
    // Using only the remote list would resurrect a row that was deleted
    // locally: the remote snapshot still carries its live copy, and without
    // the local tombstone in the merge the row would be re-created.
    final tombstoneMap = <String, TombstoneEntry>{};
    for (final t in [...remoteTombstones, ...localTombstones]) {
      final key = '${t.table}:${t.rowKey}';
      final existing = tombstoneMap[key];
      if (existing == null || t.deletedAt.isAfter(existing.deletedAt)) {
        tombstoneMap[key] = t;
      }
    }

    final tables = <String, List<Map<String, dynamic>>>{};
    final deletedKeys = <String, List<String>>{};
    var conflicts = 0;
    var changed = 0;
    var dataChanged = false;
    var transactionsChanged = false;
    var localTransactionsNewer = false;
    DateTime? maxRemoteLedgerAt;

    for (final table in SyncTables.all) {
      final localRows = _rowsOf(local, table);
      final remoteRows = _rowsOf(remote, table);
      final remoteSnapshotsRebuiltAfterLedger =
          maxRemoteLedgerAt != null &&
          remoteRows.any((r) => !_updatedAt(r).isBefore(maxRemoteLedgerAt!));
      final preferRemoteSnapshots =
          table == SyncTables.snapshots &&
          transactionsChanged &&
          !localTransactionsNewer &&
          remoteSnapshotsRebuiltAfterLedger;
      final merged = mergeTable(
        table: table,
        localRows: localRows,
        remoteRows: remoteRows,
        tombstones: tombstoneMap.values.toList(),
        preferRemote: preferRemoteSnapshots,
      );
      tables[table] = merged.rows;
      deletedKeys[table] = merged.deleteKeys;
      conflicts += merged.conflicts;
      changed += merged.changed;
      if (table != SyncTables.snapshots && merged.changed > 0) {
        dataChanged = true;
      }
      if (table == SyncTables.transactions && merged.changed > 0) {
        transactionsChanged = true;
        final localByKey = {
          for (final r in localRows) syncRowKey(table, r): r,
        };
        final remoteByKey = {
          for (final r in remoteRows) syncRowKey(table, r): r,
        };
        if (merged.rows.length != remoteRows.length) {
          localTransactionsNewer = true;
        }
        for (final row in merged.rows) {
          final k = syncRowKey(table, row);
          final remoteRow = remoteByKey[k];
          if (remoteRow == null || !_same(row, remoteRow)) {
            localTransactionsNewer = true;
            break;
          }
          final localRow = localByKey[k];
          if (localRow == null || !_same(localRow, remoteRow)) {
            final ledgerTs =
                parseIso(remoteRow['ledgerUpdatedAt']) ?? _updatedAt(remoteRow);
            if (maxRemoteLedgerAt == null ||
                ledgerTs.isAfter(maxRemoteLedgerAt)) {
              maxRemoteLedgerAt = ledgerTs;
            }
          }
        }
        // Remote-only transaction deletions (via remote tombstones) also
        // advance the remote ledger watermark so rebuilt cloud snapshots win
        // over stale local pre-deletion snapshots.
        if (!localTransactionsNewer) {
          for (final delKey in merged.deleteKeys) {
            final tomb = tombstoneMap['$table:$delKey'];
            if (tomb == null) continue;
            if (maxRemoteLedgerAt == null ||
                tomb.deletedAt.isAfter(maxRemoteLedgerAt)) {
              maxRemoteLedgerAt = tomb.deletedAt;
            }
          }
        }
      }
    }

    // Copies of the same position can have different IDs on each device.
    // Keep their transaction history by repointing references before deletion.
    final deduped = _dedupeHoldings(tables[SyncTables.holdings] ?? const []);
    if (deduped.removedKeys.isNotEmpty) {
      tables[SyncTables.holdings] = deduped.rows;
      deletedKeys[SyncTables.holdings] = [
        ...?deletedKeys[SyncTables.holdings],
        ...deduped.removedKeys,
      ];
      // 改写交易引用：loser 持仓下的全部流水转移到 winner 名下。
      if (deduped.idRewrite.isNotEmpty) {
        final txns =
            tables[SyncTables.transactions] ?? const <Map<String, dynamic>>[];
        tables[SyncTables.transactions] = [
          for (final t in txns) _rewriteHoldingRefs(t, deduped.idRewrite),
        ];
      }
      dataChanged = true;
    }

    // Drop a tombstone when the merged row is alive and newer than the
    // tombstone (the row win is propagated by simply not carrying the
    // tombstone).
    final mergedRowsByKey = <String, Map<String, dynamic>>{};
    for (final table in SyncTables.all) {
      for (final row in tables[table]!) {
        mergedRowsByKey['$table:${syncRowKey(table, row)}'] = row;
      }
    }
    tombstoneMap.removeWhere((key, t) {
      final row = mergedRowsByKey[key];
      return row != null && _updatedAt(row).isAfter(t.deletedAt);
    });

    return MergeOutcome(
      tables: tables,
      deletedKeys: deletedKeys,
      tombstones: tombstoneMap.values.toList(),
      conflicts: conflicts,
      changed: changed,
      dataChanged: dataChanged,
      transactionsChanged: transactionsChanged,
      dedupeHoldingKeys: deduped.removedKeys.toSet(),
    );
  }

  MergedTable mergeTable({
    required String table,
    required List<Map<String, dynamic>> localRows,
    required List<Map<String, dynamic>> remoteRows,
    required List<TombstoneEntry> tombstones,
    bool preferRemote = false,
  }) {
    final byKey = <String, Map<String, dynamic>>{
      for (final r in localRows) syncRowKey(table, r): r,
    };
    final remoteByKey = <String, Map<String, dynamic>>{
      for (final r in remoteRows) syncRowKey(table, r): r,
    };
    final tombstoneByKey = {
      for (final t in tombstones.where((t) => t.table == table)) t.rowKey: t,
    };

    final merged = <String, Map<String, dynamic>>{};
    final deleteKeys = <String>[];
    var conflicts = 0;
    var changed = 0;

    for (final key in {...byKey.keys, ...remoteByKey.keys}) {
      final local = byKey[key];
      final remote = remoteByKey[key];
      final tombstone = tombstoneByKey[key];

      if (tombstone != null) {
        final localTs = local == null ? null : _updatedAt(local);
        final remoteTs = remote == null ? null : _updatedAt(remote);
        // The tombstone wins when no live row is newer than it.
        final tombWins =
            (localTs == null || !localTs.isAfter(tombstone.deletedAt)) &&
            (remoteTs == null || !remoteTs.isAfter(tombstone.deletedAt));
        if (tombWins) {
          if (local != null) {
            deleteKeys.add(key);
            changed++;
          }
          continue; // deleted on both sides / tombstone wins
        }
        // The live row is newer than the tombstone: keep the row and let
        // the tombstone be dropped by the caller.
        final winner = _newerOf(local, remote);
        if (winner != null) {
          merged[key] = winner;
          if (local != null && remote != null && !_same(local, remote)) {
            conflicts++;
          }
          if (local == null || !_same(local, winner)) changed++;
        }
        continue;
      }

      if (local == null) {
        merged[key] = remote!;
        changed++;
        continue;
      }
      if (remote == null) {
        merged[key] = local;
        continue;
      }
      if (_same(local, remote)) {
        merged[key] = local;
        continue;
      }
      conflicts++;
      final winner = preferRemote ? remote : _newerOf(local, remote)!;
      merged[key] = winner;
      if (!_same(local, winner)) changed++;
    }

    return MergedTable(
      rows: merged.values.toList(),
      deleteKeys: deleteKeys,
      conflicts: conflicts,
      changed: changed,
    );
  }

  static DateTime _updatedAt(Map<String, dynamic> row) {
    final v = parseIso(row['updatedAt']);
    if (v != null && v.year >= 2000) return v;
    // Rows inserted without an explicit updatedAt (migration fallback,
    // legacy writes) carry the epoch default — fall back to createdAt so
    // last-write-wins still behaves sensibly.
    final created = parseIso(row['createdAt']);
    if (created != null) return created;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  static Map<String, dynamic>? _newerOf(
    Map<String, dynamic>? a,
    Map<String, dynamic>? b,
  ) {
    if (a == null) return b;
    if (b == null) return a;
    final at = _updatedAt(a);
    final bt = _updatedAt(b);
    final newer = bt.isAfter(at) ? b : a;
    final other = identical(newer, a) ? b : a;
    final winner = newer.containsKey('occurredAt')
        ? {
            ...newer,
            for (final field in ['redemptionGroup', 'opensHolding', 'recordedAtMicros', 'legacySyncKey'])
              if (newer[field] == null && other[field] != null)
                field: other[field],
          }
        : newer;
    final otherNav = other['manualNavHistory'];
    if (otherNav is! String ||
        winner['assetType'] != other['assetType'] ||
        winner['symbol'] != other['symbol'] ||
        winner['currency'] != other['currency']) {
      return winner;
    }
    final values = decodeNavHistory(otherNav);
    if (values.isEmpty) return winner;
    values.addAll(decodeNavHistory(winner['manualNavHistory'] as String?));
    return {...winner, 'manualNavHistory': encodeNavHistory(values)};
  }

  static bool _same(Map<String, dynamic>? a, Map<String, dynamic>? b) {
    if (a == null || b == null) return a == b;
    if (identical(a, b)) return true;
    final keys = <String>{...a.keys, ...b.keys}..remove('latestPrice');
    for (final k in keys) {
      if (!_sameValue(a[k], b[k])) return false;
    }
    return true;
  }

  /// JSON-independent value equality: numbers compare numerically (100.0
  /// == 100), objects/lists compare field-wise — a serialized-form change
  /// (key order, int vs double) no longer reads as a permanent conflict.
  static bool _sameValue(Object? x, Object? y) {
    if (identical(x, y)) return true;
    if (x is num && y is num) return x == y;
    if (x is Map && y is Map) {
      final keys = <Object?>{...x.keys, ...y.keys};
      for (final k in keys) {
        if (!_sameValue(x[k], y[k])) return false;
      }
      return true;
    }
    if (x is List && y is List) {
      if (x.length != y.length) return false;
      for (var i = 0; i < x.length; i++) {
        if (!_sameValue(x[i], y[i])) return false;
      }
      return true;
    }
    return x == y;
  }

  static List<Map<String, dynamic>> _rowsOf(
    Map<String, dynamic> snapshot,
    String table,
  ) {
    final v = snapshot[table];
    if (v is! List) return const [];
    return v.whereType<Map<String, dynamic>>().toList();
  }

  /// Deduplicates holdings that represent the SAME market instrument in the
  /// SAME account but carry different local auto-increment ids (one per
  /// device). The LWW key is the numeric id, so without this a device's
  /// "黄金ETF 518880" and the server's copy of it survive the merge as two
  /// rows — the duplicated holding behind a sync-triggered net-worth jump.
  ///
  /// Identity includes the account, market source, asset type, currency and
  /// symbol. The same numeric code can identify products in different feeds.
  /// Holdings without a symbol stay independent. Among the duplicates,
  /// the row with the newest `updatedAt` wins; the others' keys are returned
  /// for deletion (and are not pushed back). [idRewrite] maps each dropped
  /// holding id to the surviving one, so callers can re-point transactions
  /// and keep the dropped holding's history intact (see [merge]).
  static (Object?, Object?, Object?, Object?, String)? holdingDedupKey(
    Map<String, dynamic> row,
  ) {
    final symbol = row['symbol']?.toString().trim();
    if (symbol == null || symbol.isEmpty) return null;
    return (
      row['accountId'],
      row['marketSource'],
      row['assetType'],
      row['currency'],
      symbol,
    );
  }

  static ({
    List<Map<String, dynamic>> rows,
    List<String> removedKeys,
    Map<int, int> idRewrite,
  })
  _dedupeHoldings(List<Map<String, dynamic>> rows) {
    if (rows.length < 2) {
      return (rows: rows, removedKeys: const [], idRewrite: const {});
    }
    final removed = <String>[];
    final rewrite = <int, int>{};
    final index = <(Object?, Object?, Object?, Object?, String), int>{};
    final out = <Map<String, dynamic>>[];
    for (final row in rows) {
      final key = holdingDedupKey(row);
      if (key == null) {
        out.add(row);
        continue;
      }
      final position = index[key];
      if (position == null) {
        index[key] = out.length;
        out.add(row);
        continue;
      }
      final existing = out[position];
      final keep = _newerOf(existing, row)!;
      // Combining NAV observations can produce a copy of the winning row.
      final drop = keep['id'] == existing['id'] ? row : existing;
      out[position] = keep;
      final dropId = (drop['id'] as num?)?.toInt();
      final keepId = (keep['id'] as num?)?.toInt();
      removed.add('${drop['id']}');
      if (dropId != null && keepId != null && dropId != keepId) {
        rewrite[dropId] = keepId;
      }
    }
    return (rows: out, removedKeys: removed, idRewrite: rewrite);
  }

  static DateTime _wholeSecondUtc(DateTime dt) {
    final utc = dt.toUtc();
    return DateTime.fromMillisecondsSinceEpoch(
      (utc.millisecondsSinceEpoch ~/ 1000) * 1000,
      isUtc: true,
    );
  }

  /// Returns a copy of transaction row [t] with any reference to a dropped
  /// holding id (see [SyncMerger._dedupeHoldings.idRewrite]) replaced by the
  /// surviving id, so a deduplicated holding keeps its full flow history.
  static Map<String, dynamic> _rewriteHoldingRefs(
    Map<String, dynamic> t,
    Map<int, int> idRewrite,
  ) {
    if (idRewrite.isEmpty) return t;
    var changed = false;
    final copy = Map<String, dynamic>.of(t);
    for (final field in const ['holdingId', 'cashSourceId', 'cashTargetId']) {
      final raw = copy[field];
      if (raw == null) continue;
      final v = (raw as num).toInt();
      var to = v;
      while (idRewrite.containsKey(to)) {
        to = idRewrite[to]!;
      }
      if (to == v) continue;
      copy[field] = to;
      changed = true;
    }
    if (!changed) return t;
    // Bump updatedAt by at least 1 whole second so peers still holding the
    // un-rewritten transaction accept the repointed holding reference over LWW.
    final prev = _updatedAt(copy);
    final nowSec = _wholeSecondUtc(DateTime.now());
    final prevSec = _wholeSecondUtc(prev);
    final next = nowSec.isAfter(prevSec)
        ? nowSec
        : prevSec.add(const Duration(seconds: 1));
    copy['updatedAt'] = next.toIso8601String();
    return copy;
  }
}
