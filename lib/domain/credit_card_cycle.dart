import '../core/enums.dart';
import '../data/database.dart';

/// Credit card monthly billing cycle (statement day + repayment day).
///
/// Stored inline inside [HoldingRow.note] using a clean, human-readable tag
/// (e.g. `账单日5号 · 还款日25号`) so it syncs across devices and round-trips
/// through JSON backups without requiring a database schema migration.
class CreditCardCycle {
  const CreditCardCycle({
    required this.statementDay,
    required this.repaymentDay,
  });

  /// Monthly billing / statement cut-off day (1–31).
  /// Swiping the day AFTER [statementDay] yields the longest interest-free window.
  final int statementDay;

  /// Monthly repayment due day (1–31).
  final int repaymentDay;

  static DateTime _clampDate(int year, int month, int day) {
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, day.clamp(1, lastDay));
  }

  /// Statement date that a purchase made on [today] will land on.
  /// Purchases on or before this month's statement cut-off fall on this
  /// statement; purchases strictly after roll into next month's statement.
  DateTime statementDateForPurchase(DateTime today) {
    final d = DateTime(today.year, today.month, today.day);
    final thisMonthStmt = _clampDate(d.year, d.month, statementDay);
    if (!d.isAfter(thisMonthStmt)) return thisMonthStmt;
    return _clampDate(d.year, d.month + 1, statementDay);
  }

  /// Repayment due date corresponding to [stmtDate]: the first occurrence of
  /// [repaymentDay] strictly after [stmtDate].
  DateTime dueDateForStatement(DateTime stmtDate) {
    final sameMonthDue = _clampDate(
      stmtDate.year,
      stmtDate.month,
      repaymentDay,
    );
    if (sameMonthDue.isAfter(stmtDate)) return sameMonthDue;
    return _clampDate(stmtDate.year, stmtDate.month + 1, repaymentDay);
  }

  /// Exact interest-free days if a purchase is made on [today], along with
  /// the resulting statement date and final repayment due date.
  ({int days, DateTime dueDate, DateTime statementDate}) interestFreeForToday(
    DateTime today,
  ) {
    final d = DateTime(today.year, today.month, today.day);
    final stmt = statementDateForPurchase(d);
    final due = dueDateForStatement(stmt);
    final days = DateTime.utc(due.year, due.month, due.day)
        .difference(DateTime.utc(d.year, d.month, d.day))
        .inDays;
    return (days: days, dueDate: due, statementDate: stmt);
  }

  /// Nearest upcoming repayment due date on or after [today].
  DateTime nextDueDate(DateTime today) =>
      nextMonthlyDueDate(today, repaymentDay)!;

  /// Days remaining until the nearest upcoming repayment due date (`0` = today).
  int daysUntilDue(DateTime today) {
    final d = DateTime(today.year, today.month, today.day);
    final due = nextDueDate(d);
    return DateTime.utc(due.year, due.month, due.day)
        .difference(DateTime.utc(d.year, d.month, d.day))
        .inDays;
  }

  String get tagText => '账单日$statementDay号 · 还款日$repaymentDay号';
}

/// Returns the nearest upcoming due date on or after [today] for a recurring
/// monthly [dayOfMonth].
DateTime? nextMonthlyDueDate(
  DateTime today,
  int dayOfMonth, {
  bool shortMonthLastDay = true,
}) {
  final base = DateTime(today.year, today.month, today.day);
  final clampedDay = dayOfMonth.clamp(1, 31);
  for (var offset = 0; offset <= 2; offset++) {
    final first = DateTime(base.year, base.month + offset, 1);
    final lastDay = DateTime(first.year, first.month + 1, 0).day;
    if (clampedDay > lastDay && !shortMonthLastDay) continue;
    final candidate = DateTime(
      first.year,
      first.month,
      clampedDay.clamp(1, lastDay),
    );
    if (!candidate.isBefore(base)) return candidate;
  }
  return null;
}

/// Returns whether [txns] already contains a repayment into [liabilityId] for
/// the billing cycle ending on [dueDate], so the overview todo reminder
/// automatically clears once the user records their payment.
bool hasRepaymentForDueCycle(
  Iterable<TransactionRow> txns, {
  required int liabilityId,
  required DateTime dueDate,
  int? statementDay,
}) {
  final dueLocal = dueDate.toLocal();
  final due = DateTime(dueLocal.year, dueLocal.month, dueLocal.day);
  final DateTime cycleStart;
  if (statementDay != null && statementDay >= 1 && statementDay <= 31) {
    final sameMonthLast = DateTime(due.year, due.month + 1, 0).day;
    final sameMonthStmt = DateTime(
      due.year,
      due.month,
      statementDay.clamp(1, sameMonthLast),
    );
    if (sameMonthStmt.isBefore(due)) {
      cycleStart = sameMonthStmt;
    } else {
      final prevLast = DateTime(due.year, due.month, 0).day;
      cycleStart = DateTime(
        due.year,
        due.month - 1,
        statementDay.clamp(1, prevLast),
      );
    }
  } else {
    cycleStart = DateTime(due.year, due.month, due.day - 10);
  }
  for (final t in txns) {
    // Ignore opening debt recorded with the liability as both endpoints.
    if (t.opensHolding == true || t.cashSourceId == liabilityId) continue;
    final isRepay =
        (t.type == TransactionType.transferOut.storageName &&
            t.cashTargetId == liabilityId) ||
        (t.type == TransactionType.transferIn.storageName &&
            (t.holdingId == liabilityId || t.cashTargetId == liabilityId));
    if (!isRepay) continue;
    final local = t.occurredAt.toLocal();
    final d = DateTime(local.year, local.month, local.day);
    if (d.isAfter(cycleStart) && !d.isAfter(due)) {
      return true;
    }
  }
  return false;
}

/// Parses a monthly statement day (1–31) from a credit card note or name.
int? parseStatementDay(String? text) {
  if (text == null || text.trim().isEmpty) return null;
  final patterns = [
    RegExp(r'(?:账单日|免息日|出账日)[：:\s每月]*([0-3]?\d)'),
    RegExp(r'每月\s*([0-3]?\d)\s*[日号]?\s*(?:账单|出账)'),
    RegExp(r'([0-3]?\d)\s*[日号]\s*(?:账单|出账)'),
  ];
  for (final re in patterns) {
    final m = re.firstMatch(text);
    if (m != null) {
      final day = int.tryParse(m.group(1)!);
      if (day != null && day >= 1 && day <= 31) return day;
    }
  }
  return null;
}

/// Parses a monthly repayment day (1–31) from a credit card / liability note
/// or name, e.g. "还款日15号", "每月18日还款", "25号还款".
int? parseRepaymentDay(String? text) {
  if (text == null || text.trim().isEmpty) return null;
  final patterns = [
    RegExp(r'还款日[：:\s每月]*([0-3]?\d)'),
    RegExp(r'每月\s*([0-3]?\d)\s*[日号]?\s*还款'),
    RegExp(r'([0-3]?\d)\s*[日号]\s*还款'),
  ];
  for (final re in patterns) {
    final m = re.firstMatch(text);
    if (m != null) {
      final day = int.tryParse(m.group(1)!);
      if (day != null && day >= 1 && day <= 31) return day;
    }
  }
  return null;
}

/// Parses a complete [CreditCardCycle] when both statement & repayment days
/// are present in [note] (or fallback [name]).
CreditCardCycle? parseCreditCardCycle(String? note, {String? name}) {
  final stmt = parseStatementDay(note) ?? parseStatementDay(name);
  final repay = parseRepaymentDay(note) ?? parseRepaymentDay(name);
  if (stmt == null || repay == null) return null;
  return CreditCardCycle(statementDay: stmt, repaymentDay: repay);
}

final _structuredCyclePrefix = RegExp(
  r'^(?:账单日|免息日|出账日)\d{1,2}[日号]?\s*[·,，/]\s*还款日\d{1,2}[日号]?(?:\s*\|\s*)?',
);

/// Removes the managed credit-card cycle prefix from [note] so the user's
/// custom note stays clean inside edit dialogs.
String stripCreditCardNote(String? note) {
  if (note == null || note.trim().isEmpty) return '';
  return note.trim().replaceFirst(_structuredCyclePrefix, '').trim();
}

/// Encodes [cycle] alongside an optional user [extraNote] cleanly into a
/// single [HoldingRow.note] string.
String formatCreditCardNote(CreditCardCycle cycle, {String? extraNote}) {
  final cleanExtra = stripCreditCardNote(extraNote);
  if (cleanExtra.isEmpty) return cycle.tagText;
  return '${cycle.tagText} | $cleanExtra';
}

/// Evaluated credit card recommendation entry for today.
class CreditCardRecommendation {
  const CreditCardRecommendation({
    required this.holding,
    required this.cycle,
    required this.interestFreeDays,
    required this.dueDate,
    required this.statementDate,
  });

  final HoldingRow holding;
  final CreditCardCycle cycle;
  final int interestFreeDays;
  final DateTime dueDate;
  final DateTime statementDate;
}

/// Ranks active credit card holdings with configured billing cycles by the
/// longest remaining interest-free period if swiped on [now].
List<CreditCardRecommendation> rankCreditCardsForToday(
  List<HoldingRow> holdings, {
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  final list = <CreditCardRecommendation>[];
  for (final h in holdings) {
    if (h.archived) continue;
    if (AssetType.fromStorage(h.assetType) != AssetType.liability) continue;
    final cycle = parseCreditCardCycle(h.note, name: h.name);
    if (cycle == null) continue;
    final window = cycle.interestFreeForToday(today);
    list.add(
      CreditCardRecommendation(
        holding: h,
        cycle: cycle,
        interestFreeDays: window.days,
        dueDate: window.dueDate,
        statementDate: window.statementDate,
      ),
    );
  }
  list.sort((a, b) => b.interestFreeDays.compareTo(a.interestFreeDays));
  return list;
}
