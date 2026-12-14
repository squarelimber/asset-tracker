import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../domain/daily_earnings.dart';
import '../../components/error_state.dart';
import '../../components/day_earnings_panel.dart';
import '../../components/heat_cell.dart';
import '../../components/secondary_page_back_button.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';

final earningsProvider = dailyEarningsProvider;

/// Embeddable monthly/yearly earnings calendar card for inline use on ReviewPage.
class EarningsCalendarCard extends ConsumerStatefulWidget {
  const EarningsCalendarCard({super.key, this.initialDate});

  final DateTime? initialDate;

  @override
  ConsumerState<EarningsCalendarCard> createState() =>
      _EarningsCalendarCardState();
}

class _EarningsCalendarCardState extends ConsumerState<EarningsCalendarCard> {
  final _calc = const DailyEarningsCalculator();
  late int _year;
  late int _month;
  _CalView _view = _CalView.month;
  DateTime? _selectedDate;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  @override
  void initState() {
    super.initState();
    final now = widget.initialDate ?? DateTime.now();
    _year = now.year;
    _month = now.month;
  }

  void _shift(int delta) {
    setState(() {
      _selectedDate = null;
      if (_view == _CalView.month) {
        _month += delta;
        if (_month < 1) {
          _month = 12;
          _year--;
        } else if (_month > 12) {
          _month = 1;
          _year++;
        }
      } else {
        _year += delta;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final earnings = ref.watch(earningsProvider);
    final hidden = ref.watch(hideAmountsProvider);
    ref.watch(historySyncProvider);

    return TerminalCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header row: title left, compact 月/年 pill switcher right
          Row(
            children: [
              Text(
                '收益日历',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: p.text1,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(T.rInput),
                  border: Border.all(color: p.borderSoft),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in [
                      (_CalView.month, '月'),
                      (_CalView.year, '年'),
                    ])
                      InkWell(
                        borderRadius: BorderRadius.circular(T.rInput - 2),
                        onTap: () => setState(() {
                          _view = entry.$1;
                          _selectedDate = null;
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _view == entry.$1
                                ? p.surface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(T.rInput - 2),
                            border: _view == entry.$1
                                ? Border.all(color: p.borderSoft)
                                : null,
                          ),
                          child: Text(
                            entry.$2,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: _view == entry.$1
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: _view == entry.$1 ? p.text1 : p.text3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: T.s2),
          earnings.when(
            skipLoadingOnReload: true,
            skipLoadingOnRefresh: true,
            loading: () => const SizedBox(
              height: 180,
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (_, _) => ErrorState(
              message: '收益日历加载失败，请重试',
              onRetry: () => ref.invalidate(earningsProvider),
            ),
            data: (list) {
              final byDate = {for (final e in list) e.date: e};
              final isYear = _view == _CalView.year;
              final monthSummary = _calc.monthOf(list, _year, _month);
              final yearSummary = isYear ? _calc.yearOf(list, _year) : null;
              final firstDay = DateTime(_year, _month, 1);
              final daysInMonth = DateTime(_year, _month + 1, 0).day;
              final leadingBlanks = firstDay.weekday - 1;
              final prefix =
                  '$_year-${_month.toString().padLeft(2, '0')}';
              final profits = list
                  .where((e) => e.date.startsWith(prefix))
                  .map((e) => e.profit)
                  .whereType<double>()
                  .where((profit) => profit != 0)
                  .toList();
              final minProfit =
                  profits.isEmpty ? 0.0 : profits.reduce(math.min);
              final maxProfit =
                  profits.isEmpty ? 0.0 : profits.reduce(math.max);

              final totalAmt = isYear ? yearSummary!.total : monthSummary.total;
              final totalRate = isYear ? yearSummary!.rate : monthSummary.rate;
              final unallocated = isYear
                  ? yearSummary!.hasUnallocatedProfit
                  : monthSummary.hasUnallocatedProfit;
              final emptyPeriod = isYear
                  ? yearSummary!.months.isEmpty
                  : monthSummary.days == 0;
              final hasVal = !unallocated && !emptyPeriod && totalAmt != 0;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Inline summary + period nav strip
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: p.surface2.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(T.rInput),
                      border: Border.all(color: p.borderSoft),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isYear ? '$_year年累计收益' : '$_month月累计收益',
                                style: p.label(size: 11, color: p.text3),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  unallocated
                                      ? '待核对'
                                      : emptyPeriod
                                      ? '暂无快照'
                                      : hidden
                                      ? Formats.masked()
                                      : '${totalAmt >= 0 ? '+' : ''}${Formats.amount(totalAmt)}',
                                  style: p.mono(
                                    size: 18,
                                    weight: FontWeight.w700,
                                    color: unallocated
                                        ? p.warning
                                        : hasVal
                                        ? p.changeColor(totalAmt)
                                        : p.text3,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              isYear ? '年收益率' : '月收益率',
                              style: p.label(size: 11, color: p.text3),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              totalRate == null
                                  ? '--'
                                  : '${totalRate >= 0 ? '+' : ''}${Formats.pct(totalRate)}',
                              style: p.mono(
                                size: 15,
                                weight: FontWeight.w700,
                                color: totalRate == null
                                    ? p.text3
                                    : p.changeColor(totalRate),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: T.s2),
                  // Month / year navigation
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(-1),
                        icon: const Icon(Icons.chevron_left, size: 20),
                      ),
                      SizedBox(
                        width: 100,
                        child: Center(
                          child: Text(
                            isYear ? '$_year年' : '$_year年$_month月',
                            style: p.mono(
                              size: 13,
                              weight: FontWeight.w600,
                              color: p.text1,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _shift(1),
                        icon: const Icon(Icons.chevron_right, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: T.s1),
                  if (isYear)
                    _YearGrid(
                      year: _year,
                      earnings: list,
                      onTapMonth: (m) => setState(() {
                        _month = m;
                        _view = _CalView.month;
                        _selectedDate = null;
                      }),
                    )
                  else ...[
                    Row(
                      children: [
                        for (final w in _weekdays)
                          Expanded(
                            child: Center(
                              child: Text(
                                w,
                                style: p.label(size: 11, color: p.text3),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: T.s1),
                    _buildMonthTable(
                      leadingBlanks: leadingBlanks,
                      daysInMonth: daysInMonth,
                      byDate: byDate,
                      minProfit: minProfit,
                      maxProfit: maxProfit,
                    ),
                    if (_selectedDate != null) ...[
                      const SizedBox(height: T.s3),
                      DayEarningsPanel(date: _selectedDate!),
                    ] else ...[
                      const SizedBox(height: T.s2),
                      Text(
                        '点击日期格可查看当日标的盈亏明细',
                        style: p.label(size: 11, color: p.text3),
                      ),
                    ],
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildMonthTable({
    required int leadingBlanks,
    required int daysInMonth,
    required Map<String, DailyEarning> byDate,
    required double minProfit,
    required double maxProfit,
  }) {
    final rows = <TableRow>[];
    var day = 1;
    final cellCount = leadingBlanks + daysInMonth;
    final weekCount = (cellCount + 6) ~/ 7;
    for (var w = 0; w < weekCount; w++) {
      final cells = <Widget>[];
      for (var c = 0; c < 7; c++) {
        final index = w * 7 + c;
        if (index < leadingBlanks || day > daysInMonth) {
          cells.add(const SizedBox.shrink());
        } else {
          final date = DateTime(_year, _month, day);
          final dateStr = date.toIso8601String().substring(0, 10);
          final earning = byDate[dateStr];
          cells.add(
            _DayCell(
              day: day,
              earning: earning,
              date: date,
              minProfit: minProfit,
              maxProfit: maxProfit,
              selected:
                  _selectedDate != null &&
                  _selectedDate!.year == date.year &&
                  _selectedDate!.month == date.month &&
                  _selectedDate!.day == date.day,
              onTap: earning == null
                  ? null
                  : () => setState(() {
                      if (_selectedDate != null &&
                          _selectedDate!.year == date.year &&
                          _selectedDate!.month == date.month &&
                          _selectedDate!.day == date.day) {
                        _selectedDate = null;
                      } else {
                        _selectedDate = date;
                      }
                    }),
            ),
          );
          day++;
        }
      }
      rows.add(TableRow(children: cells));
    }
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: {for (var i = 0; i < 7; i++) i: const FlexColumnWidth()},
      children: rows,
    );
  }
}

class EarningsCalendarPage extends ConsumerStatefulWidget {
  const EarningsCalendarPage({super.key, this.initialDate, this.initialMonth});

  final DateTime? initialDate;
  final DateTime? initialMonth;

  @override
  ConsumerState<EarningsCalendarPage> createState() =>
      _EarningsCalendarPageState();
}

enum _CalView { month, year }

class _EarningsCalendarPageState extends ConsumerState<EarningsCalendarPage> {
  final _calc = const DailyEarningsCalculator();
  late int _year;
  late int _month;
  _CalView _view = _CalView.month;
  DateTime? _selectedDate;

  @override
  void initState() {
    super.initState();
    final now = widget.initialDate ?? widget.initialMonth ?? DateTime.now();
    _year = now.year;
    _month = now.month;
    _selectedDate = widget.initialDate == null ? null : DateUtils.dateOnly(now);
  }

  @override
  Widget build(BuildContext context) {
    final earnings = ref.watch(earningsProvider);
    ref.watch(historySyncProvider);
    return Scaffold(
      appBar: AppBar(
        leading: const SecondaryPageBackButton(),
        title: const Text('收益日历'),
      ),
      body: earnings.when(
        skipLoadingOnReload: true,
        skipLoadingOnRefresh: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: '收益日历加载失败，请重试',
          onRetry: () => ref.invalidate(earningsProvider),
        ),
        data: (list) => _CalendarBody(
          earnings: list,
          year: _year,
          month: _month,
          view: _view,
          calc: _calc,
          selectedDate: _selectedDate,
          onDayTap: (d) {
            setState(() {
              if (_selectedDate != null &&
                  _selectedDate!.year == d.year &&
                  _selectedDate!.month == d.month &&
                  _selectedDate!.day == d.day) {
                _selectedDate = null; // toggle off
              } else {
                _selectedDate = d;
              }
            });
          },
          onRefresh: () async {
            final result = await ref.refresh(historySyncProvider.future);
            if (context.mounted && result?.message != null) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(result!.message!)));
            }
          },
          onPrev: () => _shift(-1),
          onNext: () => _shift(1),
          onOpenMonth: (m) {
            setState(() {
              _month = m;
              _view = _CalView.month;
              _selectedDate = null;
            });
          },
          onViewChanged: (v) => setState(() => _view = v),
        ),
      ),
    );
  }

  void _shift(int delta) {
    setState(() {
      _selectedDate = null;
      if (_view == _CalView.month) {
        _month += delta;
        if (_month < 1) {
          _month = 12;
          _year--;
        } else if (_month > 12) {
          _month = 1;
          _year++;
        }
      } else {
        _year += delta;
      }
    });
  }
}

class _CalendarBody extends StatelessWidget {
  const _CalendarBody({
    required this.earnings,
    required this.year,
    required this.month,
    required this.view,
    required this.calc,
    required this.onRefresh,
    required this.onPrev,
    required this.onNext,
    required this.onOpenMonth,
    required this.onViewChanged,
    this.selectedDate,
    this.onDayTap,
  });

  final List<DailyEarning> earnings;
  final int year;
  final int month;
  final _CalView view;
  final DailyEarningsCalculator calc;
  final Future<void> Function() onRefresh;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final ValueChanged<int> onOpenMonth;
  final ValueChanged<_CalView> onViewChanged;

  /// Selected day (products are shown inline below the calendar).
  final DateTime? selectedDate;
  final ValueChanged<DateTime>? onDayTap;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  @override
  Widget build(BuildContext context) {
    final byDate = {for (final e in earnings) e.date: e};
    final monthSummary = calc.monthOf(earnings, year, month);
    final firstDay = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leadingBlanks = firstDay.weekday - 1;
    final isYearView = view == _CalView.year;
    final yearSummary = isYearView ? calc.yearOf(earnings, year) : null;
    final prefix = '$year-${month.toString().padLeft(2, '0')}';
    final profits = earnings
        .where((e) => e.date.startsWith(prefix))
        .map((e) => e.profit)
        .whereType<double>()
        .where((profit) => profit != 0)
        .toList();
    final minProfit = profits.isEmpty ? 0.0 : profits.reduce(math.min);
    final maxProfit = profits.isEmpty ? 0.0 : profits.reduce(math.max);

    return ResponsiveShell(
      child: RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(T.s3),
          children: [
            Center(
              child: SegmentedButton<_CalView>(
                segments: const [
                  ButtonSegment(value: _CalView.month, label: Text('月')),
                  ButtonSegment(value: _CalView.year, label: Text('年')),
                ],
                selected: {view},
                onSelectionChanged: (s) => onViewChanged(s.first),
              ),
            ),
            const SizedBox(height: T.s3),
            if (isYearView) ...[
              _YearSummary(year: yearSummary!),
              const SizedBox(height: T.s2),
              _navRow(context, '$year年'),
              const SizedBox(height: T.s2),
              _YearGrid(
                year: year,
                earnings: earnings,
                onTapMonth: onOpenMonth,
              ),
            ] else ...[
              _MonthSummary(month: monthSummary),
              const SizedBox(height: T.s2),
              _navRow(context, '$year年$month月'),
              const SizedBox(height: T.s2),
              Row(
                children: [
                  for (final w in _weekdays)
                    Expanded(
                      child: Center(child: Text(w, style: context.palette.label())),
                    ),
                ],
              ),
              const SizedBox(height: T.s1),
              _buildGrid(
                context,
                leadingBlanks: leadingBlanks,
                daysInMonth: daysInMonth,
                byDate: byDate,
                minProfit: minProfit,
                maxProfit: maxProfit,
              ),
              if (selectedDate != null) ...[
                const SizedBox(height: T.s3),
                DayEarningsPanel(date: selectedDate!),
              ],
            ],
            const SizedBox(height: T.s3),
            Text('收益按连续每日快照计算。标记「缺」的日期可查看两次快照之间的区间收益。', style: context.palette.label()),
          ],
        ),
      ),
    );
  }

  Widget _navRow(BuildContext context, String label) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(onPressed: onPrev, icon: const Icon(Icons.chevron_left)),
        SizedBox(
          width: 96,
          child: Center(
            child: Text(
              label,
              style: context.palette.mono(size: 14, weight: FontWeight.w600),
            ),
          ),
        ),
        IconButton(onPressed: onNext, icon: const Icon(Icons.chevron_right)),
      ],
    );
  }

  Widget _buildGrid(
    BuildContext context, {
    required int leadingBlanks,
    required int daysInMonth,
    required Map<String, DailyEarning> byDate,
    required double minProfit,
    required double maxProfit,
  }) {
    final rows = <TableRow>[];
    var day = 1;
    final cellCount = leadingBlanks + daysInMonth;
    final weekCount = (cellCount + 6) ~/ 7;
    for (var w = 0; w < weekCount; w++) {
      final cells = <Widget>[];
      for (var c = 0; c < 7; c++) {
        final index = w * 7 + c;
        if (index < leadingBlanks || day > daysInMonth) {
          cells.add(const SizedBox.shrink());
        } else {
          final date = DateTime(year, month, day);
          final dateStr = date.toIso8601String().substring(0, 10);
          final earning = byDate[dateStr];
          cells.add(
            _DayCell(
              day: day,
              earning: earning,
              date: date,
              minProfit: minProfit,
              maxProfit: maxProfit,
              selected:
                  selectedDate != null &&
                  selectedDate!.year == date.year &&
                  selectedDate!.month == date.month &&
                  selectedDate!.day == date.day,
              onTap: earning == null ? null : () => onDayTap?.call(date),
            ),
          );
          day++;
        }
      }
      rows.add(TableRow(children: cells));
    }
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: {for (var i = 0; i < 7; i++) i: const FlexColumnWidth()},
      children: rows,
    );
  }
}

class _DayCell extends ConsumerWidget {
  const _DayCell({
    required this.day,
    required this.earning,
    required this.date,
    required this.minProfit,
    required this.maxProfit,
    this.selected = false,
    this.onTap,
  });

  final int day;
  final DailyEarning? earning;
  final DateTime date;
  final double minProfit;
  final double maxProfit;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideAmountsProvider);
    final isToday = _isToday(date);
    final profit = earning?.profit;
    final hasEarning = profit != null && profit != 0;
    return HeatCell(
      value: profit ?? 0,
      min: minProfit,
      max: maxProfit,
      height: 44,
      onTap: onTap,
      borderColor: selected ? context.palette.accent : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$day',
            style: context.palette.mono(
              size: 11,
              weight: isToday ? FontWeight.w700 : FontWeight.w400,
              color: hasEarning ? context.palette.text1 : (isToday ? context.palette.accent : context.palette.text2),
            ),
          ),
          const SizedBox(height: T.s1),
          Text(
            earning == null
                ? ''
                : profit == null
                ? '缺'
                : hidden
                ? Formats.masked()
                : hasEarning
                ? '${profit >= 0 ? '+' : ''}${Formats.amountCompact(profit)}'
                : '0',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.palette.mono(
              size: 10,
              color: hasEarning ? context.palette.text1 : context.palette.text3,
            ),
          ),
        ],
      ),
    );
  }

  static bool _isToday(DateTime d) {
    final now = DateTime.now();
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }
}

class _MonthSummary extends ConsumerWidget {
  const _MonthSummary({required this.month});

  final MonthlyEarnings month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideAmountsProvider);
    final rate = month.rate;
    final hasEarning = month.total != 0;
    return TerminalCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('本月收益', style: context.palette.label()),
                const SizedBox(height: T.s1),
                Text(
                  month.hasUnallocatedProfit
                      ? '待核对'
                      : month.days == 0
                      ? '暂无快照'
                      : hidden
                      ? Formats.masked()
                      : '${month.total >= 0 ? '+' : ''}${Formats.amount(month.total)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.palette.mono(
                    size: 22,
                    weight: FontWeight.w700,
                    color: month.hasUnallocatedProfit
                        ? context.palette.warning
                        : hasEarning
                        ? context.palette.changeColor(month.total)
                        : context.palette.text3,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('月收益率', style: context.palette.label()),
              const SizedBox(height: T.s1),
              Text(
                rate == null ? '--' : Formats.pct(rate),
                style: context.palette.mono(
                  size: 18,
                  weight: FontWeight.w700,
                  color: rate == null ? context.palette.text3 : context.palette.changeColor(rate),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _YearSummary extends ConsumerWidget {
  const _YearSummary({required this.year});

  final YearlyEarnings year;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideAmountsProvider);
    final rate = year.rate;
    final hasEarning = year.total != 0;
    return TerminalCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('本年收益', style: context.palette.label()),
                const SizedBox(height: T.s1),
                Text(
                  year.hasUnallocatedProfit
                      ? '待核对'
                      : year.months.isEmpty
                      ? '暂无快照'
                      : hidden
                      ? Formats.masked()
                      : '${year.total >= 0 ? '+' : ''}${Formats.amount(year.total)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.palette.mono(
                    size: 22,
                    weight: FontWeight.w700,
                    color: year.hasUnallocatedProfit
                        ? context.palette.warning
                        : hasEarning
                        ? context.palette.changeColor(year.total)
                        : context.palette.text3,
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('年收益率', style: context.palette.label()),
              const SizedBox(height: T.s1),
              Text(
                rate == null ? '--' : Formats.pct(rate),
                style: context.palette.mono(
                  size: 18,
                  weight: FontWeight.w700,
                  color: rate == null ? context.palette.text3 : context.palette.changeColor(rate),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _YearGrid extends StatelessWidget {
  const _YearGrid({
    required this.year,
    required this.earnings,
    required this.onTapMonth,
  });

  final int year;
  final List<DailyEarning> earnings;
  final ValueChanged<int> onTapMonth;

  static const _monthNames = [
    '1月',
    '2月',
    '3月',
    '4月',
    '5月',
    '6月',
    '7月',
    '8月',
    '9月',
    '10月',
    '11月',
    '12月',
  ];

  @override
  Widget build(BuildContext context) {
    final calc = const DailyEarningsCalculator();
    final byMonth = {
      for (var m = 1; m <= 12; m++) m: calc.monthOf(earnings, year, m),
    };
    final maxAbs = byMonth.values
        .where((m) => !m.hasUnallocatedProfit)
        .fold(0.0, (max, month) => math.max(max, month.total.abs()));
    final rows = <TableRow>[];
    for (var r = 0; r < 4; r++) {
      final cells = <Widget>[];
      for (var c = 0; c < 3; c++) {
        final m = r * 3 + c + 1;
        final agg = byMonth[m]!;
        cells.add(
          _MonthTile(
            label: _monthNames[m - 1],
            month: agg,
            maxAbs: maxAbs,
            onTap: agg.days > 0 || agg.hasUnallocatedProfit
                ? () => onTapMonth(m)
                : null,
          ),
        );
      }
      rows.add(TableRow(children: cells));
    }
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: {for (var i = 0; i < 3; i++) i: const FlexColumnWidth()},
      children: rows,
    );
  }
}

class _MonthTile extends ConsumerWidget {
  const _MonthTile({
    required this.label,
    required this.month,
    required this.maxAbs,
    this.onTap,
  });

  final String label;
  final MonthlyEarnings month;
  final double maxAbs;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideAmountsProvider);
    final hasData = month.days > 0 && !month.hasUnallocatedProfit;
    final hasEarning = hasData && month.total != 0;
    final frac = !hasData || maxAbs == 0
        ? 0.0
        : (month.total.abs() / maxAbs).clamp(0.0, 1.0);
    final tile = TerminalCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.symmetric(horizontal: T.s2, vertical: T.s2),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.palette.label()),
          const SizedBox(height: T.s1),
          Text(
            month.hasUnallocatedProfit
                ? '待核对'
                : !hasData
                ? '--'
                : hidden
                ? Formats.masked()
                : hasEarning
                ? '${month.total >= 0 ? '+' : ''}${Formats.amountCompact(month.total)}'
                : '0',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.palette.mono(
              size: 12,
              weight: FontWeight.w600,
              color: hasEarning ? context.palette.changeColor(month.total) : context.palette.text3,
            ),
          ),
          const SizedBox(height: T.s2),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: T.s1,
              backgroundColor: context.palette.surface2,
              valueColor: AlwaysStoppedAnimation(
                hasEarning ? context.palette.changeColor(month.total) : context.palette.text3,
              ),
            ),
          ),
        ],
      ),
    );
    return tile;
  }
}
