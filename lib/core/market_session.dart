/// Trading-session helpers derived from the local clock.
///
/// Lives in `core/` (not in the UI) because the session is not just a
/// label: a cached quote's `change` field describes a *session*, and
/// outside that session it must not be presented as today's change. See
/// [quoteChangeIsToday].
library;

import 'enums.dart';
import 'formats.dart';
import 'global_market_session.dart';

/// A-share trading session derived from the local clock.
///
/// Weekends and statutory A-share holidays resolve as [MarketSession.weekend]
/// (休市). Sources that keep quoting outside the A-share calendar — gold,
/// FX, crypto — are *not* gated by this: they price around the clock, so
/// their moves still show on holidays (see [quoteChangeIsToday]).
enum MarketSession {
  preOpen, open, lunch, closed, weekend;

  bool get showsIntradayTrend => this == open || this == lunch;
}

/// A-share statutory market closures that fall on weekdays, as calendar dates
/// (yyyy-MM-dd). Weekends are handled separately by [isWeekend]; note that a
/// 调休补班 weekend still finds the A-share market closed, so it must NOT be
/// added here (it is already excluded by the weekday test).
///
/// Based on the State Council's official holiday schedule — 2026: 元旦
/// 1/1-1/3, 春节 2/15-2/23, 清明 4/4-4/6, 劳动节 5/1-5/5, 端午 6/19-6/21,
/// 中秋 9/25-9/27, 国庆 10/1-10/7 (10/8 起照常开市). Extend per-year as
/// announced — and do NOT copy the previous year's arrangement: 2025 merged
/// 中秋 and 国庆 into 10/1-10/8, which is what wrongly marked 2026-10-08 as a
/// holiday here.
///
/// This set is the SINGLE source of truth for the static table; the trading
/// calendar service's offline fallback imports [isHoliday] instead of keeping
/// a second copy (the two copies had drifted apart).
const Set<String> _aShareHolidayDates = {
  // 2026
  '2026-01-01', '2026-01-02', // 元旦 (1/3 = Saturday)
  '2026-02-16', '2026-02-17', '2026-02-18', '2026-02-19',
  '2026-02-20', '2026-02-23', // 春节 (2/15 Sun, 2/21-2/22 weekend, 2/23 Mon)
  '2026-04-06', // 清明 (4/4 Sat, 4/5 Sun, 4/6 Mon)
  '2026-05-01', '2026-05-04', '2026-05-05', // 劳动节 (5/2-5/3 weekend)
  '2026-06-19', // 端午 (6/19 Fri, 6/20-6/21 weekend)
  '2026-09-25', // 中秋 (9/25 Fri, 9/26-9/27 weekend)
  '2026-10-01', '2026-10-02', '2026-10-05', '2026-10-06',
  '2026-10-07', // 国庆 (10/3-10/4 weekend); 10/8(周四) 起照常开市
};

/// Whether [day] falls on an A-share holiday (weekday holidays only).
bool isHoliday(DateTime day) => _aShareHolidayDates.contains(todayKey(day));

/// Live trading-day set loaded from the Eastmoney calendar service, keyed by
/// 'yyyy-MM-dd'. When non-null it overrides the static weekend + holiday
/// approximation for exact 调休 handling.
Set<String>? _liveTradingDays;

/// Date of the newest observed bar ('yyyy-MM-dd'). The index history can
/// omit the current trading day even after opening.
String? _liveCalendarCoverageEnd;

/// Installs the fetched A-share trading-day set (yyyy-MM-dd) so
/// [aShareSession] / [isTradingDay] use the authoritative calendar *within the
/// window it actually covers*. Pass null to clear (revert to the static
/// fallback).
void setLiveTradingDays(Set<String>? days) {
  _liveTradingDays = days;
  if (days == null || days.isEmpty) {
    _liveCalendarCoverageEnd = null;
    return;
  }
  _liveCalendarCoverageEnd = days.reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
}

/// Whether [day] is covered by the installed live calendar. Only then may the
/// set be used to answer "is this a trading day?".
bool _liveCalendarCovers(DateTime day) {
  final end = _liveCalendarCoverageEnd;
  if (end == null) return false;
  return todayKey(day).compareTo(end) <= 0;
}

/// Whether [day] is known NOT to be an A-share trading day.
///
/// Inside the fetched calendar's window the set is authoritative (it encodes
/// 调休 exactly). Outside it — or with no calendar at all — fall back to
/// weekday + statutory holidays. A date the calendar cannot see must never be
/// asserted as closed.
bool _isNonTradingDay(DateTime day) {
  final live = _liveTradingDays;
  if (live != null && _liveCalendarCovers(day)) {
    return !live.contains(todayKey(day));
  }
  return isWeekend(day) || isHoliday(day);
}

MarketSession aShareSession([DateTime? now]) {
  final n = now ?? DateTime.now();
  if (_isNonTradingDay(n)) return MarketSession.weekend;
  final t = n.hour * 60 + n.minute;
  if (t >= 9 * 60 + 30 && t < 11 * 60 + 30) return MarketSession.open;
  if (t >= 13 * 60 && t < 15 * 60) return MarketSession.open;
  if (t < 9 * 60 + 30) return MarketSession.preOpen;
  if (t < 13 * 60) return MarketSession.lunch;
  return MarketSession.closed;
}

/// Whether [day] is a weekend (Saturdays/Sundays, A-share always closed).
bool isWeekend(DateTime day) =>
    day.weekday == DateTime.saturday || day.weekday == DateTime.sunday;

/// Whether the A-share market trades on [day]. Uses the live fetched calendar
/// within its coverage window, otherwise weekday + static holidays.
bool isTradingDay(DateTime day) => !_isNonTradingDay(day);

/// Whether a cached quote's `change` / `changePct` describes [day] itself
/// for a holding priced by [source].
///
/// The quote is fetched from an exchange that only restates it while it is
/// trading, so outside the session the cached `change` still describes the
/// *previous* session. Presenting it as "today's" change double-counts that
/// session on the next day — the reason a weekend used to show a full
/// trading day's P&L in the holdings list.
///
/// Rules per source:
/// - [MarketSource.sina] / [MarketSource.eastmoney] (A-shares, ETFs, funds):
///   only while the A-share session is actually quoting today — before the
///   open the exchange still serves the previous session's close pair. A
///   statutory holiday (no session at all) resolves to 休市 the same way as
///   a weekend, so these moves are not credited to the holiday.
/// - [MarketSource.sge] / [MarketSource.forex] (gold, FX): quoted nearly
///   around the clock on business days, so only weekends are excluded —
///   holidays still move the price and the move counts as today's.
/// - [MarketSource.coingecko]: 24/7, always today's change.
/// - [MarketSource.manual]: no quote at all; there is nothing to attribute.
bool quoteChangeIsToday(
  DateTime day,
  MarketSource source, {
  MarketSession? session,
}) {
  switch (source) {
    case MarketSource.manual:
      return false;
    case MarketSource.coingecko:
      return true;
    case MarketSource.sge:
    case MarketSource.forex:
      return !isWeekend(day);
    case MarketSource.sina:
    case MarketSource.eastmoney:
      final s = session ?? aShareSession(day);
      return s != MarketSession.weekend && s != MarketSession.preOpen;
  }
}

/// Uses the session date when the source supplies it. A fetch made today can
/// still return yesterday's close or the last published fund NAV.
///
/// For HK/US equities routed through [MarketSource.sina], checks that
/// exchange's own local calendar and session instead of the A-share calendar
/// so China-only holidays (e.g. National Day) or US overnight sessions do not
/// zero out live HK/US daily moves and HK-only holidays do not double-count.
bool quoteObservationIsToday(
  DateTime now, {
  required DateTime fetchedAt,
  String? quoteDate,
  MarketSource? source,
  String? symbol,
  String? currency,
}) {
  if (source == MarketSource.sina) {
    final rawSym = (symbol ?? '').trim().toLowerCase();
    final colon = rawSym.lastIndexOf(':');
    final sym = colon >= 0 ? rawSym.substring(colon + 1) : rawSym;
    final curr = (currency ?? '').trim().toUpperCase();
    final isUs =
        sym.startsWith('us') || sym.startsWith('gb_') || curr == 'USD';
    final isHk = sym.startsWith('hk') || curr == 'HKD';
    if (isUs || isHk) {
      final utc = now.toUtc();
      final offset = isHk ? 8 : (isUsDaylightTime(utc) ? -4 : -5);
      final marketLocal = utc.add(Duration(hours: offset));
      final observedDay = quoteDate ??
          todayKey(fetchedAt.toUtc().add(Duration(hours: offset)));
      if (observedDay != todayKey(marketLocal)) return false;
      final session = quoteMarketSession(
        isHk ? QuoteMarket.hongKong : QuoteMarket.us,
        now,
      );
      if (session == QuoteMarketSession.open ||
          session == QuoteMarketSession.closed) {
        return true;
      }
      if (session != QuoteMarketSession.unknown) return false;
      if (marketLocal.weekday == DateTime.saturday ||
          marketLocal.weekday == DateTime.sunday) {
        return false;
      }
      final minutes = marketLocal.hour * 60 + marketLocal.minute;
      return minutes >= 9 * 60 + 30;
    }
  }
  final marketDay = quoteDate == null
      ? now
      : now.toUtc().add(const Duration(hours: 8));
  final observedDay = quoteDate ?? todayKey(fetchedAt.toLocal());
  return observedDay == todayKey(marketDay) &&
      (source == null || quoteChangeIsToday(marketDay, source));
}

bool _isGlobalEquityOpen(QuoteMarket market, DateTime now) {
  final session = quoteMarketSession(market, now);
  if (session == QuoteMarketSession.open) return true;
  if (session != QuoteMarketSession.unknown) return false;
  // Fallback for years outside the verified 2026 exchange holiday table.
  final utc = now.toUtc();
  final offset = market == QuoteMarket.hongKong
      ? 8
      : (isUsDaylightTime(utc) ? -4 : -5);
  final local = utc.add(Duration(hours: offset));
  if (local.weekday == DateTime.saturday || local.weekday == DateTime.sunday) {
    return false;
  }
  final minutes = local.hour * 60 + local.minute;
  if (market == QuoteMarket.hongKong) {
    return (minutes >= 9 * 60 + 30 && minutes < 12 * 60) ||
        (minutes >= 13 * 60 && minutes < 16 * 60);
  }
  return minutes >= 9 * 60 + 30 && minutes < 16 * 60;
}

/// Whether a single holding's market is actively quoting live ticks at [now].
///
/// Off-market mutual funds (`eastmoney`) publish official NAV once after close
/// and are excluded from high-frequency intraday live polling.
bool isHoldingMarketActive(
  DateTime now, {
  required MarketSource source,
  required String? symbol,
  required String currency,
}) {
  final cnTime = now.toUtc().add(const Duration(hours: 8));
  switch (source) {
    case MarketSource.manual:
    case MarketSource.eastmoney:
      return false;
    case MarketSource.coingecko:
      return true;
    case MarketSource.sge:
    case MarketSource.forex:
      return !isWeekend(cnTime);
    case MarketSource.sina:
      final sym = (symbol ?? '').trim().toLowerCase();
      final curr = currency.trim().toUpperCase();
      if (sym.startsWith('hk') || curr == 'HKD') {
        return _isGlobalEquityOpen(QuoteMarket.hongKong, now);
      }
      if (sym.startsWith('us') || sym.startsWith('gb_') || curr == 'USD') {
        return _isGlobalEquityOpen(QuoteMarket.us, now);
      }
      return aShareSession(cnTime) == MarketSession.open;
  }
}

/// Whether any non-zero holding belongs to a market currently trading at [now].
///
/// Covers A-shares/CN funds, HK stocks, US stocks, weekday gold/FX, and 24/7
/// crypto so staying on the Overview page keeps live quotes flowing across all
/// active markets without polling when everything is closed.
bool hasActiveMarketForHoldings(
  DateTime now,
  Iterable<({MarketSource source, String? symbol, String currency})> holdings,
) {
  final cnTime = now.toUtc().add(const Duration(hours: 8));
  if (aShareSession(cnTime) == MarketSession.open) {
    return true;
  }
  for (final h in holdings) {
    if (isHoldingMarketActive(
      now,
      source: h.source,
      symbol: h.symbol,
      currency: h.currency,
    )) {
      return true;
    }
  }
  return false;
}
