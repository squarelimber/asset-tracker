import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// Storage for both the legacy whole-snapshot sync protocol and the v2
/// revision-history + incremental UUIDv7 event-log protocol.
class SyncStore {
  SyncStore(String path, {this.maxRevisions = 50}) {
    _db = sqlite3.open(path);
    _db.execute('PRAGMA journal_mode = WAL;');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_state (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        rev INTEGER NOT NULL DEFAULT 0,
        snapshot TEXT NOT NULL DEFAULT '{}',
        tombstones TEXT NOT NULL DEFAULT '[]',
        updated_at TEXT NOT NULL
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_revisions (
        rev INTEGER PRIMARY KEY,
        snapshot TEXT NOT NULL,
        tombstones TEXT NOT NULL,
        device_id TEXT,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS sync_events (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        event_id TEXT NOT NULL UNIQUE,
        entity_table TEXT NOT NULL,
        entity_uuid TEXT NOT NULL,
        op TEXT NOT NULL,
        payload TEXT NOT NULL,
        hlc TEXT NOT NULL,
        device_id TEXT NOT NULL,
        received_at TEXT NOT NULL
      );
    ''');
    _db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_events_entity ON sync_events(entity_table, entity_uuid);',
    );
  }

  late final Database _db;

  /// Maximum number of historical revisions retained in `sync_revisions`.
  final int maxRevisions;

  /// Exposes the underlying SQLite handle for sibling server services
  /// (e.g., persistent market data caches sharing the same mounted volume).
  Database get database => _db;

  /// Current revision and payload, or null when nothing was pushed yet.
  ({int rev, Map<String, dynamic> snapshot, List<dynamic> tombstones})?
      read() {
    final result =
        _db.select('SELECT rev, snapshot, tombstones FROM sync_state WHERE id = 1');
    if (result.isEmpty) return null;
    final row = result.first;
    return (
      rev: row['rev'] as int,
      snapshot: jsonDecode(row['snapshot'] as String) as Map<String, dynamic>,
      tombstones: jsonDecode(row['tombstones'] as String) as List<dynamic>,
    );
  }

  /// Atomically replaces the snapshot, bumping the revision by one and
  /// archiving the revision in `sync_revisions` for rollback safety.
  ///
  /// Pass [baseRev] for optimistic concurrency: when the store's current
  /// revision differs from it, nothing is written and the result carries
  /// `conflict: true` together with the current revision, so the client can
  /// re-merge against the newer state and retry.
  ({int rev, Map<String, dynamic> snapshot, List<dynamic> tombstones, bool conflict})
      write(
    Map<String, dynamic> snapshot,
    List<dynamic> tombstones, {
    int? baseRev,
    String? deviceId,
  }) {
    final current = read();
    if (baseRev != null && (current?.rev ?? 0) != baseRev) {
      return (
        rev: current?.rev ?? 0,
        snapshot: snapshot,
        tombstones: tombstones,
        conflict: true,
      );
    }
    final nextRev = (current?.rev ?? 0) + 1;
    final now = DateTime.now().toUtc().toIso8601String();
    final snapshotJson = jsonEncode(snapshot);
    final tombstonesJson = jsonEncode(tombstones);
    final sizeBytes =
        utf8.encode(snapshotJson).length + utf8.encode(tombstonesJson).length;
    final cleanDevice = deviceId?.trim();

    _db.execute('BEGIN IMMEDIATE;');
    try {
      _db.execute(
        '''
        INSERT INTO sync_state (id, rev, snapshot, tombstones, updated_at)
        VALUES (1, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          rev = excluded.rev,
          snapshot = excluded.snapshot,
          tombstones = excluded.tombstones,
          updated_at = excluded.updated_at;
        ''',
        [nextRev, snapshotJson, tombstonesJson, now],
      );
      _db.execute(
        '''
        INSERT OR REPLACE INTO sync_revisions
          (rev, snapshot, tombstones, device_id, size_bytes, created_at)
        VALUES (?, ?, ?, ?, ?, ?);
        ''',
        [
          nextRev,
          snapshotJson,
          tombstonesJson,
          (cleanDevice == null || cleanDevice.isEmpty) ? null : cleanDevice,
          sizeBytes,
          now,
        ],
      );
      if (maxRevisions > 0) {
        _db.execute(
          '''
          DELETE FROM sync_revisions
          WHERE rev NOT IN (
            SELECT rev FROM sync_revisions ORDER BY rev DESC LIMIT ?
          );
          ''',
          [maxRevisions],
        );
      }
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    return (rev: nextRev, snapshot: snapshot, tombstones: tombstones, conflict: false);
  }

  /// Lists retained historical revisions in reverse chronological order.
  List<Map<String, dynamic>> listRevisions({int limit = 20}) {
    final capped = limit.clamp(1, 200);
    final rows = _db.select(
      '''
      SELECT rev, device_id, size_bytes, created_at
      FROM sync_revisions
      ORDER BY rev DESC
      LIMIT ?;
      ''',
      [capped],
    );
    return [
      for (final row in rows)
        {
          'rev': row['rev'] as int,
          'deviceId': row['device_id'],
          'sizeBytes': row['size_bytes'] as int,
          'createdAt': row['created_at'] as String,
        },
    ];
  }

  /// Reads one archived revision, or null if not retained.
  ({
    int rev,
    Map<String, dynamic> snapshot,
    List<dynamic> tombstones,
    String? deviceId,
    String createdAt,
  })? readRevision(int rev) {
    final rows = _db.select(
      '''
      SELECT rev, snapshot, tombstones, device_id, created_at
      FROM sync_revisions
      WHERE rev = ?;
      ''',
      [rev],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return (
      rev: row['rev'] as int,
      snapshot: jsonDecode(row['snapshot'] as String) as Map<String, dynamic>,
      tombstones: jsonDecode(row['tombstones'] as String) as List<dynamic>,
      deviceId: row['device_id'] as String?,
      createdAt: row['created_at'] as String,
    );
  }

  /// Restores [targetRev] as a brand-new forward revision so connected devices
  /// converge cleanly without revision number regressions.
  ///
  /// Re-stamps restored rows' `updatedAt` to `now` and synthesizes tombstones
  /// for rows present in HEAD but absent from [targetRev] so other synced
  /// devices converge to the rollback instead of overwriting it via LWW.
  ({int rev, int restoredFrom})? rollbackTo(int targetRev, {String? deviceId}) {
    final archived = readRevision(targetRev);
    if (archived == null) return null;
    final current = read();
    // Truncate to whole seconds matching Drift's SQLite DateTime storage and
    // advance strictly past any existing HEAD timestamp so LWW clients converge
    // even when rollback happens within the same wall-clock second.
    var maxCurrentSec = 0;
    void trackIso(Object? raw) {
      if (raw is! String) return;
      final parsed = DateTime.tryParse(raw);
      if (parsed == null) return;
      final sec = parsed.toUtc().millisecondsSinceEpoch ~/ 1000;
      if (sec > maxCurrentSec) maxCurrentSec = sec;
    }

    if (current != null) {
      for (final val in current.snapshot.values) {
        if (val is List) {
          for (final item in val) {
            if (item is Map) {
              trackIso(item['updatedAt']);
              trackIso(item['createdAt']);
            }
          }
        }
      }
      for (final t in current.tombstones) {
        if (t is Map) trackIso(t['deletedAt']);
      }
    }
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final stampSec = nowSec > maxCurrentSec ? nowSec : maxCurrentSec + 1;
    final nowIso = DateTime.fromMillisecondsSinceEpoch(
      stampSec * 1000,
      isUtc: true,
    ).toIso8601String();

    String rowKey(String table, Map<String, dynamic> row) {
      if (table == 'snapshots') {
        return '${row['date']}|${row['currency'] ?? 'CNY'}';
      }
      return '${row['id']}';
    }

    final restoredSnapshot = <String, dynamic>{};
    final restoredKeysByTable = <String, Set<String>>{};
    for (final entry in archived.snapshot.entries) {
      final val = entry.value;
      if (val is List) {
        final keys = <String>{};
        final stamped = <dynamic>[];
        for (final item in val) {
          if (item is Map) {
            final copy = Map<String, dynamic>.from(item);
            copy['updatedAt'] = nowIso;
            if (entry.key == 'snapshots') {
              copy['createdAt'] = nowIso;
            }
            keys.add(rowKey(entry.key, copy));
            stamped.add(copy);
          } else {
            stamped.add(item);
          }
        }
        restoredSnapshot[entry.key] = stamped;
        restoredKeysByTable[entry.key] = keys;
      } else {
        restoredSnapshot[entry.key] = val;
      }
    }

    final mergedTombstones = <String, Map<String, dynamic>>{};
    for (final t in archived.tombstones) {
      if (t is Map) {
        final copy = Map<String, dynamic>.from(t);
        final tk = '${copy['rowKey'] ?? copy['key'] ?? ''}';
        if (tk.isEmpty) continue;
        copy['rowKey'] = tk;
        copy.remove('key');
        mergedTombstones['${copy['table']}::$tk'] = copy;
      }
    }
    if (current != null) {
      for (final t in current.tombstones) {
        if (t is Map) {
          final copy = Map<String, dynamic>.from(t);
          final table = '${copy['table'] ?? ''}';
          final tk = '${copy['rowKey'] ?? copy['key'] ?? ''}';
          if (table.isEmpty || tk.isEmpty) continue;
          final keepKeys = restoredKeysByTable[table] ?? const <String>{};
          if (!keepKeys.contains(tk)) {
            mergedTombstones['$table::$tk'] = {
              'table': table,
              'rowKey': tk,
              'deletedAt': nowIso,
            };
          }
        }
      }
      for (final entry in current.snapshot.entries) {
        final val = entry.value;
        if (val is! List) continue;
        final keepKeys = restoredKeysByTable[entry.key] ?? const <String>{};
        for (final item in val) {
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);
          final rk = rowKey(entry.key, map);
          if (!keepKeys.contains(rk)) {
            mergedTombstones['${entry.key}::$rk'] = {
              'table': entry.key,
              'rowKey': rk,
              'deletedAt': nowIso,
            };
          }
        }
      }
    }

    final written = write(
      restoredSnapshot,
      mergedTombstones.values.toList(),
      deviceId: deviceId ?? 'rollback:$targetRev',
    );
    return (rev: written.rev, restoredFrom: targetRev);
  }

  /// Appends a batch of immutable UUIDv7 ledger events (idempotent by eventId).
  ({int accepted, int duplicates, int lastSeq}) appendEvents(
    List<Map<String, dynamic>> events, {
    String? fallbackDeviceId,
  }) {
    var accepted = 0;
    var duplicates = 0;
    final now = DateTime.now().toUtc().toIso8601String();
    _db.execute('BEGIN IMMEDIATE;');
    try {
      final stmt = _db.prepare('''
        INSERT OR IGNORE INTO sync_events
          (event_id, entity_table, entity_uuid, op, payload, hlc, device_id, received_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?);
      ''');
      try {
        for (final ev in events) {
          final eventId = (ev['eventId'] ?? '').toString().trim();
          final entityTable =
              (ev['entityTable'] ?? ev['entityType'] ?? '').toString().trim();
          final entityUuid = (ev['entityUuid'] ?? '').toString().trim();
          final op = (ev['op'] ?? '').toString().trim();
          final hlc = (ev['hlc'] ?? '').toString().trim();
          final deviceId =
              (ev['deviceId'] ?? fallbackDeviceId ?? 'unknown').toString().trim();
          if (eventId.isEmpty ||
              entityTable.isEmpty ||
              entityUuid.isEmpty ||
              (op != 'upsert' && op != 'delete') ||
              hlc.isEmpty) {
            throw FormatException('invalid sync event: $eventId');
          }
          final payloadObj = ev['payload'];
          final payloadJson =
              payloadObj is String ? payloadObj : jsonEncode(payloadObj ?? const {});
          stmt.execute([
            eventId,
            entityTable,
            entityUuid,
            op,
            payloadJson,
            hlc,
            deviceId.isEmpty ? 'unknown' : deviceId,
            now,
          ]);
          final changed =
              _db.select('SELECT changes() AS c;').first['c'] as int;
          if (changed > 0) {
            accepted++;
          } else {
            duplicates++;
          }
        }
      } finally {
        stmt.dispose();
      }
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    return (accepted: accepted, duplicates: duplicates, lastSeq: latestEventSeq());
  }

  /// Highest assigned event sequence number (0 when empty).
  int latestEventSeq() {
    final row = _db.select('SELECT COALESCE(MAX(seq), 0) AS s FROM sync_events;').first;
    return row['s'] as int;
  }

  /// Reads events strictly after [sinceSeq] in ascending order.
  ({List<Map<String, dynamic>> events, int lastSeq, bool hasMore}) readEvents({
    int sinceSeq = 0,
    int limit = 500,
  }) {
    final capped = limit.clamp(1, 2000);
    final rows = _db.select(
      '''
      SELECT seq, event_id, entity_table, entity_uuid, op, payload, hlc, device_id, received_at
      FROM sync_events
      WHERE seq > ?
      ORDER BY seq ASC
      LIMIT ?;
      ''',
      [sinceSeq, capped + 1],
    );
    final hasMore = rows.length > capped;
    final slice = hasMore ? rows.take(capped) : rows;
    final events = <Map<String, dynamic>>[];
    var lastSeq = sinceSeq;
    for (final row in slice) {
      final seq = row['seq'] as int;
      lastSeq = seq;
      Object? decodedPayload;
      try {
        decodedPayload = jsonDecode(row['payload'] as String);
      } catch (_) {
        decodedPayload = const <String, dynamic>{};
      }
      events.add({
        'seq': seq,
        'eventId': row['event_id'] as String,
        'entityTable': row['entity_table'] as String,
        'entityUuid': row['entity_uuid'] as String,
        'op': row['op'] as String,
        'payload': decodedPayload,
        'hlc': row['hlc'] as String,
        'deviceId': row['device_id'] as String,
        'receivedAt': row['received_at'] as String,
      });
    }
    return (events: events, lastSeq: lastSeq, hasMore: hasMore);
  }

  /// Writes a consistent point-in-time SQLite snapshot to [targetPath].
  void backupTo(String targetPath) {
    final file = File(targetPath);
    file.parent.createSync(recursive: true);
    if (file.existsSync()) file.deleteSync();
    final escaped = targetPath.replaceAll("'", "''");
    _db.execute("VACUUM INTO '$escaped';");
  }

  void close() => _db.dispose();
}
