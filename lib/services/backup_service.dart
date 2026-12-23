import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/formats.dart';
import '../core/history_sync.dart';
import '../data/asset_dao.dart';
import '../data/database.dart';
import '../domain/target_allocation.dart' show targetAllocationKey;
import '../core/analysis_keys.dart';
import '../sync/sync_service.dart' show SyncSettingsKeys;

/// Result of an import attempt.
class ImportResult {
  const ImportResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

class BackupPreview {
  const BackupPreview({
    required this.exportedAt,
    required this.accounts,
    required this.holdings,
    required this.transactions,
    required this.snapshots,
  });

  final DateTime? exportedAt;
  final int accounts;
  final int holdings;
  final int transactions;
  final int snapshots;
}

/// JSON backup/restore for all user data.
///
/// The backup format is forward-compatible: unknown fields are ignored,
/// and the version field allows future migrations.
class BackupService {
  BackupService(this._dao);

  final AssetDao _dao;

  static const _version = 2;

  /// Serializes the whole database into a portable JSON string.
  Future<String> exportJson() => _dao.transaction(() async {
    final accounts = await _dao.getAccounts();
    final holdings = await _dao.getHoldings();
    final transactions = await _dao.getTransactions();
    final snapshots = await _dao.getSnapshots();
    final rules = await _dao.getAlertRules();
    // Carry non-sensitive analysis/allocation preferences along (the settings
    // key-value table is deliberately not dumped wholesale: sync credentials
    // etc. must not end up in a shareable file).
    final targetAllocation = await _dao.getSetting(targetAllocationKey);
    final performanceStartDate = await _dao.getSetting('performance_start_date');
    final riskFreeRate = await _dao.getSetting('risk_free_rate_annual');
    final exportedSettings = <String, String>{
      'target_allocation': ?targetAllocation,
      if (performanceStartDate != null && performanceStartDate.isNotEmpty)
        'performance_start_date': performanceStartDate,
      if (riskFreeRate != null && riskFreeRate.isNotEmpty)
        'risk_free_rate_annual': riskFreeRate,
    };

    return jsonEncode({
      'app': 'asset_tracker',
      'version': _version,
      'exportedAt': DateTime.now().toIso8601String(),
      'accounts': accounts.map((a) => _accountToJson(a)).toList(),
      'holdings': holdings.map((h) => _holdingToJson(h)).toList(),
      'transactions': transactions.map((t) => _transactionToJson(t)).toList(),
      'snapshots': snapshots.map((s) => _snapshotToJson(s)).toList(),
      'alertRules': rules.map((r) => _ruleToJson(r)).toList(),
      'settings': exportedSettings.isEmpty ? null : exportedSettings,
    });
  });

  /// Reads the same backup structure and record links used by restore.
  /// Previewing never writes to the database.
  BackupPreview previewJson(String json) {
    final backup = _readBackup(json);
    return BackupPreview(
      exportedAt: DateTime.tryParse(
        backup.payload['exportedAt']?.toString() ?? '',
      ),
      accounts: backup.accounts.length,
      holdings: backup.holdings.length,
      transactions: backup.transactions.length,
      snapshots: backup.snapshots.length,
    );
  }

  ({
    Map<String, dynamic> payload,
    List<Map<String, dynamic>> accounts,
    List<Map<String, dynamic>> holdings,
    List<Map<String, dynamic>> transactions,
    List<Map<String, dynamic>> snapshots,
    List<Map<String, dynamic>> rules,
  })
  _readBackup(String json) {
    Object? decoded;
    try {
      decoded = jsonDecode(json);
    } catch (_) {
      throw const FormatException('文件不是有效的 JSON');
    }
    if (decoded is! Map<String, dynamic> || decoded['app'] != 'asset_tracker') {
      throw const FormatException('不是 asset-tracker 的备份文件');
    }
    if (decoded.containsKey('version')) {
      final version = decoded['version'];
      if (version is! int || version < 1) {
        throw const FormatException('备份版本格式无效');
      }
      if (version > _version) {
        throw FormatException('备份版本 v$version 高于当前支持的 v$_version，请升级应用后重试');
      }
    }
    final settings = decoded['settings'];
    if (settings != null && settings is! Map<String, dynamic>) {
      throw const FormatException('备份设置格式错误');
    }

    // A damaged or partial file must never be treated as an empty backup:
    // import replaces all existing rows. Older backups may omit the optional
    // snapshots and alertRules collections, but the core collections are required.
    for (final key in [
      'accounts',
      'holdings',
      'transactions',
      'snapshots',
      'alertRules',
    ]) {
      final value = decoded[key];
      final required =
          key == 'accounts' || key == 'holdings' || key == 'transactions';
      if ((value == null && required) ||
          (value != null &&
              (value is! List ||
                  value.any((row) => row is! Map<String, dynamic>)))) {
        throw FormatException('备份数据格式错误：$key');
      }
    }

    final accounts = _parseList(decoded['accounts']);
    final holdings = _parseList(decoded['holdings']);
    final transactions = _parseList(decoded['transactions']);
    final snapshots = _parseList(decoded['snapshots']);
    final rules = _parseList(decoded['alertRules']);

    final List<String> problems;
    try {
      problems = _validateReferences(accounts, holdings, transactions);
    } catch (_) {
      throw const FormatException('备份数据格式错误：无效的记录引用');
    }
    if (problems.isNotEmpty) {
      throw FormatException('备份数据不完整，已取消导入：${problems.take(3).join('；')}');
    }
    return (
      payload: decoded,
      accounts: accounts,
      holdings: holdings,
      transactions: transactions,
      snapshots: snapshots,
      rules: rules,
    );
  }

  /// Validates and imports a backup, replacing all existing data.
  Future<ImportResult> importJson(String json) async {
    try {
      final (:payload, :accounts, :holdings, :transactions, :snapshots, :rules) =
          _readBackup(json);
      // One timestamp for all restored rows: an import is the latest intent,
      // so its rows must outrank any deletion tombstone (local or on the
      // server) — otherwise "delete → restore backup → sync" silently eats
      // the restored data (tombstone deletedAt is always newer than a
      // backup's row updatedAt).
      final restoredAt = DateTime.now();
      await _dao.transaction(() async {
        for (final table in [
          _dao.deleteAllTransactions,
          _dao.deleteAllHoldings,
          _dao.deleteAllInstruments,
          _dao.deleteAllAccounts,
          _dao.deleteAllSnapshots,
          _dao.deleteAllAlertRules,
          // Stale fired events would otherwise suppress fresh dedup of the
          // newly imported rules.
          _dao.deleteAllAlertEvents,
          // Stale local tombstones and incremental event logs must not outlive
          // the restore or push pre-restore mutations on the next sync.
          _dao.deleteAllTombstones,
          _dao.deleteAllLedgerEvents,
        ]) {
          await table();
        }
        await _dao.deleteSetting(SyncSettingsKeys.lastEventSeq);
        await _dao.deleteSetting(portfolioIntradaySamplesKey);
        await _dao.deleteSetting(analysisReportKey);
        await _dao.deleteSetting(analysisConversationKey);
        // Clear any stale dirty/rebuild flags from before the restore when the
        // imported backup already carries consistent snapshots.
        await _dao.setSetting(
          historySyncDirtyKey,
          snapshots.isNotEmpty || holdings.isEmpty
              ? historyDirtyClear
              : historyDirtySet,
        );
        await _dao.setSetting(historyFullRebuildKey, '0');
        final revision = int.tryParse(
          await _dao.getSetting(ledgerRestoreRevisionKey) ?? '',
        ) ?? 0;
        await _dao.setSetting(ledgerRestoreRevisionKey, '${revision + 1}');
        // Explicit ids for every row: the validation model and the actual
        // written rows must agree (a used device's real AUTOINCREMENT
        // sequence would hand out different ids than maxExplicit+1 and
        // silently re-link references).
        final accountIds = _effectiveIdList(accounts);
        final holdingIds = _effectiveIdList(holdings);
        final transactionIds = _effectiveIdList(transactions);
        final ruleIds = _effectiveIdList(rules);
        for (var i = 0; i < accounts.length; i++) {
          final a = accounts[i];
          await _dao.createAccount(
            AccountsCompanion.insert(
              id: _idValue(accountIds, i),
              uuid: a['uuid'] == null
                  ? const Value.absent()
                  : Value(a['uuid'].toString()),
              name: a['name']?.toString() ?? '',
              type: a['type']?.toString() ?? 'cash',
              currency: Value(a['currency']?.toString() ?? 'CNY'),
              isOperating: a['isOperating'] == null
                  ? const Value.absent()
                  : Value(a['isOperating'] == true),
              note: a['note'] == null
                  ? const Value.absent()
                  : Value(a['note'].toString()),
              createdAt: Value(_parseDate(a['createdAt']) ?? DateTime.now()),
              updatedAt: Value(restoredAt),
            ),
          );
        }
        for (var i = 0; i < holdings.length; i++) {
          final h = holdings[i];
          await _dao.createHolding(
            HoldingsCompanion.insert(
              id: _idValue(holdingIds, i),
              uuid: h['uuid'] == null
                  ? const Value.absent()
                  : Value(h['uuid'].toString()),
              instrumentUuid: h['instrumentUuid'] == null
                  ? const Value.absent()
                  : Value(h['instrumentUuid'].toString()),
              accountId: (h['accountId'] as num?)?.toInt() ?? 0,
              name: h['name']?.toString() ?? '',
              assetType: h['assetType']?.toString() ?? 'cash',
              marketSource: Value(h['marketSource']?.toString() ?? 'manual'),
              symbol: h['symbol'] == null
                  ? const Value.absent()
                  : Value(h['symbol'].toString()),
              quantity: Value((h['quantity'] as num?)?.toDouble() ?? 0),
              costPrice: Value((h['costPrice'] as num?)?.toDouble() ?? 0),
              costRecorded: Value(
                h['costRecorded'] == null
                    // Backups written before the flag: every positive cost had
                    // been recorded explicitly and a 0 meant "unset". Mirrors the
                    // v11 -> v12 migration so a restore reads the same numbers.
                    ? ((h['costPrice'] as num?)?.toDouble() ?? 0) > 0
                    : h['costRecorded'] == true,
              ),
              latestPrice: Value((h['latestPrice'] as num?)?.toDouble() ?? 0),
              manualNavHistory: Value(h['manualNavHistory']?.toString()),
              costFxRate: h['costFxRate'] == null
                  ? const Value.absent()
                  : Value((h['costFxRate'] as num).toDouble()),
              purchaseDate: h['purchaseDate'] == null
                  ? const Value.absent()
                  : Value(_parseDate(h['purchaseDate']) ?? DateTime.now()),
              riskLevel: h['riskLevel'] == null
                  ? const Value.absent()
                  : Value(h['riskLevel'].toString()),
              categoryOverride: h['categoryOverride'] == null
                  ? const Value.absent()
                  : Value(h['categoryOverride'].toString()),
              currency: Value(h['currency']?.toString() ?? 'CNY'),
              note: h['note'] == null
                  ? const Value.absent()
                  : Value(h['note'].toString()),
              archived: Value(h['archived'] == true),
              createdAt: Value(_parseDate(h['createdAt']) ?? DateTime.now()),
              updatedAt: Value(restoredAt),
            ),
          );
        }
        for (var i = 0; i < transactions.length; i++) {
          final t = transactions[i];
          await _dao.createTransaction(
            TransactionsCompanion.insert(
              id: _idValue(transactionIds, i),
              uuid: t['uuid'] == null
                  ? const Value.absent()
                  : Value(t['uuid'].toString()),
              accountId: (t['accountId'] as num?)?.toInt() ?? 0,
              holdingId: t['holdingId'] == null
                  ? const Value.absent()
                  : Value((t['holdingId'] as num).toInt()),
              cashSourceId: t['cashSourceId'] == null
                  ? const Value.absent()
                  : Value((t['cashSourceId'] as num).toInt()),
              cashTargetId: t['cashTargetId'] == null
                  ? const Value.absent()
                  : Value((t['cashTargetId'] as num).toInt()),
              type: t['type']?.toString() ?? 'transfer_in',
              quantity: t['quantity'] == null
                  ? const Value.absent()
                  : Value((t['quantity'] as num).toDouble()),
              price: t['price'] == null
                  ? const Value.absent()
                  : Value((t['price'] as num).toDouble()),
              amount: (t['amount'] as num?)?.toDouble() ?? 0,
              currency: Value(t['currency']?.toString() ?? 'CNY'),
              occurredAt: _parseDate(t['occurredAt']) ?? DateTime.now(),
              note: t['note'] == null
                  ? const Value.absent()
                  : Value(t['note'].toString()),
              costMoved: t['costMoved'] == null
                  ? const Value.absent()
                  : Value(t['costMoved'] == true),
              // Absent in backups taken before the column existed; the replay
              // then falls back to the raw amount (the legacy behaviour).
              costMovedAmount: t['costMovedAmount'] == null
                  ? const Value.absent()
                  : Value((t['costMovedAmount'] as num).toDouble()),
              externalSellPrincipal: Value((t['externalSellPrincipal'] as num?)?.toDouble()),
              internalMove: t['internalMove'] == null
                  ? const Value.absent()
                  : Value(t['internalMove'] == true),
              redemptionGroup: Value(t['redemptionGroup'] as String?),
              opensHolding: Value(t['opensHolding'] as bool?),
              recordedAtMicros: Value((t['recordedAtMicros'] as num?)?.toInt()),
              legacySyncKey: Value(t['legacySyncKey'] as String?),
              ledgerUpdatedAt: Value(_parseDate(t['ledgerUpdatedAt']) ??
                  _parseDate(t['updatedAt']) ?? _parseDate(t['occurredAt'])),
              updatedAt: Value(restoredAt),
            ),
          );
        }
        for (final s in snapshots) {
          await _dao.upsertSnapshot(
            SnapshotsCompanion.insert(
              date: s['date']?.toString() ?? '',
              currency: Value(s['currency']?.toString() ?? 'CNY'),
              totalValue: (s['totalValue'] as num?)?.toDouble() ?? 0,
              totalCost: (s['totalCost'] as num?)?.toDouble() ?? 0,
              liabilities: Value((s['liabilities'] as num?)?.toDouble() ?? 0),
              holdingValues: Value(s['holdingValues'] as String?),
              realizedProfit: Value((s['realizedProfit'] as num?)?.toDouble()),
              profitAdjustment: Value((s['profitAdjustment'] as num?)?.toDouble()),
              // Stamp restored snapshots with restoredAt (which doubles as
              // SnapshotRow's LWW updatedAt) so a restore outranks stale server
              // snapshots or deletion tombstones on the next sync.
              createdAt: Value(restoredAt),
            ),
          );
        }
        for (var i = 0; i < rules.length; i++) {
          final r = rules[i];
          await _dao.createAlertRule(
            AlertRulesCompanion.insert(
              id: _idValue(ruleIds, i),
              uuid: r['uuid'] == null
                  ? const Value.absent()
                  : Value(r['uuid'].toString()),
              type: r['type']?.toString() ?? 'concentration',
              name: r['name']?.toString() ?? '',
              params: Value(r['params']?.toString() ?? '{}'),
              enabled: Value(r['enabled'] == true),
              createdAt: Value(_parseDate(r['createdAt']) ?? DateTime.now()),
              updatedAt: Value(restoredAt),
            ),
          );
        }
        // Populate canonical instruments and ensure every restored row carries
        // a stable UUIDv7 identity.
        await _dao.backfillInstrumentsForAllHoldings();
        // Restore carried-over settings (target-allocation plan & performance
        // preferences). Absent in older backups: skip, keeping device settings.
        final settings = payload['settings'];
        final plan = settings is Map ? settings['target_allocation'] : null;
        if (plan != null) {
          await _dao.setSetting(targetAllocationKey, plan.toString());
        } else if (payload['version'] == 2 && payload.containsKey('settings')) {
          await _dao.deleteSetting(targetAllocationKey);
        }
        if (settings is Map) {
          final startDate = settings['performance_start_date']?.toString();
          if (startDate != null && startDate.isNotEmpty) {
            await _dao.setSetting('performance_start_date', startDate);
          }
          final rf = settings['risk_free_rate_annual']?.toString();
          if (rf != null && rf.isNotEmpty) {
            await _dao.setSetting('risk_free_rate_annual', rf);
          }
        }
      });
      return ImportResult(
        ok: true,
        message: '导入成功：${accounts.length} 账户 / ${holdings.length} 持仓',
      );
    } on FormatException catch (e) {
      return ImportResult(ok: false, message: e.message);
    } catch (e) {
      return ImportResult(ok: false, message: '导入失败: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Serialization helpers
  // ---------------------------------------------------------------------------

  List<Map<String, dynamic>> _parseList(Object? value) {
    if (value is! List) return const [];
    return value.whereType<Map<String, dynamic>>().toList();
  }

  /// Original row id from a backup entry; backups created before the id
  /// fields were added fall back to the synthesized id (see
  /// [_effectiveIdList]) — import always writes the id explicitly so the
  /// validation model and the actual rows agree.
  static Value<int> _idValue(List<int> ids, int index) => Value(ids[index]);

  /// Checks that every foreign reference in the backup points at a row that
  /// is present in the same backup. A backup is a consistent snapshot of one
  /// device, so dangling references mean a corrupted or hand-edited file;
  /// importing it would silently break cost-basis and transfer math.
  static List<String> _validateReferences(
    List<Map<String, dynamic>> accounts,
    List<Map<String, dynamic>> holdings,
    List<Map<String, dynamic>> transactions,
  ) {
    final accountIds = _effectiveIdList(accounts).toSet();
    final holdingIds = _effectiveIdList(holdings).toSet();
    final problems = <String>[];
    for (final h in holdings) {
      final accountId = (h['accountId'] as num?)?.toInt();
      if (accountId == null || !accountIds.contains(accountId)) {
        problems.add('持仓「${h['name']}」引用的账户 $accountId 不存在');
      }
    }
    for (final t in transactions) {
      final accountId = (t['accountId'] as num?)?.toInt();
      if (accountId == null || !accountIds.contains(accountId)) {
        problems.add('交易 #${t['id']} 引用的账户 $accountId 不存在');
      }
      for (final field in ['holdingId', 'cashSourceId', 'cashTargetId']) {
        final v = (t[field] as num?)?.toInt();
        if (v != null && !holdingIds.contains(v)) {
          problems.add('交易 #${t['id']} 引用的持仓 $v 不存在');
        }
      }
    }
    return problems;
  }

  /// The id each row will receive after import: its explicit backup id, or
  /// a synthesized one continuing after the largest explicit id, assigned
  /// in list order. Import writes these ids explicitly (AUTOINCREMENT
  /// sequence on a used device would otherwise hand out different ids than
  /// this model assumes, silently re-linking foreign references).
  static List<int> _effectiveIdList(List<Map<String, dynamic>> rows) {
    var maxExplicit = 0;
    for (final r in rows) {
      final id = (r['id'] as num?)?.toInt() ?? 0;
      if (id > maxExplicit) maxExplicit = id;
    }
    var nextAuto = maxExplicit + 1;
    return [
      for (final r in rows)
        (r['id'] is num) ? (r['id'] as num).toInt() : nextAuto++,
    ];
  }

  static DateTime? _parseDate(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }

  static Map<String, dynamic> _accountToJson(AccountRow a) => {
    'id': a.id,
    if (a.uuid != null) 'uuid': a.uuid,
    'name': a.name,
    'type': a.type,
    'currency': a.currency,
    if (a.isOperating != null) 'isOperating': a.isOperating,
    'note': a.note,
    'createdAt': a.createdAt.toIso8601String(),
    'updatedAt': a.updatedAt.toIso8601String(),
  };

  static Map<String, dynamic> _holdingToJson(HoldingRow h) => {
    'id': h.id,
    if (h.uuid != null) 'uuid': h.uuid,
    if (h.instrumentUuid != null) 'instrumentUuid': h.instrumentUuid,
    'accountId': h.accountId,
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

  static Map<String, dynamic> _transactionToJson(TransactionRow t) => {
    'id': t.id,
    if (t.uuid != null) 'uuid': t.uuid,
    'accountId': t.accountId,
    'holdingId': t.holdingId,
    'cashSourceId': t.cashSourceId,
    'cashTargetId': t.cashTargetId,
    'type': t.type,
    'quantity': t.quantity,
    'price': t.price,
    'amount': t.amount,
    'currency': t.currency,
    'occurredAt': t.occurredAt.toIso8601String(),
    'note': t.note,
    'costMoved': t.costMoved,
    'costMovedAmount': t.costMovedAmount,
    if (t.externalSellPrincipal != null) 'externalSellPrincipal': t.externalSellPrincipal,
    if (t.ledgerUpdatedAt != null) 'ledgerUpdatedAt': t.ledgerUpdatedAt!.toIso8601String(),
    'internalMove': t.internalMove,
    if (t.redemptionGroup != null) 'redemptionGroup': t.redemptionGroup,
    if (t.opensHolding != null) 'opensHolding': t.opensHolding,
    if (t.recordedAtMicros != null) 'recordedAtMicros': t.recordedAtMicros,
    if (t.legacySyncKey != null) 'legacySyncKey': t.legacySyncKey,
    'updatedAt': t.updatedAt.toIso8601String(),
  };

  static Map<String, dynamic> _snapshotToJson(SnapshotRow s) => {
    'date': s.date,
    'currency': s.currency,
    'totalValue': s.totalValue,
    'totalCost': s.totalCost,
    'liabilities': s.liabilities,
    if (s.holdingValues != null) 'holdingValues': s.holdingValues,
    if (s.realizedProfit != null) 'realizedProfit': s.realizedProfit,
    if (s.profitAdjustment != null) 'profitAdjustment': s.profitAdjustment,
    'createdAt': s.createdAt.toIso8601String(),
  };

  static Map<String, dynamic> _ruleToJson(AlertRuleRow r) => {
    'id': r.id,
    if (r.uuid != null) 'uuid': r.uuid,
    'type': r.type,
    'name': r.name,
    'params': r.params,
    'enabled': r.enabled,
    'createdAt': r.createdAt.toIso8601String(),
    'updatedAt': r.updatedAt.toIso8601String(),
  };
}

/// Suggested file name for exports, e.g. asset_tracker_2026-08-08.json.
String backupFileName([DateTime? now]) => 'asset_tracker_${todayKey(now)}.json';
