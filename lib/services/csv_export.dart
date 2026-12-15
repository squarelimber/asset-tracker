import '../core/enums.dart';
import '../core/formats.dart';
import '../core/symbols.dart';
import '../data/database.dart';
import '../domain/holding_cost.dart';

/// Generates CSV strings for holdings and transactions (Excel-friendly,
/// UTF-8 with BOM so Chinese opens correctly in Excel).
class CsvExport {
  const CsvExport();

  static String _esc(String v) {
    final s = v.replaceAll('"', '""');
    // Neutralize spreadsheet formula injection: a leading =/+/-/@/\t/\r (or
    // leading whitespace followed by a formula prefix) can execute as a
    // formula when opened in Excel. Text fields only — numeric columns are
    // formatted separately.
    final trimmed = s.trimLeft();
    final needsGuard =
        s.isNotEmpty &&
        ('=+-@\t\r'.contains(s[0]) ||
            (trimmed.isNotEmpty && '=+-@'.contains(trimmed[0])));
    final guarded = needsGuard ? "'$s" : s;
    return '"$guarded"';
  }

  static String _num(double v) => v.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');

  /// Holdings CSV. [accountName] maps holding.accountId -> account name.
  /// Market value converts at the current rate; cost converts
  /// at the recorded purchase rate (costFxRate) falling back to the current
  /// rate. Converted fields that need an unavailable rate are blank.
  /// The 币种 column keeps each holding's original currency
  /// and the per-unit figures (数量/单价) remain in that currency.
  String holdings(
    List<HoldingRow> holdings,
    Map<int, String> accountName, {
    Map<String, double> cnyRates = const {},
  }) {
    final buf = StringBuffer('\uFEFF');
    buf.writeln(
        '账户,名称,类型,代码,数量,成本单价,最新价,币种,买入日期,市值(CNY),成本(CNY),收益(CNY)');
    for (final h in holdings) {
      final type = AssetType.fromStorage(h.assetType);
      final isLiability = type == AssetType.liability;
      final marketRate = valueRateOfOrNull(h, cnyRates);
      final costRate = costRateOfOrNull(h, cnyRates);
      final marketValueCny =
          marketRate == null ? null : nativeHoldingValueOf(h) * marketRate;
      final costCny = isLiability
          ? (marketRate == null ? null : 0.0)
          : (costRate == null
                ? null
                : (type.isAmountBased
                          ? effectiveCostOf(h)
                          : h.quantity * h.costPrice) *
                      costRate);
      final profitCny = isLiability
          ? (marketValueCny == null ? null : 0.0)
          : (marketValueCny == null || costCny == null
                ? null
                : marketValueCny - costCny);
      buf.writeln(
        [
          _esc(accountName[h.accountId] ?? ''),
          _esc(h.name),
          type.label,
          _esc(h.symbol ?? ''),
          _num(h.quantity),
          _num(h.costPrice),
          _num(h.latestPrice),
          h.currency,
          h.purchaseDate == null ? '' : Formats.date(h.purchaseDate!),
          marketValueCny == null ? '' : _num(marketValueCny),
          costCny == null ? '' : _num(costCny),
          profitCny == null ? '' : _num(profitCny),
        ].join(','),
      );
    }
    return buf.toString();
  }

  /// Transactions CSV. [holdingName] maps holdingId -> holding name.
  String transactions(List<TransactionRow> txns, Map<int, String> holdingName) {
    final buf = StringBuffer('\uFEFF');
    buf.writeln('日期,类型,持仓,数量,单价,金额,币种,备注');
    for (final t in txns) {
      final type = TransactionType.fromStorage(t.type);
      final primaryHoldingId =
          t.holdingId ??
          (type == TransactionType.transferOut
              ? t.cashSourceId ?? t.cashTargetId
              : t.cashTargetId ?? t.cashSourceId);
      buf.writeln([
        Formats.date(t.occurredAt.toLocal()),
        type.label,
        _esc(primaryHoldingId == null ? '' : (holdingName[primaryHoldingId] ?? '')),
        t.quantity == null ? '' : _num(t.quantity!),
        t.price == null ? '' : _num(t.price!),
        _num(t.amount),
        t.currency,
        _esc(t.note ?? ''),
      ].join(','));
    }
    return buf.toString();
  }

  /// Detailed transactions CSV for the unified history page: adds account
  /// and counterparty (cash source / target / transfer partner) columns.
  String transactionsDetailed(
    List<TransactionRow> txns,
    Map<int, String> holdingName,
    Map<int, String> accountName,
  ) {
    final buf = StringBuffer('\uFEFF');
    buf.writeln('日期,类型,账户,持仓,数量,单价,金额,币种,对手方,备注');
    for (final t in txns) {
      final type = TransactionType.fromStorage(t.type);
      final primaryHoldingId =
          t.holdingId ??
          (type == TransactionType.transferOut
              ? t.cashSourceId ?? t.cashTargetId
              : t.cashTargetId ?? t.cashSourceId);
      final counterpartyId = switch (type) {
        TransactionType.buy => t.cashSourceId,
        TransactionType.sell ||
        TransactionType.dividend ||
        TransactionType.income ||
        TransactionType.expense =>
          t.cashTargetId == primaryHoldingId ? null : t.cashTargetId,
        TransactionType.transferIn =>
          t.cashSourceId == primaryHoldingId ? null : t.cashSourceId,
        TransactionType.transferOut =>
          t.cashTargetId == primaryHoldingId ? null : t.cashTargetId,
        _ => null,
      };
      final counterparty =
          counterpartyId == null ? '' : (holdingName[counterpartyId] ?? '');
      buf.writeln([
        Formats.date(t.occurredAt.toLocal()),
        type.label,
        _esc(accountName[t.accountId] ?? ''),
        _esc(primaryHoldingId == null ? '' : (holdingName[primaryHoldingId] ?? '')),
        t.quantity == null ? '' : _num(t.quantity!),
        t.price == null ? '' : _num(t.price!),
        _num(t.amount),
        t.currency,
        _esc(counterparty),
        _esc(t.note ?? ''),
      ].join(','));
    }
    return buf.toString();
  }
}
