import 'dart:math';

import 'package:drift/drift.dart';

import '../core/enums.dart';
import '../core/formats.dart';
import '../core/history_sync.dart';
import '../core/nav_history.dart';
import '../core/symbols.dart';
import '../core/uuid_v7.dart';
import '../domain/instrument_registry.dart';
import '../domain/transaction_identity.dart';
import 'database.dart';

/// Data access layer for accounts, holdings, transactions and snapshots.
class AssetDao {
  AssetDao(this._db);

  final AppDatabase _db;
  static final _random = Random.secure();
  static int _lastRecordedAt = 0;

  /// Explicit IDs prevent offline devices from allocating the same local
  /// sequence number. Keep them exact in JavaScript and JSON as well as SQLite.
  static int newSyncId() {
    const block = 67108864; // 2^26
    const first = 4503599627370496; // 2^52
    return first + _random.nextInt(block) * block + _random.nextInt(block);
  }

  // ---------------------------------------------------------------------------
  // Accounts
  // ---------------------------------------------------------------------------

  Stream<List<AccountRow>> watchAccounts() {
    return (_db.select(
      _db.accounts,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).watch();
  }

  Future<AccountRow?> getAccount(int id) {
    return (_db.select(
      _db.accounts,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<AccountRow?> getAccountByUuid(String uuid) {
    return (_db.select(
      _db.accounts,
    )..where((t) => t.uuid.equals(uuid))).getSingleOrNull();
  }

  Future<int> createAccount(AccountsCompanion entry) => _db
      .into(_db.accounts)
      .insert(
        entry.copyWith(
          id: entry.id.present ? entry.id : Value(newSyncId()),
          uuid: entry.uuid.present && entry.uuid.value != null
              ? entry.uuid
              : Value(UuidV7.generate()),
        ),
      );

  Future<int> updateAccount(AccountRow account, {DateTime? now}) async {
    final stmt = _db.update(_db.accounts)
      ..where((t) => t.id.equals(account.id));
    return stmt.write(
      AccountsCompanion(
        uuid: account.uuid == null ? const Value.absent() : Value(account.uuid),
        name: Value(account.name),
        type: Value(account.type),
        currency: Value(account.currency),
        isOperating: Value(account.isOperating),
        note: Value(account.note),
        updatedAt: Value(now ?? DateTime.now()),
      ),
    );
  }

  /// Updates the editable account fields without overwriting values that may
  /// have changed while the edit dialog was open.
  Future<int> updateAccountDetails(
    int id, {
    required String name,
    required String? note,
  }) {
    return (_db.update(_db.accounts)..where((t) => t.id.equals(id))).write(
      AccountsCompanion(
        name: Value(name),
        note: Value(note),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<int> deleteAccount(int id) async {
    return _db.transaction(() async {
      final holdings = await (_db.select(
        _db.holdings,
      )..where((t) => t.accountId.equals(id))).get();
      final localTransactions = await (_db.select(
        _db.transactions,
      )..where((t) => t.accountId.equals(id))).get();
      final related = await _transactionsAffectedByHoldingDeletion(
        holdings.map((h) => h.id).toList(),
        initial: localTransactions,
      );
      final holdingIds = holdings.map((h) => h.id).toSet();
      if (related.values.any(
        (row) =>
            row.accountId != id ||
            [
              row.holdingId,
              row.cashSourceId,
              row.cashTargetId,
            ].whereType<int>().any((ref) => !holdingIds.contains(ref)),
      )) {
        throw ArgumentError('此账户仍有关联的跨账户流水，请先撤销关联流水，或归档持仓');
      }
      for (final t in related.values) {
        await deleteTransaction(t.id);
      }
      for (final h in holdings) {
        await deleteHoldingRowOnly(h.id);
      }
      await deleteAccountRowOnly(id);
      await setSetting(historySyncDirtyKey, historyDirtySet);
      return id;
    });
  }

  Future<void> deleteAccountRowOnly(int id) async {
    await (_db.delete(_db.accounts)..where((t) => t.id.equals(id))).go();
    await upsertTombstone('accounts', '$id');
  }

  /// Moves a legacy row out of a colliding local sequence slot. References
  /// are moved in the same SQLite transaction as the subsequent merge.
  Future<void> rekeySyncAccount(int oldId, int newId) async {
    await (_db.update(_db.accounts)..where((t) => t.id.equals(oldId))).write(
      AccountsCompanion(id: Value(newId)),
    );
    await (_db.update(_db.holdings)..where((t) => t.accountId.equals(oldId)))
        .write(HoldingsCompanion(accountId: Value(newId)));
    await (_db.update(_db.transactions)
          ..where((t) => t.accountId.equals(oldId)))
        .write(TransactionsCompanion(accountId: Value(newId)));
  }

  Future<void> rekeySyncHolding(int oldId, int newId) async {
    await (_db.update(_db.holdings)..where((t) => t.id.equals(oldId))).write(
      HoldingsCompanion(id: Value(newId)),
    );
    await (_db.update(_db.transactions)
          ..where((t) => t.holdingId.equals(oldId)))
        .write(TransactionsCompanion(holdingId: Value(newId)));
    await (_db.update(_db.transactions)
          ..where((t) => t.cashSourceId.equals(oldId)))
        .write(TransactionsCompanion(cashSourceId: Value(newId)));
    await (_db.update(_db.transactions)
          ..where((t) => t.cashTargetId.equals(oldId)))
        .write(TransactionsCompanion(cashTargetId: Value(newId)));
  }

  Future<void> rekeySyncTransaction(int oldId, int newId) async {
    final row = await getTransaction(oldId);
    if (row == null) return;
    await (_db.update(
      _db.transactions,
    )..where((t) => t.id.equals(oldId))).write(
      TransactionsCompanion(
        id: Value(newId),
        recordedAtMicros: Value(
          row.recordedAtMicros ?? legacyTransactionEntryOrder(oldId),
        ),
      ),
    );
  }

  Future<void> rekeySyncAlertRule(int oldId, int newId) async {
    await (_db.update(_db.alertRules)..where((t) => t.id.equals(oldId))).write(
      AlertRulesCompanion(id: Value(newId)),
    );
    await (_db.update(_db.alertEvents)..where((t) => t.ruleId.equals(oldId)))
        .write(AlertEventsCompanion(ruleId: Value(newId)));
  }

  // ---------------------------------------------------------------------------
  // Holdings
  // ---------------------------------------------------------------------------

  Stream<List<HoldingRow>> watchHoldings() {
    return (_db.select(_db.holdings)..orderBy([
          (t) => OrderingTerm.asc(t.createdAt),
          (t) => OrderingTerm.asc(t.id),
        ]))
        .watch();
  }

  Stream<List<HoldingRow>> watchHoldingsByAccount(int accountId) {
    return (_db.select(_db.holdings)
          ..where((t) => t.accountId.equals(accountId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .watch();
  }

  Future<List<HoldingRow>> getHoldings() =>
      (_db.select(_db.holdings)..orderBy([
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
          .get();

  Future<HoldingRow?> getHolding(int id) {
    return (_db.select(
      _db.holdings,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<HoldingRow?> getHoldingBySymbol(String symbol) {
    return (_db.select(
      _db.holdings,
    )..where((t) => t.symbol.equals(symbol))).getSingleOrNull();
  }

  Future<HoldingRow?> getHoldingByUuid(String uuid) {
    return (_db.select(
      _db.holdings,
    )..where((t) => t.uuid.equals(uuid))).getSingleOrNull();
  }

  Future<int> createHolding(HoldingsCompanion entry) => _db
      .into(_db.holdings)
      .insert(
        entry.copyWith(
          id: entry.id.present ? entry.id : Value(newSyncId()),
          uuid: entry.uuid.present && entry.uuid.value != null
              ? entry.uuid
              : Value(UuidV7.generate()),
        ),
      );

  Future<void> updateHolding(HoldingRow holding, {DateTime? now}) async {
    final stmt = _db.update(_db.holdings)
      ..where((t) => t.id.equals(holding.id));
    await stmt.write(
      HoldingsCompanion(
        uuid: holding.uuid == null ? const Value.absent() : Value(holding.uuid),
        instrumentUuid: holding.instrumentUuid == null
            ? const Value.absent()
            : Value(holding.instrumentUuid),
        name: Value(holding.name),
        accountId: Value(holding.accountId),
        assetType: Value(holding.assetType),
        marketSource: Value(holding.marketSource),
        symbol: Value(holding.symbol),
        quantity: Value(holding.quantity),
        costPrice: Value(holding.costPrice),
        costRecorded: Value(holding.costRecorded),
        latestPrice: Value(holding.latestPrice),
        manualNavHistory: Value(holding.manualNavHistory),
        costFxRate: Value(holding.costFxRate),
        currency: Value(holding.currency),
        purchaseDate: Value(holding.purchaseDate),
        riskLevel: Value(holding.riskLevel),
        categoryOverride: Value(holding.categoryOverride),
        note: Value(holding.note),
        archived: Value(holding.archived),
        updatedAt: Value(now ?? DateTime.now()),
      ),
    );
  }

  /// Archives (or un-archives) a holding. Archived rows stay in the database
  /// — including their transactions and earnings-calendar history — but are
  /// hidden from the default holdings views.
  Future<void> setArchived(int id, bool archived, {DateTime? now}) async {
    final stmt = _db.update(_db.holdings)..where((t) => t.id.equals(id));
    await stmt.write(
      HoldingsCompanion(
        archived: Value(archived),
        updatedAt: Value(now ?? DateTime.now()),
      ),
    );
  }

  /// Deletes a holding and all flows demonstrably linked to it.
  Future<int> deleteHolding(int id) async {
    return _db.transaction(() async {
      final related = await _transactionsAffectedByHoldingDeletion([id]);
      for (final t in related.values) {
        await deleteTransaction(t.id);
      }
      await deleteHoldingRowOnly(id);
      await setSetting(historySyncDirtyKey, historyDirtySet);
      return id;
    });
  }

  Future<Map<int, TransactionRow>> _transactionsAffectedByHoldingDeletion(
    List<int> holdingIds, {
    List<TransactionRow> initial = const [],
  }) async {
    final related = {for (final row in initial) row.id: row};
    if (holdingIds.isNotEmpty) {
      final rows =
          await (_db.select(_db.transactions)..where(
                (t) =>
                    t.holdingId.isIn(holdingIds) |
                    t.cashSourceId.isIn(holdingIds) |
                    t.cashTargetId.isIn(holdingIds),
              ))
              .get();
      related.addEntries(rows.map((row) => MapEntry(row.id, row)));
    }
    for (final row in related.values.toList()) {
      final partner = await getRedemptionPartner(row);
      if (partner != null) related[partner.id] = partner;
    }
    return related;
  }

  /// Deletes a holding row and writes its tombstone WITHOUT touching its
  /// transactions. Used by sync dedup: the merge has already re-pointed the
  /// loser holding's flows to the surviving holding (same flow ids, new
  /// holding refs), so cascading here would tombstone those flows and the
  /// upsert guard would drop their re-insertion — losing the history.
  Future<void> deleteHoldingRowOnly(
    int id, {
    bool writeTombstone = true,
  }) async {
    return _db.transaction(() async {
      await (_db.delete(_db.holdings)..where((t) => t.id.equals(id))).go();
      if (writeTombstone) {
        await upsertTombstone('holdings', '$id');
      }
    });
  }

  /// Writes a refreshed market price. Market auto-refreshes leave `updatedAt`
  /// untouched so volatile quotes do not look like user edits; pass
  /// [bumpUpdatedAt] = `true` when the user manually enters a price so
  /// multi-device sync propagates the manual quote instead of reverting it.
  Future<void> updateHoldingPrice(
    int id,
    double price, {
    bool bumpUpdatedAt = false,
    DateTime? now,
  }) async {
    final stmt = _db.update(_db.holdings)..where((t) => t.id.equals(id));
    await stmt.write(
      HoldingsCompanion(
        latestPrice: Value(price),
        updatedAt: bumpUpdatedAt
            ? Value(now ?? DateTime.now())
            : const Value.absent(),
      ),
    );
  }

  /// Keeps actual bank NAV observations separate from ledger transactions.
  /// A backdated point changes the chart without repricing today's holding
  /// unless [updateLatestPrice] is explicitly set to `true` (e.g. T+1 yesterday
  /// NAV publication). Recording today's NAV updates `latestPrice` without
  /// dirtying prior historical snapshots.
  Future<void> recordManualNav(
    int id,
    DateTime date,
    double price, {
    DateTime? now,
    bool? updateLatestPrice,
  }) async {
    final recordedAt = now ?? DateTime.now();
    final today = todayKey(recordedAt);
    final day = todayKey(date);
    if (!price.isFinite || price <= 0 || day.compareTo(today) > 0) {
      throw ArgumentError('净值须大于 0，日期须为今天或更早');
    }
    final shouldUpdateLatest = updateLatestPrice ?? (day == today);
    await transaction(() async {
      final holding = await getHolding(id);
      if (holding == null || !hasManualNav(holding)) {
        throw ArgumentError('该持仓不支持手工净值记录');
      }
      final values = decodeNavHistory(holding.manualNavHistory)..[day] = price;
      await (_db.update(_db.holdings)..where((t) => t.id.equals(id))).write(
        HoldingsCompanion(
          manualNavHistory: Value(encodeNavHistory(values)),
          latestPrice: shouldUpdateLatest ? Value(price) : const Value.absent(),
          updatedAt: Value(recordedAt),
        ),
      );
      if (day != today) {
        await setSetting(historyFullRebuildKey, '1');
        await setSetting(historySyncDirtyKey, historyDirtySet);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Transactions
  // ---------------------------------------------------------------------------

  Stream<List<TransactionRow>> watchTransactions() {
    return (_db.select(
      _db.transactions,
    )..orderBy([(t) => OrderingTerm.desc(t.occurredAt)])).watch();
  }

  Stream<List<TransactionRow>> watchTransactionsByAccount(int accountId) {
    final transactions = _db.transactions;
    final source = _db.alias(_db.holdings, 'source_holding');
    final target = _db.alias(_db.holdings, 'target_holding');
    final query = _db.select(transactions).join([
      leftOuterJoin(source, source.id.equalsExp(transactions.cashSourceId)),
      leftOuterJoin(target, target.id.equalsExp(transactions.cashTargetId)),
    ]);
    query.where(
      transactions.accountId.equals(accountId) |
          (transactions.type.isIn([
                TransactionType.transferIn.storageName,
                TransactionType.transferOut.storageName,
              ]) &
              (source.accountId.equals(accountId) |
                  target.accountId.equals(accountId))),
    );
    query.orderBy([OrderingTerm.desc(transactions.occurredAt)]);
    return query.watch().map(
      (rows) => rows.map((row) => row.readTable(transactions)).toList(),
    );
  }

  /// Transactions where the holding is the subject (holdingId) or a transfer
  /// counterparty (cashSourceId / cashTargetId), so transfers and loan
  /// repayments show up in the holding's detail sheet too.
  Stream<List<TransactionRow>> watchTransactionsByHolding(int holdingId) {
    return (_db.select(_db.transactions)
          ..where(
            (t) =>
                t.holdingId.equals(holdingId) |
                t.cashSourceId.equals(holdingId) |
                t.cashTargetId.equals(holdingId),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.occurredAt)]))
        .watch();
  }

  /// One-shot variant of [watchTransactionsByHolding].
  Future<List<TransactionRow>> getTransactionsForHolding(int holdingId) async {
    return (await (_db.select(_db.transactions)..where(
            (t) =>
                t.holdingId.equals(holdingId) |
                t.cashSourceId.equals(holdingId) |
                t.cashTargetId.equals(holdingId),
          ))
          .get())
      ..sort(compareTransactionEntryOrder);
  }

  Future<List<TransactionRow>> getTransactions() async =>
      (await _db.select(_db.transactions).get())
        ..sort(compareTransactionEntryOrder);

  Future<TransactionRow?> getRedemptionPartner(TransactionRow row) async {
    if (!isRedemptionLeg(row)) return null;
    final group = row.redemptionGroup;
    final candidates =
        await (_db.select(_db.transactions)..where(
              (t) => group != null
                  ? t.redemptionGroup.equals(group)
                  : t.occurredAt.equals(row.occurredAt) &
                        t.redemptionGroup.isNull(),
            ))
            .get();
    return redemptionPartner(row, candidates);
  }

  Future<List<TransactionRow>> getTransactionsSince(DateTime start) =>
      (_db.select(
        _db.transactions,
      )..where((t) => t.occurredAt.isBiggerOrEqualValue(start))).get();

  Future<TransactionRow?> getTransactionByUuid(String uuid) {
    return (_db.select(
      _db.transactions,
    )..where((t) => t.uuid.equals(uuid))).getSingleOrNull();
  }

  Future<int> createTransaction(TransactionsCompanion entry) {
    final withUuid = entry.uuid.present && entry.uuid.value != null
        ? entry
        : entry.copyWith(uuid: Value(UuidV7.generate()));
    // Sync and restore already carry a persistent identity. Keep distinct
    // IDs even when their trades happened to have identical values.
    if (withUuid.id.present) return _db.into(_db.transactions).insert(withUuid);
    return transaction(() async {
      await _rejectDuplicateTransaction(withUuid);
      final now = DateTime.now().microsecondsSinceEpoch;
      _lastRecordedAt = max(now, _lastRecordedAt + 1);
      return _db.into(_db.transactions).insert(withUuid.copyWith(
        id: Value(newSyncId()),
        recordedAtMicros: Value(_lastRecordedAt),
        opensHolding: withUuid.opensHolding.present
            ? withUuid.opensHolding
            : const Value(false),
      ));
    });
  }

  Future<void> _rejectDuplicateTransaction(TransactionsCompanion entry) async {
    final holdingId = entry.holdingId.value;
    if (holdingId == null) return;
    final matches = await (_db.select(_db.transactions)..where((t) =>
        t.accountId.equals(entry.accountId.value) &
        t.holdingId.equals(holdingId) &
        t.type.equals(entry.type.value) &
        t.occurredAt.equals(entry.occurredAt.value) &
        t.amount.equals(entry.amount.value))).get();
    if (matches.any((row) =>
        (!entry.id.present || row.id != entry.id.value) &&
        row.cashSourceId == entry.cashSourceId.value &&
        row.cashTargetId == entry.cashTargetId.value &&
        row.quantity == entry.quantity.value &&
        row.price == entry.price.value &&
        row.currency == (entry.currency.present ? entry.currency.value : 'CNY') &&
        row.note == entry.note.value &&
        row.redemptionGroup == entry.redemptionGroup.value)) {
      throw ArgumentError('同一时间已存在完全相同的一笔流水，请核对交易时间和金额');
    }
  }

  Future<TransactionRow?> getTransaction(int id) {
    return (_db.select(
      _db.transactions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// Whether a position changed after the original mutation was recorded.
  Future<bool> hasNewerTransaction(int holdingId, TransactionRow row) async {
    final rows = await getTransactionsForHolding(holdingId);
    return rows.any(
      (other) =>
          other.holdingId == holdingId &&
          compareTransactionEntryOrder(other, row) > 0,
    );
  }

  Future<int> deleteTransaction(int id) async {
    return _db.transaction(() async {
      await (_db.delete(_db.transactions)..where((t) => t.id.equals(id))).go();
      await upsertTombstone('transactions', '$id');
      return id;
    });
  }

  /// Writes a transaction row as-is (used by sync to apply merged rows
  /// without re-running the buy/sell/transfer linkage logic).
  Future<void> updateTransaction(
    TransactionRow t, {
    DateTime? now,
    bool checkDuplicate = false,
  }) async {
    if (checkDuplicate) await _rejectDuplicateTransaction(t.toCompanion(false));
    final stmt = _db.update(_db.transactions)..where((c) => c.id.equals(t.id));
    await stmt.write(
      TransactionsCompanion(
        uuid: t.uuid == null ? const Value.absent() : Value(t.uuid),
        accountId: Value(t.accountId),
        holdingId: Value(t.holdingId),
        cashSourceId: Value(t.cashSourceId),
        cashTargetId: Value(t.cashTargetId),
        type: Value(t.type),
        quantity: Value(t.quantity),
        price: Value(t.price),
        amount: Value(t.amount),
        currency: Value(t.currency),
        occurredAt: Value(t.occurredAt),
        note: Value(t.note),
        costMoved: Value(t.costMoved),
        costMovedAmount: Value(t.costMovedAmount),
        externalSellPrincipal: Value(t.externalSellPrincipal),
        internalMove: Value(t.internalMove),
        redemptionGroup: Value(t.redemptionGroup),
        opensHolding: Value(t.opensHolding),
        recordedAtMicros: Value(t.recordedAtMicros),
        legacySyncKey: Value(t.legacySyncKey),
        ledgerUpdatedAt: Value(t.ledgerUpdatedAt),
        updatedAt: Value(now ?? DateTime.now()),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Price cache
  // ---------------------------------------------------------------------------

  Future<PriceCacheRow?> getCachedPrice(String symbol) {
    return (_db.select(
      _db.priceCache,
    )..where((t) => t.symbol.equals(symbol))).getSingleOrNull();
  }

  Future<Map<String, PriceCacheRow>> getCachedPrices(
    List<String> symbols,
  ) async {
    if (symbols.isEmpty) return {};
    final rows = await (_db.select(
      _db.priceCache,
    )..where((t) => t.symbol.isIn(symbols))).get();
    return {for (final r in rows) r.symbol: r};
  }

  /// Overwrite the cached quote for the row's symbol.
  ///
  /// Takes a [PriceCacheCompanion] rather than a [PriceCacheRow] so a refresh
  /// can write *explicit* nulls. `insertOnConflictUpdate` merges — a row built
  /// from a data class omits its null columns, so a source that returns a price
  /// but no move (gold with no previous close, a fund with no NAVCHGRT) would
  /// leave the *previous* `change` / `prev_close` in place while still bumping
  /// `fetched_at`. The "written today" guard then passes and the stale move is
  /// read back as today's — worst after the app has been closed for a while,
  /// when the leftover value is days or weeks old. A companion's `Value(null)`
  /// lands as a real NULL, so every refresh fully replaces the row.
  Future<void> upsertPriceCache(PriceCacheCompanion row) {
    return _db.into(_db.priceCache).insertOnConflictUpdate(row);
  }

  // ---------------------------------------------------------------------------
  // Snapshots
  // ---------------------------------------------------------------------------

  Future<SnapshotRow?> getSnapshot(String date, String currency) {
    return (_db.select(_db.snapshots)
          ..where((t) => t.date.equals(date) & t.currency.equals(currency)))
        .getSingleOrNull();
  }

  Future<SnapshotRow?> getLatestSnapshot(String currency) =>
      (_db.select(_db.snapshots)
            ..where((row) => row.currency.equals(currency))
            ..orderBy([(row) => OrderingTerm.desc(row.date)])
            ..limit(1))
          .getSingleOrNull();

  Stream<List<SnapshotRow>> watchSnapshots({String? currency}) {
    final query = _db.select(_db.snapshots)
      ..orderBy([(t) => OrderingTerm.asc(t.date)]);
    if (currency != null) {
      query.where((t) => t.currency.equals(currency));
    }
    return query.watch();
  }

  Future<void> upsertSnapshot(SnapshotsCompanion entry) {
    // Legacy writers/sync peers must clear a previous explanation rather
    // than attaching old holdings to a new aggregate with the same key.
    return _db
        .into(_db.snapshots)
        .insertOnConflictUpdate(
          entry.copyWith(
            holdingValues: entry.holdingValues.present
                ? entry.holdingValues
                : const Value(null),
            realizedProfit: entry.realizedProfit.present
                ? entry.realizedProfit
                : const Value(null),
            profitAdjustment: entry.profitAdjustment.present
                ? entry.profitAdjustment
                : const Value(null),
          ),
        );
  }

  /// Deletes snapshots strictly before [date] (yyyy-MM-dd), recording a
  /// sync tombstone per removed row so other devices do not resurrect
  /// them from the server snapshot on the next merge.
  ///
  /// [replacedKeys] holds the `date|currency` rows the caller is about to
  /// re-insert in the same transaction (a full rebuild recomputes the whole
  /// window). Those days must NOT be tombstoned: `deletedAt` is stamped with
  /// the clock *as each row is visited* — a 2000-day loop takes tens of
  /// seconds — while the rebuilt rows carry the instant the rebuild began,
  /// which is earlier. The tombstone would then outrank the very row it was
  /// meant to replace and the next merge would delete the whole freshly
  /// rebuilt history (2026-10-09: an auto sync at 15:40 wiped every day but
  /// today from a rebuild that finished at 15:23). Any tombstone already on
  /// record for those keys is obsolete for the same reason, so it is cleared
  /// too — the fix then does not depend on clock ordering at all.
  Future<void> deleteSnapshotsBefore(
    String date, {
    Set<String> replacedKeys = const {},
  }) async {
    final doomed = await (_db.select(
      _db.snapshots,
    )..where((t) => t.date.isSmallerThanValue(date))).get();
    await (_db.delete(
      _db.snapshots,
    )..where((t) => t.date.isSmallerThanValue(date))).go();
    for (final row in doomed) {
      final key = '${row.date}|${row.currency}';
      if (replacedKeys.contains(key)) continue;
      await upsertTombstone('snapshots', key);
    }
    if (replacedKeys.isEmpty) return;
    // Chunked: SQLite caps how many parameters one statement may bind.
    final keys = replacedKeys.toList();
    for (var i = 0; i < keys.length; i += 500) {
      final end = i + 500 < keys.length ? i + 500 : keys.length;
      await (_db.delete(_db.syncTombstones)..where(
            (t) =>
                t.table.equals('snapshots') &
                t.rowKey.isIn(keys.sublist(i, end)),
          ))
          .go();
    }
  }

  /// Deletes one snapshot row by its composite key (with tombstone).
  Future<void> deleteSnapshot(String date, String currency) async {
    await (_db.delete(
      _db.snapshots,
    )..where((t) => t.date.equals(date) & t.currency.equals(currency))).go();
    await upsertTombstone('snapshots', '$date|$currency');
  }

  /// Bulk-inserts snapshots in one transaction (much faster than per-row).
  Future<void> batchInsertSnapshots(
    List<SnapshotRow> rows, {
    bool orReplace = true,
  }) async {
    await _db.batch((b) {
      for (final row in rows) {
        b.insert(
          _db.snapshots,
          row,
          mode: orReplace ? InsertMode.replace : InsertMode.insert,
        );
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Settings (key-value app state)
  // ---------------------------------------------------------------------------

  Future<String?> getSetting(String key) async {
    final row = await (_db.select(
      _db.settings,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) {
    return _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: key, value: Value(value)),
        );
  }

  Future<void> deleteSetting(String key) async {
    await (_db.delete(_db.settings)..where((t) => t.key.equals(key))).go();
  }

  /// Watches one settings row so providers can react to flag flips (e.g.
  /// a startup auto-sync setting the history dirty flag after the provider
  /// was first computed).
  ///
  /// The `distinct()` is load-bearing, not cosmetic. Drift re-runs the query
  /// and emits on **any** write to the settings table — including writes to
  /// other keys — and Riverpod re-executes a dependent provider for every
  /// emission even when the value is identical. Without the dedupe, a
  /// provider that watches a flag and also writes some *other* setting
  /// re-triggers itself forever. Seen 2026-09-16: the backfill started
  /// recording its last-run anchor, and `historySyncProvider` — which
  /// watches the dirty flag and calls the backfill — span in a loop, so the
  /// app flooded "已回填 1 天历史净值" snackbars and the earnings calendar
  /// reloaded endlessly.
  Stream<String?> watchSetting(String key) =>
      (_db.select(_db.settings)..where((t) => t.key.equals(key)))
          .watchSingleOrNull()
          .map((row) => row?.value)
          .distinct();

  // ---------------------------------------------------------------------------
  // Alert rules
  // ---------------------------------------------------------------------------

  Stream<List<AlertRuleRow>> watchAlertRules() {
    return (_db.select(
      _db.alertRules,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).watch();
  }

  Future<List<AlertRuleRow>> getAlertRules() =>
      _db.select(_db.alertRules).get();

  Future<AlertRuleRow?> getAlertRule(int id) {
    return (_db.select(
      _db.alertRules,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<AlertRuleRow?> getAlertRuleByUuid(String uuid) {
    return (_db.select(
      _db.alertRules,
    )..where((t) => t.uuid.equals(uuid))).getSingleOrNull();
  }

  Future<int> createAlertRule(AlertRulesCompanion entry) => _db
      .into(_db.alertRules)
      .insert(
        entry.copyWith(
          id: entry.id.present ? entry.id : Value(newSyncId()),
          uuid: entry.uuid.present && entry.uuid.value != null
              ? entry.uuid
              : Value(UuidV7.generate()),
        ),
      );

  Future<void> updateAlertRule(AlertRuleRow rule, {DateTime? now}) async {
    final stmt = _db.update(_db.alertRules)..where((t) => t.id.equals(rule.id));
    await stmt.write(
      AlertRulesCompanion(
        uuid: rule.uuid == null ? const Value.absent() : Value(rule.uuid),
        type: Value(rule.type),
        name: Value(rule.name),
        params: Value(rule.params),
        enabled: Value(rule.enabled),
        updatedAt: Value(now ?? DateTime.now()),
      ),
    );
  }

  Future<int> deleteAlertRule(int id) async {
    return _db.transaction(() async {
      await (_db.delete(_db.alertRules)..where((t) => t.id.equals(id))).go();
      await upsertTombstone('alertRules', '$id');
      return id;
    });
  }

  // ---------------------------------------------------------------------------
  // Alert events
  // ---------------------------------------------------------------------------

  Future<AlertEventRow?> getRecentAlertEvent(int ruleId, DateTime since) {
    return (_db.select(_db.alertEvents)
          ..where(
            (t) =>
                t.ruleId.equals(ruleId) &
                t.triggeredAt.isBiggerOrEqualValue(since),
          )
          ..limit(1))
        .getSingleOrNull();
  }

  Future<List<AlertEventRow>> getAlertEventsForDay(
    int ruleId,
    DateTime dayStart,
    DateTime dayEnd,
  ) {
    return (_db.select(_db.alertEvents)..where(
          (t) =>
              t.ruleId.equals(ruleId) &
              t.triggeredAt.isBiggerOrEqualValue(dayStart) &
              t.triggeredAt.isSmallerThanValue(dayEnd),
        ))
        .get();
  }

  Stream<List<AlertEventRow>> watchRecentAlertEvents({int limit = 20}) {
    return (_db.select(_db.alertEvents)
          ..orderBy([(t) => OrderingTerm.desc(t.triggeredAt)])
          ..limit(limit))
        .watch();
  }

  Future<int> createAlertEvent(AlertEventsCompanion entry) =>
      _db.into(_db.alertEvents).insert(entry);

  /// Clears all fired events (used on backup import so stale rule ids
  /// cannot suppress fresh dedup of newly imported rules).
  Future<void> deleteAllAlertEvents() => _db.delete(_db.alertEvents).go();

  // ---------------------------------------------------------------------------
  // Sync tombstones
  // ---------------------------------------------------------------------------

  Stream<List<SyncTombstoneRow>> watchTombstones() =>
      _db.select(_db.syncTombstones).watch();

  Future<List<SyncTombstoneRow>> getTombstones() =>
      _db.select(_db.syncTombstones).get();

  Future<void> upsertTombstone(
    String table,
    String rowKey, {
    DateTime? deletedAt,
  }) => _db
      .into(_db.syncTombstones)
      .insertOnConflictUpdate(
        SyncTombstonesCompanion.insert(
          table: table,
          rowKey: rowKey,
          deletedAt: Value(deletedAt ?? DateTime.now()),
        ),
      );

  Future<int> removeTombstone(String table, String rowKey) => (_db.delete(
    _db.syncTombstones,
  )..where((t) => t.table.equals(table) & t.rowKey.equals(rowKey))).go();

  /// Deletes a tombstone row entirely (used after a tombstone is pushed to
  /// the server so it does not re-apply locally).
  Future<void> deleteTombstoneRow(SyncTombstoneRow row) =>
      _db.delete(_db.syncTombstones).delete(row);

  Future<void> deleteAllTombstones() => _db.delete(_db.syncTombstones).go();

  // ---------------------------------------------------------------------------
  // Bulk access for backup/restore
  // ---------------------------------------------------------------------------

  Future<List<AccountRow>> getAccounts() => _db.select(_db.accounts).get();
  Future<List<SnapshotRow>> getSnapshots() => _db.select(_db.snapshots).get();

  Future<void> deleteAllTransactions() => _db.delete(_db.transactions).go();
  Future<void> deleteAllHoldings() => _db.delete(_db.holdings).go();
  Future<void> deleteAllAccounts() => _db.delete(_db.accounts).go();
  Future<void> deleteAllSnapshots() => _db.delete(_db.snapshots).go();
  Future<void> deleteAllAlertRules() => _db.delete(_db.alertRules).go();
  Future<void> deleteAllLedgerEvents() => _db.delete(_db.ledgerEvents).go();

  // ---------------------------------------------------------------------------
  // M2: Persistent daily price history & FX history
  // ---------------------------------------------------------------------------

  Future<void> upsertPriceHistory(
    String source,
    String symbol,
    Map<String, double> prices, {
    DateTime? fetchedAt,
  }) async {
    if (prices.isEmpty) return;
    final at = fetchedAt ?? DateTime.now();
    await _db.batch((b) {
      for (final entry in prices.entries) {
        if (!entry.value.isFinite || entry.value <= 0) continue;
        b.insert(
          _db.priceHistory,
          PriceHistoryCompanion.insert(
            source: source,
            symbol: symbol,
            date: entry.key,
            close: entry.value,
            fetchedAt: Value(at),
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<Map<String, double>> getPriceHistory(
    String source,
    String symbol, {
    String? fromDate,
    String? toDate,
  }) async {
    final query = _db.select(_db.priceHistory)
      ..where((t) {
        var expr = t.source.equals(source) & t.symbol.equals(symbol);
        if (fromDate != null) {
          expr = expr & t.date.isBiggerOrEqualValue(fromDate);
        }
        if (toDate != null) {
          expr = expr & t.date.isSmallerOrEqualValue(toDate);
        }
        return expr;
      })
      ..orderBy([(t) => OrderingTerm.asc(t.date)]);
    final rows = await query.get();
    return {for (final r in rows) r.date: r.close};
  }

  Future<({String minDate, String maxDate, int count})?> getPriceHistoryBounds(
    String source,
    String symbol,
  ) async {
    final rows = await (_db.select(_db.priceHistory)
          ..where((t) => t.source.equals(source) & t.symbol.equals(symbol))
          ..orderBy([(t) => OrderingTerm.asc(t.date)]))
        .get();
    if (rows.isEmpty) return null;
    return (
      minDate: rows.first.date,
      maxDate: rows.last.date,
      count: rows.length,
    );
  }

  Future<void> upsertFxRate(
    String currency,
    String date,
    double cnyRate, {
    DateTime? fetchedAt,
  }) async {
    final code = currency.trim().toUpperCase();
    if (code.isEmpty || code == 'CNY' || !cnyRate.isFinite || cnyRate <= 0) {
      return;
    }
    await _db.into(_db.fxHistory).insertOnConflictUpdate(
      FxHistoryCompanion.insert(
        currency: code,
        date: date,
        cnyRate: cnyRate,
        fetchedAt: Value(fetchedAt ?? DateTime.now()),
      ),
    );
  }

  Future<void> upsertFxHistory(
    String currency,
    Map<String, double> rates, {
    DateTime? fetchedAt,
  }) async {
    final code = currency.trim().toUpperCase();
    if (code.isEmpty || code == 'CNY' || rates.isEmpty) return;
    final at = fetchedAt ?? DateTime.now();
    await _db.batch((b) {
      for (final entry in rates.entries) {
        if (!entry.value.isFinite || entry.value <= 0) continue;
        b.insert(
          _db.fxHistory,
          FxHistoryCompanion.insert(
            currency: code,
            date: entry.key,
            cnyRate: entry.value,
            fetchedAt: Value(at),
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<Map<String, double>> getFxHistory(
    String currency, {
    String? fromDate,
    String? toDate,
  }) async {
    final code = currency.trim().toUpperCase();
    final query = _db.select(_db.fxHistory)
      ..where((t) {
        var expr = t.currency.equals(code);
        if (fromDate != null) {
          expr = expr & t.date.isBiggerOrEqualValue(fromDate);
        }
        if (toDate != null) {
          expr = expr & t.date.isSmallerOrEqualValue(toDate);
        }
        return expr;
      })
      ..orderBy([(t) => OrderingTerm.asc(t.date)]);
    final rows = await query.get();
    return {for (final r in rows) r.date: r.cnyRate};
  }

  Future<double?> getFxRateOnOrBefore(String currency, String date) async {
    final code = currency.trim().toUpperCase();
    if (code == 'CNY') return 1.0;
    final row = await (_db.select(_db.fxHistory)
          ..where((t) =>
              t.currency.equals(code) & t.date.isSmallerOrEqualValue(date))
          ..orderBy([(t) => OrderingTerm.desc(t.date)])
          ..limit(1))
        .getSingleOrNull();
    return row?.cnyRate;
  }

  // ---------------------------------------------------------------------------
  // M3: Canonical Instruments registry
  // ---------------------------------------------------------------------------

  Future<List<InstrumentRow>> getInstruments() =>
      _db.select(_db.instruments).get();

  Stream<List<InstrumentRow>> watchInstruments() =>
      _db.select(_db.instruments).watch();

  Future<InstrumentRow?> getInstrumentByKey(String canonicalKey) =>
      (_db.select(_db.instruments)
            ..where((t) => t.canonicalKey.equals(canonicalKey)))
          .getSingleOrNull();

  Future<InstrumentRow?> getInstrumentByUuid(String uuid) =>
      (_db.select(_db.instruments)..where((t) => t.uuid.equals(uuid)))
          .getSingleOrNull();

  Future<void> upsertInstrument(InstrumentsCompanion entry) =>
      _db.into(_db.instruments).insertOnConflictUpdate(entry);

  Future<void> deleteAllInstruments() => _db.delete(_db.instruments).go();

  /// Finds or creates the canonical [InstrumentRow] matching [holding] and
  /// links `holding.instrumentUuid` if not yet populated.
  Future<String> ensureInstrumentForHolding(HoldingRow holding) async {
    final type = AssetType.fromStorage(holding.assetType);
    final source = MarketSource.fromStorage(holding.marketSource);
    final fallbackUuid = holding.uuid ?? 'holding:${holding.id}';
    final key = canonicalInstrumentKey(
      assetType: type,
      marketSource: source,
      symbol: holding.symbol,
      currency: holding.currency,
      fallbackUuid: fallbackUuid,
    );
    final existingHoldingInstUuid =
        (holding.instrumentUuid != null && holding.instrumentUuid!.isNotEmpty)
        ? holding.instrumentUuid!
        : null;
    var instrument = await getInstrumentByKey(key);
    final now = DateTime.now();
    if (instrument == null) {
      // Reuse any synced/restored holding.instrumentUuid (when not already
      // bound to another canonical key) so multi-device sync and backup
      // restores converge instead of ping-ponging fresh random UUIDs.
      final canReuseUuid =
          existingHoldingInstUuid != null &&
          await getInstrumentByUuid(existingHoldingInstUuid) == null;
      final uuid = canReuseUuid ? existingHoldingInstUuid : UuidV7.generate();
      final pricing = PricingMode.ofAssetType(type);
      await _db.into(_db.instruments).insert(
        InstrumentsCompanion.insert(
          uuid: uuid,
          canonicalKey: key,
          name: holding.name,
          assetType: holding.assetType,
          marketSource: Value(holding.marketSource),
          symbol: holding.symbol == null
              ? const Value.absent()
              : Value(holding.symbol),
          currency: Value(holding.currency),
          pricingMode: pricing.storageName,
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      );
      instrument = await getInstrumentByUuid(uuid);
    }
    final targetUuid = instrument!.uuid;
    if (holding.instrumentUuid != targetUuid) {
      await (_db.update(_db.holdings)..where((t) => t.id.equals(holding.id)))
          .write(HoldingsCompanion(instrumentUuid: Value(targetUuid)));
    }
    return targetUuid;
  }

  /// Idempotently populates missing UUIDv7 identifiers and links every holding
  /// row to its canonical [InstrumentRow].
  Future<int> backfillInstrumentsForAllHoldings() async {
    return transaction(() async {
      // 1. Ensure all core rows have UUIDs (e.g., after legacy restore/import).
      final accounts = await getAccounts();
      for (final a in accounts) {
        if (a.uuid == null || a.uuid!.isEmpty) {
          await (_db.update(_db.accounts)..where((t) => t.id.equals(a.id)))
              .write(AccountsCompanion(uuid: Value(UuidV7.generate())));
        }
      }
      final holdings = await getHoldings();
      var linked = 0;
      for (final h in holdings) {
        var current = h;
        if (current.uuid == null || current.uuid!.isEmpty) {
          final generated = UuidV7.generate();
          await (_db.update(_db.holdings)..where((t) => t.id.equals(current.id)))
              .write(HoldingsCompanion(uuid: Value(generated)));
          current = current.copyWith(uuid: Value(generated));
        }
        final before = current.instrumentUuid;
        final after = await ensureInstrumentForHolding(current);
        if (before != after) linked++;
      }
      final txns = await getTransactions();
      for (final t in txns) {
        if (t.uuid == null || t.uuid!.isEmpty) {
          await (_db.update(_db.transactions)..where((c) => c.id.equals(t.id)))
              .write(TransactionsCompanion(uuid: Value(UuidV7.generate())));
        }
      }
      final rules = await getAlertRules();
      for (final r in rules) {
        if (r.uuid == null || r.uuid!.isEmpty) {
          await (_db.update(_db.alertRules)..where((c) => c.id.equals(r.id)))
              .write(AlertRulesCompanion(uuid: Value(UuidV7.generate())));
        }
      }
      return linked;
    });
  }

  // ---------------------------------------------------------------------------
  // M3: Append-only LedgerEvents outbox & inbox
  // ---------------------------------------------------------------------------

  Future<String> recordLedgerEvent({
    String? eventId,
    required String hlc,
    required String deviceId,
    required String entityTable,
    required String entityUuid,
    required String op,
    required String payloadJson,
    bool synced = false,
  }) async {
    final id = eventId ?? UuidV7.generate();
    await _db.into(_db.ledgerEvents).insert(
      LedgerEventsCompanion.insert(
        eventId: id,
        hlc: hlc,
        deviceId: deviceId,
        entityTable: entityTable,
        entityUuid: entityUuid,
        op: op,
        payload: Value(payloadJson),
        synced: Value(synced),
      ),
      mode: InsertMode.insertOrIgnore,
    );
    return id;
  }

  Future<List<LedgerEventRow>> getUnsyncedLedgerEvents({int limit = 500}) =>
      (_db.select(_db.ledgerEvents)
            ..where((t) => t.synced.equals(false))
            ..orderBy([(t) => OrderingTerm.asc(t.hlc)])
            ..limit(limit))
          .get();

  Future<void> markLedgerEventsSynced(List<String> eventIds) async {
    if (eventIds.isEmpty) return;
    await (_db.update(_db.ledgerEvents)
          ..where((t) => t.eventId.isIn(eventIds)))
        .write(const LedgerEventsCompanion(synced: Value(true)));
  }

  Future<bool> hasLedgerEvent(String eventId) async {
    final row = await (_db.select(_db.ledgerEvents)
          ..where((t) => t.eventId.equals(eventId)))
        .getSingleOrNull();
    return row != null;
  }

  Future<String?> getLatestLedgerEventHlc(
    String entityTable,
    String entityUuid,
  ) async {
    final row = await (_db.select(_db.ledgerEvents)
          ..where(
            (t) =>
                t.entityTable.equals(entityTable) &
                t.entityUuid.equals(entityUuid),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.hlc)])
          ..limit(1))
        .getSingleOrNull();
    return row?.hlc;
  }

  Future<List<LedgerEventRow>> getLedgerEvents({int limit = 500}) =>
      (_db.select(_db.ledgerEvents)
            ..orderBy([(t) => OrderingTerm.asc(t.hlc)])
            ..limit(limit))
          .get();

  /// Runs [action] inside a transaction.
  Future<T> transaction<T>(Future<T> Function() action) =>
      _db.transaction(action);
}
