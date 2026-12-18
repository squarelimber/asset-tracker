import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/history_sync.dart';
import '../core/uuid_v7.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import 'sync_api.dart';
import 'sync_format.dart';
import 'sync_service.dart';

/// Entity type names used in the v2 incremental event log.
abstract final class EventEntityTypes {
  static const account = 'account';
  static const holding = 'holding';
  static const transaction = 'transaction';
  static const alertRule = 'alert_rule';
}

/// Outcome of a v2 incremental event-log sync run.
class EventSyncResult {
  const EventSyncResult({
    required this.ok,
    required this.pushed,
    required this.pulled,
    required this.applied,
    required this.lastSeq,
    this.serverUnsupported = false,
    this.message,
  });

  final bool ok;
  final int pushed;
  final int pulled;
  final int applied;
  final int lastSeq;

  /// True when the remote server returned HTTP 404 for `/api/sync/events`
  /// (older v1 server), signaling callers to fall back to [SyncService].
  final bool serverUnsupported;
  final String? message;

  static const unsupported = EventSyncResult(
    ok: false,
    pushed: 0,
    pulled: 0,
    applied: 0,
    lastSeq: 0,
    serverUnsupported: true,
    message: '服务器未启用增量事件同步，已回退到全量快照同步',
  );

  static EventSyncResult fail(String message) => EventSyncResult(
    ok: false,
    pushed: 0,
    pulled: 0,
    applied: 0,
    lastSeq: 0,
    message: message,
  );
}

/// M3 incremental sync engine backed by UUIDv7 entity identities, HLC ordering,
/// and the append-only `LedgerEvents` table.
///
/// Key properties:
/// - **Zero integer ID collisions**: all cross-device entity references travel
///   as stable UUIDv7 strings (`accountUuid`, `holdingUuid`, `cashSourceUuid`,
///   `cashTargetUuid`), mapped to local SQLite integer keys on apply.
/// - **Deterministic LWW**: concurrent edits to the same `(entityType, uuid)`
///   converge identically on every device using `HlcClock.compare`.
/// - **Dual-protocol compatible**: cleanly reports `serverUnsupported = true`
///   when talking to a legacy v1 server so callers can fall back to
///   [SyncService.sync].
class EventSyncService {
  EventSyncService(
    this._dao, {
    SyncApi Function(String url, String? token, String deviceId)? apiFactory,
    DateTime Function()? clock,
  }) : _apiFactory =
           apiFactory ??
           ((url, token, deviceId) =>
               SyncApi(url, token: token, deviceId: deviceId)),
       _clockFn = clock;

  final AssetDao _dao;
  final SyncApi Function(String url, String? token, String deviceId)
  _apiFactory;
  final DateTime Function()? _clockFn;

  HlcClock? _hlc;

  Future<String> getOrCreateDeviceId() async {
    final existing = await _dao.getSetting(SyncSettingsKeys.deviceId);
    if (existing != null && existing.trim().isNotEmpty) {
      return existing.trim();
    }
    final fresh = UuidV7.generate();
    await _dao.setSetting(SyncSettingsKeys.deviceId, fresh);
    return fresh;
  }

  Future<HlcClock> _clock() async {
    final existing = _hlc;
    if (existing != null) return existing;
    final deviceId = await getOrCreateDeviceId();
    final created = HlcClock(deviceId);
    _hlc = created;
    return created;
  }

  /// Records a local entity upsert in `LedgerEvents` ready for the next push.
  Future<String> recordUpsert({
    required String entityType,
    required String entityUuid,
    required Map<String, dynamic> payload,
  }) async {
    final hlc = await _clock();
    final stamp = hlc.tick(_clockFn?.call());
    return _dao.recordLedgerEvent(
      hlc: stamp,
      deviceId: hlc.deviceId,
      entityTable: entityType,
      entityUuid: entityUuid,
      op: 'upsert',
      payloadJson: jsonEncode(payload),
      synced: false,
    );
  }

  /// Records a local entity deletion in `LedgerEvents`.
  Future<String> recordDelete({
    required String entityType,
    required String entityUuid,
  }) async {
    final hlc = await _clock();
    final stamp = hlc.tick(_clockFn?.call());
    return _dao.recordLedgerEvent(
      hlc: stamp,
      deviceId: hlc.deviceId,
      entityTable: entityType,
      entityUuid: entityUuid,
      op: 'delete',
      payloadJson: '{}',
      synced: false,
    );
  }

  /// Bootstraps the current local ledger into unsynced upsert events (used when
  /// enabling v2 incremental sync on an existing database).
  Future<int> seedCurrentStateAsEvents() async {
    await _dao.backfillInstrumentsForAllHoldings();
    final accounts = await _dao.getAccounts();
    final holdings = await _dao.getHoldings();
    final transactions = await _dao.getTransactions();
    final rules = await _dao.getAlertRules();

    final accountUuidById = {
      for (final a in accounts)
        if (a.uuid != null) a.id: a.uuid!,
    };
    final holdingUuidById = {
      for (final h in holdings)
        if (h.uuid != null) h.id: h.uuid!,
    };

    var count = 0;
    for (final a in accounts) {
      final uuid = a.uuid;
      if (uuid == null) continue;
      await recordUpsert(
        entityType: EventEntityTypes.account,
        entityUuid: uuid,
        payload: exportAccountPayload(a),
      );
      count++;
    }
    for (final h in holdings) {
      final uuid = h.uuid;
      final accountUuid = accountUuidById[h.accountId];
      if (uuid == null || accountUuid == null) continue;
      await recordUpsert(
        entityType: EventEntityTypes.holding,
        entityUuid: uuid,
        payload: exportHoldingPayload(h, accountUuid: accountUuid),
      );
      count++;
    }
    for (final t in transactions) {
      final uuid = t.uuid;
      final accountUuid = accountUuidById[t.accountId];
      if (uuid == null || accountUuid == null) continue;
      await recordUpsert(
        entityType: EventEntityTypes.transaction,
        entityUuid: uuid,
        payload: exportTransactionPayload(
          t,
          accountUuid: accountUuid,
          holdingUuid: t.holdingId == null
              ? null
              : holdingUuidById[t.holdingId!],
          cashSourceUuid: t.cashSourceId == null
              ? null
              : holdingUuidById[t.cashSourceId!],
          cashTargetUuid: t.cashTargetId == null
              ? null
              : holdingUuidById[t.cashTargetId!],
        ),
      );
      count++;
    }
    for (final r in rules) {
      final uuid = r.uuid;
      if (uuid == null) continue;
      await recordUpsert(
        entityType: EventEntityTypes.alertRule,
        entityUuid: uuid,
        payload: exportAlertRulePayload(r),
      );
      count++;
    }
    return count;
  }

  /// Pulls remote events since `sync.lastEventSeq`, applies winning mutations
  /// by HLC, and pushes local unsynced events to the server.
  Future<EventSyncResult> sync({({String url, String? token})? target}) async {
    try {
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
        return EventSyncResult.fail('未配置同步服务器地址');
      }
      final deviceId = await getOrCreateDeviceId();
      final api = _apiFactory(url, config.token, deviceId);
      try {
        return await _syncWith(api);
      } finally {
        api.close();
      }
    } catch (e) {
      return EventSyncResult.fail(
        e is SyncException ? e.message : '增量同步出错：$e',
      );
    }
  }

  Future<EventSyncResult> _syncWith(SyncApi api) async {
    final hlc = await _clock();
    var cursor =
        int.tryParse(await _dao.getSetting(SyncSettingsKeys.lastEventSeq) ?? '') ??
        0;
    var pulled = 0;
    var applied = 0;

    // 1. Pull remote events in pages and apply in dependency order (supporting
    //    cross-page parent dependencies so a child on page 1 whose parent is on
    //    page 2 resolves cleanly instead of deadlocking pagination).
    final pendingAcrossPages = <RemoteLedgerEvent>[];
    var fetchSince = cursor;
    var highestFetchedSeq = cursor;
    var lastPageHasMore = false;

    String canonicalEntityType(String t) => switch (t) {
      EventEntityTypes.account || 'accounts' => EventEntityTypes.account,
      EventEntityTypes.holding || 'holdings' => EventEntityTypes.holding,
      EventEntityTypes.transaction ||
      'transactions' => EventEntityTypes.transaction,
      EventEntityTypes.alertRule || 'alert_rules' => EventEntityTypes.alertRule,
      _ => t,
    };

    int tableOrder(String t) => switch (canonicalEntityType(t)) {
      EventEntityTypes.account => 0,
      EventEntityTypes.holding => 1,
      EventEntityTypes.transaction => 2,
      EventEntityTypes.alertRule => 3,
      _ => 4,
    };

    Future<List<RemoteLedgerEvent>> applyBatch(
      List<RemoteLedgerEvent> batch,
    ) async {
      final unresolved = <RemoteLedgerEvent>[];
      await _dao.transaction(() async {
        // Apply upserts in parent->child order before deletes so a child event
        // referencing an account/holding deleted in the same batch doesn't
        // deadlock the pull cursor forever.
        final ordered = [...batch]
          ..sort((a, b) {
            final opA = a.op == 'delete' ? 1 : 0;
            final opB = b.op == 'delete' ? 1 : 0;
            if (opA != opB) return opA.compareTo(opB);
            final c = tableOrder(a.entityType).compareTo(
              tableOrder(b.entityType),
            );
            return c != 0 ? c : a.seq.compareTo(b.seq);
          });
        var batchApplied = 0;
        for (final ev in ordered) {
          if (ev.eventId.isEmpty ||
              ev.entityUuid.isEmpty ||
              ev.entityType.isEmpty) {
            continue;
          }
          final canonicalType = canonicalEntityType(ev.entityType);
          hlc.receive(ev.hlc, _clockFn?.call());
          if (await _dao.hasLedgerEvent(ev.eventId)) continue;

          final latestLocalHlc = await _dao.getLatestLedgerEventHlc(
            canonicalType,
            ev.entityUuid,
          );
          final wins =
              latestLocalHlc == null ||
              HlcClock.compare(ev.hlc, latestLocalHlc) > 0;

          if (wins) {
            final changed = await _applyEvent(ev);
            if (!changed && ev.op != 'delete') {
              unresolved.add(ev);
              continue;
            }
            if (changed) {
              applied++;
              batchApplied++;
            }
          }

          await _dao.recordLedgerEvent(
            eventId: ev.eventId,
            hlc: ev.hlc,
            deviceId: ev.deviceId,
            entityTable: canonicalType,
            entityUuid: ev.entityUuid,
            op: ev.op,
            payloadJson: jsonEncode(ev.payload),
            synced: true,
          );
        }
        if (batchApplied > 0) {
          await _dao.setSetting(historySyncDirtyKey, historyDirtySet);
        }
      });
      return unresolved;
    }

    while (true) {
      final page = await api.fetchEvents(sinceSeq: fetchSince, limit: 500);
      if (page == null) return EventSyncResult.unsupported;
      if (page.events.isNotEmpty) {
        pulled += page.events.length;
        final combined = [...pendingAcrossPages, ...page.events];
        pendingAcrossPages
          ..clear()
          ..addAll(await applyBatch(combined));
      }
      if (page.lastSeq > highestFetchedSeq) {
        highestFetchedSeq = page.lastSeq;
      }
      lastPageHasMore = page.hasMore;
      if (pendingAcrossPages.isEmpty && highestFetchedSeq > cursor) {
        cursor = highestFetchedSeq;
      }
      if (!page.hasMore || page.events.isEmpty || page.lastSeq <= fetchSince) {
        break;
      }
      fetchSince = page.lastSeq;
    }
    if (pendingAcrossPages.isNotEmpty) {
      final earliestUnresolved = pendingAcrossPages
          .map((e) => e.seq)
          .reduce((a, b) => a < b ? a : b);
      final safeCursor = earliestUnresolved - 1;
      if (safeCursor > cursor) cursor = safeCursor;
    } else if (!lastPageHasMore && highestFetchedSeq > cursor) {
      cursor = highestFetchedSeq;
    }

    // 2. Push local unsynced events in batches.
    // Never overwrite the pull `cursor` with `pushEvents`'s `lastSeq`, because
    // another device may have pushed concurrent events in `(cursor, res.lastSeq]`.
    var pushed = 0;
    while (true) {
      final unsynced = await _dao.getUnsyncedLedgerEvents(limit: 500);
      if (unsynced.isEmpty) break;
      final wire = [
        for (final row in unsynced)
          {
            'eventId': row.eventId,
            'hlc': row.hlc,
            'deviceId': row.deviceId,
            'entityTable': row.entityTable,
            'entityUuid': row.entityUuid,
            'op': row.op,
            'payload': _decodeJsonObject(row.payload),
          },
      ];
      final res = await api.pushEvents(wire);
      if (res == null) return EventSyncResult.unsupported;
      await _dao.markLedgerEventsSynced(
        unsynced.map((e) => e.eventId).toList(),
      );
      pushed += unsynced.length;
      if (unsynced.length < 500) break;
    }

    await _dao.transaction(() async {
      await _dao.setSetting(SyncSettingsKeys.lastEventSeq, '$cursor');
      await _dao.setSetting(
        SyncSettingsKeys.lastSyncAt,
        DateTime.now().toIso8601String(),
      );
    });

    return EventSyncResult(
      ok: true,
      pushed: pushed,
      pulled: pulled,
      applied: applied,
      lastSeq: cursor,
    );
  }

  Future<bool> _applyEvent(RemoteLedgerEvent ev) async {
    switch (ev.entityType) {
      case EventEntityTypes.account || 'accounts':
        return _applyAccount(ev);
      case EventEntityTypes.holding || 'holdings':
        return _applyHolding(ev);
      case EventEntityTypes.transaction || 'transactions':
        return _applyTransaction(ev);
      case EventEntityTypes.alertRule || 'alert_rules':
        return _applyAlertRule(ev);
      default:
        return false;
    }
  }

  Future<bool> _applyAccount(RemoteLedgerEvent ev) async {
    final existing = await _dao.getAccountByUuid(ev.entityUuid);
    if (ev.op == 'delete') {
      if (existing == null) return false;
      await _dao.deleteAccountRowOnly(existing.id);
      return true;
    }
    final p = ev.payload;
    final updatedAt = parseIso(p['updatedAt']) ?? DateTime.now();
    if (existing != null) {
      await _dao.updateAccount(
        existing.copyWith(
          name: p['name']?.toString() ?? existing.name,
          type: p['type']?.toString() ?? existing.type,
          currency: p['currency']?.toString() ?? existing.currency,
          isOperating: Value(p['isOperating'] as bool?),
          note: Value(p['note'] as String?),
        ),
        now: updatedAt,
      );
      return true;
    }
    await _dao.createAccount(
      AccountsCompanion.insert(
        uuid: Value(ev.entityUuid),
        name: p['name']?.toString() ?? '',
        type: p['type']?.toString() ?? 'cash',
        currency: Value(p['currency']?.toString() ?? 'CNY'),
        isOperating: p['isOperating'] == null
            ? const Value.absent()
            : Value(p['isOperating'] == true),
        note: p['note'] == null
            ? const Value.absent()
            : Value(p['note'].toString()),
        createdAt: Value(parseIso(p['createdAt']) ?? updatedAt),
        updatedAt: Value(updatedAt),
      ),
    );
    return true;
  }

  Future<bool> _applyHolding(RemoteLedgerEvent ev) async {
    final existing = await _dao.getHoldingByUuid(ev.entityUuid);
    if (ev.op == 'delete') {
      if (existing == null) return false;
      await _dao.deleteHoldingRowOnly(existing.id);
      return true;
    }
    final p = ev.payload;
    final accountUuid = p['accountUuid']?.toString();
    final account = accountUuid == null
        ? null
        : await _dao.getAccountByUuid(accountUuid);
    if (account == null) return false;
    final updatedAt = parseIso(p['updatedAt']) ?? DateTime.now();

    if (existing != null) {
      final updated = existing.copyWith(
        accountId: account.id,
        instrumentUuid: Value(p['instrumentUuid'] as String?),
        name: p['name']?.toString() ?? existing.name,
        assetType: p['assetType']?.toString() ?? existing.assetType,
        marketSource: p['marketSource']?.toString() ?? existing.marketSource,
        symbol: Value(p['symbol'] as String?),
        quantity: (p['quantity'] as num?)?.toDouble() ?? existing.quantity,
        costPrice: (p['costPrice'] as num?)?.toDouble() ?? existing.costPrice,
        costRecorded: p['costRecorded'] == null
            ? existing.costRecorded
            : p['costRecorded'] == true,
        latestPrice:
            (p['latestPrice'] as num?)?.toDouble() ?? existing.latestPrice,
        manualNavHistory: Value(p['manualNavHistory'] as String?),
        costFxRate: Value((p['costFxRate'] as num?)?.toDouble()),
        purchaseDate: Value(parseIso(p['purchaseDate'])),
        riskLevel: Value(p['riskLevel'] as String?),
        categoryOverride: Value(p['categoryOverride'] as String?),
        currency: p['currency']?.toString() ?? existing.currency,
        note: Value(p['note'] as String?),
        archived: p['archived'] == true,
      );
      await _dao.updateHolding(updated, now: updatedAt);
      await _dao.ensureInstrumentForHolding(updated);
      return true;
    }

    final newId = await _dao.createHolding(
      HoldingsCompanion.insert(
        uuid: Value(ev.entityUuid),
        instrumentUuid: p['instrumentUuid'] == null
            ? const Value.absent()
            : Value(p['instrumentUuid'].toString()),
        accountId: account.id,
        name: p['name']?.toString() ?? '',
        assetType: p['assetType']?.toString() ?? 'cash',
        marketSource: Value(p['marketSource']?.toString() ?? 'manual'),
        symbol: p['symbol'] == null
            ? const Value.absent()
            : Value(p['symbol'].toString()),
        quantity: Value((p['quantity'] as num?)?.toDouble() ?? 0),
        costPrice: Value((p['costPrice'] as num?)?.toDouble() ?? 0),
        costRecorded: Value(p['costRecorded'] == true),
        latestPrice: Value((p['latestPrice'] as num?)?.toDouble() ?? 0),
        manualNavHistory: Value(p['manualNavHistory'] as String?),
        costFxRate: p['costFxRate'] == null
            ? const Value.absent()
            : Value((p['costFxRate'] as num).toDouble()),
        purchaseDate: parseIso(p['purchaseDate']) == null
            ? const Value.absent()
            : Value(parseIso(p['purchaseDate'])!),
        riskLevel: p['riskLevel'] == null
            ? const Value.absent()
            : Value(p['riskLevel'].toString()),
        categoryOverride: p['categoryOverride'] == null
            ? const Value.absent()
            : Value(p['categoryOverride'].toString()),
        currency: Value(p['currency']?.toString() ?? 'CNY'),
        note: p['note'] == null
            ? const Value.absent()
            : Value(p['note'].toString()),
        archived: Value(p['archived'] == true),
        createdAt: Value(parseIso(p['createdAt']) ?? updatedAt),
        updatedAt: Value(updatedAt),
      ),
    );
    final created = await _dao.getHolding(newId);
    if (created != null) {
      await _dao.ensureInstrumentForHolding(created);
    }
    return true;
  }

  Future<bool> _applyTransaction(RemoteLedgerEvent ev) async {
    final existing = await _dao.getTransactionByUuid(ev.entityUuid);
    if (ev.op == 'delete') {
      if (existing == null) return false;
      await _dao.deleteTransaction(existing.id);
      return true;
    }
    final p = ev.payload;
    final accountUuid = p['accountUuid']?.toString();
    final account = accountUuid == null
        ? null
        : await _dao.getAccountByUuid(accountUuid);
    if (account == null) return false;

    Future<(bool ok, int? id)> resolveHolding(Object? rawUuid) async {
      final u = rawUuid?.toString();
      if (u == null || u.isEmpty) return (true, null);
      final found = await _dao.getHoldingByUuid(u);
      return found == null ? (false, null) : (true, found.id);
    }

    final (hOk, holdingId) = await resolveHolding(p['holdingUuid']);
    final (sOk, cashSourceId) = await resolveHolding(p['cashSourceUuid']);
    final (tOk, cashTargetId) = await resolveHolding(p['cashTargetUuid']);
    if (!hOk || !sOk || !tOk) return false;
    final updatedAt = parseIso(p['updatedAt']) ?? DateTime.now();

    if (existing != null) {
      await _dao.updateTransaction(
        existing.copyWith(
          accountId: account.id,
          holdingId: Value(holdingId),
          cashSourceId: Value(cashSourceId),
          cashTargetId: Value(cashTargetId),
          type: p['type']?.toString() ?? existing.type,
          quantity: Value((p['quantity'] as num?)?.toDouble()),
          price: Value((p['price'] as num?)?.toDouble()),
          amount: (p['amount'] as num?)?.toDouble() ?? existing.amount,
          currency: p['currency']?.toString() ?? existing.currency,
          occurredAt: parseIso(p['occurredAt']) ?? existing.occurredAt,
          note: Value(p['note'] as String?),
          costMoved: p['costMoved'] == null
              ? existing.costMoved
              : p['costMoved'] == true,
          costMovedAmount: Value((p['costMovedAmount'] as num?)?.toDouble()),
          externalSellPrincipal: Value(
            (p['externalSellPrincipal'] as num?)?.toDouble(),
          ),
          ledgerUpdatedAt: Value(parseIso(p['ledgerUpdatedAt'])),
          internalMove: p['internalMove'] == true,
          redemptionGroup: Value(p['redemptionGroup'] as String?),
          opensHolding: Value(p['opensHolding'] as bool?),
          recordedAtMicros: Value((p['recordedAtMicros'] as num?)?.toInt()),
          legacySyncKey: Value(p['legacySyncKey'] as String?),
        ),
        now: updatedAt,
      );
      return true;
    }

    await _dao.createTransaction(
      TransactionsCompanion.insert(
        id: Value(AssetDao.newSyncId()),
        uuid: Value(ev.entityUuid),
        accountId: account.id,
        holdingId: holdingId == null ? const Value.absent() : Value(holdingId),
        cashSourceId: cashSourceId == null
            ? const Value.absent()
            : Value(cashSourceId),
        cashTargetId: cashTargetId == null
            ? const Value.absent()
            : Value(cashTargetId),
        type: p['type']?.toString() ?? 'transfer_in',
        quantity: p['quantity'] == null
            ? const Value.absent()
            : Value((p['quantity'] as num).toDouble()),
        price: p['price'] == null
            ? const Value.absent()
            : Value((p['price'] as num).toDouble()),
        amount: (p['amount'] as num?)?.toDouble() ?? 0,
        currency: Value(p['currency']?.toString() ?? 'CNY'),
        occurredAt: parseIso(p['occurredAt']) ?? updatedAt,
        note: p['note'] == null
            ? const Value.absent()
            : Value(p['note'].toString()),
        costMoved: p['costMoved'] == null
            ? const Value.absent()
            : Value(p['costMoved'] == true),
        costMovedAmount: p['costMovedAmount'] == null
            ? const Value.absent()
            : Value((p['costMovedAmount'] as num).toDouble()),
        externalSellPrincipal: Value(
          (p['externalSellPrincipal'] as num?)?.toDouble(),
        ),
        ledgerUpdatedAt: Value(parseIso(p['ledgerUpdatedAt'])),
        internalMove: Value(p['internalMove'] == true),
        redemptionGroup: Value(p['redemptionGroup'] as String?),
        opensHolding: Value(p['opensHolding'] as bool?),
        recordedAtMicros: Value((p['recordedAtMicros'] as num?)?.toInt()),
        legacySyncKey: Value(p['legacySyncKey'] as String?),
        updatedAt: Value(updatedAt),
      ),
    );
    return true;
  }

  Future<bool> _applyAlertRule(RemoteLedgerEvent ev) async {
    final existing = await _dao.getAlertRuleByUuid(ev.entityUuid);
    if (ev.op == 'delete') {
      if (existing == null) return false;
      await _dao.deleteAlertRule(existing.id);
      return true;
    }
    final p = ev.payload;
    final updatedAt = parseIso(p['updatedAt']) ?? DateTime.now();
    if (existing != null) {
      await _dao.updateAlertRule(
        existing.copyWith(
          type: p['type']?.toString() ?? existing.type,
          name: p['name']?.toString() ?? existing.name,
          params: p['params']?.toString() ?? existing.params,
          enabled: p['enabled'] == true,
        ),
        now: updatedAt,
      );
      return true;
    }
    await _dao.createAlertRule(
      AlertRulesCompanion.insert(
        uuid: Value(ev.entityUuid),
        type: p['type']?.toString() ?? 'concentration',
        name: p['name']?.toString() ?? '',
        params: Value(p['params']?.toString() ?? '{}'),
        enabled: Value(p['enabled'] == true),
        createdAt: Value(parseIso(p['createdAt']) ?? updatedAt),
        updatedAt: Value(updatedAt),
      ),
    );
    return true;
  }

  static Map<String, dynamic> exportAccountPayload(AccountRow a) => {
    'name': a.name,
    'type': a.type,
    'currency': a.currency,
    if (a.isOperating != null) 'isOperating': a.isOperating,
    'note': a.note,
    'createdAt': a.createdAt.toIso8601String(),
    'updatedAt': a.updatedAt.toIso8601String(),
  };

  static Map<String, dynamic> exportHoldingPayload(
    HoldingRow h, {
    required String accountUuid,
  }) => {
    'accountUuid': accountUuid,
    if (h.instrumentUuid != null) 'instrumentUuid': h.instrumentUuid,
    'name': h.name,
    'assetType': h.assetType,
    'marketSource': h.marketSource,
    'symbol': h.symbol,
    'quantity': h.quantity,
    'costPrice': h.costPrice,
    'costRecorded': h.costRecorded,
    'latestPrice': h.latestPrice,
    if (h.manualNavHistory != null) 'manualNavHistory': h.manualNavHistory,
    'costFxRate': h.costFxRate,
    'purchaseDate': h.purchaseDate?.toIso8601String(),
    'riskLevel': h.riskLevel,
    'categoryOverride': h.categoryOverride,
    'currency': h.currency,
    'note': h.note,
    'archived': h.archived,
    'createdAt': h.createdAt.toIso8601String(),
    'updatedAt': h.updatedAt.toIso8601String(),
  };

  static Map<String, dynamic> exportTransactionPayload(
    TransactionRow t, {
    required String accountUuid,
    String? holdingUuid,
    String? cashSourceUuid,
    String? cashTargetUuid,
  }) => {
    'accountUuid': accountUuid,
    'holdingUuid': ?holdingUuid,
    'cashSourceUuid': ?cashSourceUuid,
    'cashTargetUuid': ?cashTargetUuid,
    'type': t.type,
    'quantity': t.quantity,
    'price': t.price,
    'amount': t.amount,
    'currency': t.currency,
    'occurredAt': t.occurredAt.toIso8601String(),
    'note': t.note,
    'costMoved': t.costMoved,
    'costMovedAmount': t.costMovedAmount,
    if (t.externalSellPrincipal != null)
      'externalSellPrincipal': t.externalSellPrincipal,
    if (t.ledgerUpdatedAt != null)
      'ledgerUpdatedAt': t.ledgerUpdatedAt!.toIso8601String(),
    'internalMove': t.internalMove,
    if (t.redemptionGroup != null) 'redemptionGroup': t.redemptionGroup,
    if (t.opensHolding != null) 'opensHolding': t.opensHolding,
    if (t.recordedAtMicros != null) 'recordedAtMicros': t.recordedAtMicros,
    if (t.legacySyncKey != null) 'legacySyncKey': t.legacySyncKey,
    'updatedAt': t.updatedAt.toIso8601String(),
  };

  static Map<String, dynamic> exportAlertRulePayload(AlertRuleRow r) => {
    'type': r.type,
    'name': r.name,
    'params': r.params,
    'enabled': r.enabled,
    'createdAt': r.createdAt.toIso8601String(),
    'updatedAt': r.updatedAt.toIso8601String(),
  };

  static Map<String, dynamic> _decodeJsonObject(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }
}
