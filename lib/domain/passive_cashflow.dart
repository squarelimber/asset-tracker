import '../core/enums.dart';
import '../core/formats.dart';
import '../data/database.dart';

class PassiveCashflowSource {
  const PassiveCashflowSource({
    required this.name,
    required this.holdingId,
    required this.dividendCny,
    required this.interestCny,
    required this.count,
  });

  final String name;
  final int? holdingId;
  final double dividendCny;
  final double interestCny;
  final int count;

  double get totalCny => dividendCny + interestCny;
}

class PassiveCashflowSummary {
  const PassiveCashflowSummary({
    required this.dividendCny,
    required this.interestCny,
    required this.dividendCount,
    required this.interestCount,
    required this.topSources,
    this.missingCurrencies = const {},
  });

  final double dividendCny;
  final double interestCny;
  final int dividendCount;
  final int interestCount;
  final List<PassiveCashflowSource> topSources;
  final Set<String> missingCurrencies;

  double get totalCny => dividendCny + interestCny;
  int get totalCount => dividendCount + interestCount;
}

/// Aggregates passive investment cashflows (stock/fund cash dividends plus
/// non-operating interest & yield-calibration inflows) within `[fromDate, toDate]`
/// (inclusive `YYYY-MM-DD` strings).
PassiveCashflowSummary computePassiveCashflow({
  required List<TransactionRow> transactions,
  required Map<int, HoldingRow> holdingsById,
  required Map<String, double> cnyRates,
  String? fromDate,
  String? toDate,
}) {
  var dividendCny = 0.0;
  var interestCny = 0.0;
  var dividendCount = 0;
  var interestCount = 0;

  final byKey = <String, ({
    String name,
    int? holdingId,
    double div,
    double intr,
    int count,
  })>{};

  final missingCurrencies = <String>{};

  double? toCnyOrNull(double amount, String currency) {
    final ccy = currency.trim().toUpperCase();
    if (ccy.isEmpty || ccy == 'CNY') return amount;
    final rate = cnyRates[ccy];
    if (rate == null || !rate.isFinite || rate <= 0) {
      missingCurrencies.add(ccy);
      return null;
    }
    return amount * rate;
  }

  for (final t in transactions) {
    final day = Formats.date(t.occurredAt.toLocal());
    if (fromDate != null && day.compareTo(fromDate) < 0) continue;
    if (toDate != null && day.compareTo(toDate) > 0) continue;

    final type = TransactionType.fromStorage(t.type);
    final subjectId = t.holdingId ?? t.cashTargetId;
    final holding = subjectId != null ? holdingsById[subjectId] : null;
    final holdingType = holding != null
        ? AssetType.fromStorage(holding.assetType)
        : null;

    double addDiv = 0.0;
    double addIntr = 0.0;

    if (type == TransactionType.dividend) {
      if (!t.amount.isFinite || t.amount <= 0) continue;
      final converted = toCnyOrNull(t.amount, t.currency);
      if (converted == null) continue;
      addDiv = converted;
      dividendCny += addDiv;
      dividendCount++;
    } else if (type == TransactionType.calibration) {
      // Non-operating positive balance calibration (`costMoved == false`) on
      // non-liability holdings represents yield/interest accrual (e.g. 余额宝/
      // 朝朝宝/天天宝/存款结息). Note: `TransactionType.income` is deliberately
      // excluded because opening balances and principal deposits are recorded
      // as `income` with invested principal moved 1:1.
      if (t.costMoved || holdingType == AssetType.liability) continue;
      final delta = t.quantity ?? 0.0;
      if (!delta.isFinite || delta <= 0) continue;
      final converted = toCnyOrNull(delta, t.currency);
      if (converted == null) continue;
      addIntr = converted;
      interestCny += addIntr;
      interestCount++;
    } else {
      continue;
    }

    final key = holding != null
        ? 'name:${holding.name}'
        : 'acct:${t.accountId}';
    final label = holding?.name ?? '账户收益';
    final prev = byKey[key];
    byKey[key] = (
      name: label,
      holdingId: prev?.holdingId ?? holding?.id,
      div: (prev?.div ?? 0.0) + addDiv,
      intr: (prev?.intr ?? 0.0) + addIntr,
      count: (prev?.count ?? 0) + 1,
    );
  }

  final sources = [
    for (final e in byKey.values)
      PassiveCashflowSource(
        name: e.name,
        holdingId: e.holdingId,
        dividendCny: e.div,
        interestCny: e.intr,
        count: e.count,
      ),
  ]..sort((a, b) => b.totalCny.compareTo(a.totalCny));

  return PassiveCashflowSummary(
    dividendCny: dividendCny,
    interestCny: interestCny,
    dividendCount: dividendCount,
    interestCount: interestCount,
    topSources: sources,
    missingCurrencies: missingCurrencies,
  );
}
