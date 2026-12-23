import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/market_session.dart';
import '../../../core/nav_history.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/closed_holding.dart';
import '../../../domain/credit_card_cycle.dart';
import '../../../domain/portfolio_calculator.dart';
import '../../../domain/portfolio_intraday.dart';
import '../../../domain/target_allocation.dart';
import '../../../services/market/market_service.dart';
import '../../components/overview_app_bar_actions.dart';
import '../../components/asset_overview_card.dart';
import '../../components/error_state.dart';
import '../../components/key_shortcuts.dart';
import '../../components/rotating_spotlight_card.dart';
import '../../components/section_header.dart';
import '../../components/session_chip.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../assets/balance_calibration_sheet.dart';
import '../assets/quick_record_sheet.dart';
import '../holdings/open_holding_details.dart';
import '../transaction_dialogs.dart';
import 'day_detail_sheet.dart';
import 'portfolio_intraday.dart';
import 'portfolio_intraday_card.dart';
import 'portfolio_widgets.dart';
import 'portfolio_welcome.dart';
import 'target_allocation_dialog.dart';

final summaryProvider = FutureProvider<PortfolioSummary>((ref) async {
  final dao = ref.watch(daoProvider);
  final holdings = await ref.watch(holdingsProvider.future);
  // Resolve quotes by source and holding, with a source-checked legacy fallback.
  final cacheKeys = holdingQuoteCacheKeys(holdings);
  final cache = await dao.getCachedPrices(cacheKeys);
  // Only quotes whose `change` genuinely describes today may enter the
  // prev-close map: outside the trading session (weekend, before the open)
  // an exchange still serves the previous session's close pair, and
  // counting it as today's move double-books that session.
  final now = DateTime.now();
  final prev = <int, double>{
    for (final h in holdings)
      if (cachedQuoteForHolding(cache, h) case final quote?)
        if (quote.prevClose != null && quoteObservationIsToday(
          now, fetchedAt: quote.fetchedAt, quoteDate: quote.quoteDate,
          source: MarketSource.fromStorage(h.marketSource),
          symbol: h.symbol ?? quote.symbol,
          currency: h.currency,
        ))
          h.id: quote.prevClose!,
  };
  // Convert non-CNY holdings into CNY using the shared FX rates.
  final cnyRates = await ref.watch(cnyRatesProvider.future);
  // Realized gains from sell transactions (watch transactionsProvider so
  // ledger migrations/corrections refresh realizedProfit immediately).
  final sells = (await ref.watch(transactionsProvider.future))
      .where((t) => t.type == TransactionType.sell.storageName)
      .toList();
  return const PortfolioCalculator().compute(
    holdings,
    prevPriceByHoldingId: prev,
    cnyRates: cnyRates,
    sellTransactions: sells,
  );
});

class PortfolioPage extends ConsumerStatefulWidget {
  const PortfolioPage({super.key, this.clock = DateTime.now});

  final DateTime Function() clock;

  @override
  ConsumerState<PortfolioPage> createState() => _PortfolioPageState();
}

class _PortfolioPageState extends ConsumerState<PortfolioPage> {
  final _refreshing = ValueNotifier<bool>(false);
  static const _liveRefreshInterval = Duration(seconds: 15);
  static const _intradayChartInterval = Duration(minutes: 1);
  late final Timer _sessionTimer;
  late final AppLifecycleListener _lifecycle;
  late MarketSession _session;
  late String _marketDay;
  late String _localDay;
  DateTime? _nextLiveRefresh;
  DateTime? _nextIntradayChartRefresh;
  String? _closingSampleDay;
  DateTime? _lastRefreshAt;
  String? _refreshIssue;

  @override
  void initState() {
    super.initState();
    final initialNow = widget.clock();
    final time = chinaMarketTime(initialNow);
    _session = aShareSession(time);
    _marketDay = todayKey(time);
    _localDay = todayKey(initialNow);
    _lifecycle = AppLifecycleListener(
      onResume: () => _updateMarketSession(resumed: true),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = widget.clock();
      _nextLiveRefresh = now.add(_liveRefreshInterval);
      _nextIntradayChartRefresh = now.add(_intradayChartInterval);
      unawaited(_refreshPrices(showSnack: false));
    });
    _sessionTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _updateMarketSession(),
    );
  }

  bool _hasActiveLiveMarket(DateTime now) {
    final holdings =
        ref.read(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final activeHoldings = [
      for (final h in holdings)
        if (!h.archived && h.quantity > 0)
          (
            source: MarketSource.fromStorage(h.marketSource),
            symbol: h.symbol,
            currency: h.currency,
          ),
    ];
    return hasActiveMarketForHoldings(now, activeHoldings);
  }

  void _updateMarketSession({bool resumed = false}) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    final now = widget.clock();
    final time = chinaMarketTime(now);
    final day = todayKey(time);
    final localDay = todayKey(now);
    final session = aShareSession(time);
    final dayRolledOver = day != _marketDay;
    final localDayRolledOver = localDay != _localDay;
    if (session != _session || dayRolledOver || localDayRolledOver) {
      setState(() {
        _session = session;
        _marketDay = day;
        _localDay = localDay;
      });
      _nextLiveRefresh = null;
      _nextIntradayChartRefresh = null;
      if (dayRolledOver || localDayRolledOver) {
        // Midnight rollover (in either local or China market time): clear
        // yesterday's cached todayEarningProvider and let gap-check / full
        // refresh write today's snapshot cleanly.
        ref.invalidate(todayEarningProvider);
        ref.invalidate(historySyncProvider);
      }
    }
    if (resumed) {
      _nextLiveRefresh = null;
      _nextIntradayChartRefresh = null;
    }

    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    if (resumed && session == MarketSession.lunch) {
      ref.invalidate(portfolioIntradayHistoryProvider(day));
    }
    final closing =
        session == MarketSession.closed &&
        time.hour == 15 &&
        time.minute < 5 &&
        _closingSampleDay != day;
    final hasActiveMarket =
        session == MarketSession.open || _hasActiveLiveMarket(now);
    if ((!hasActiveMarket && !closing) ||
        _refreshing.value ||
        (_nextLiveRefresh?.isAfter(now) ?? false)) {
      return;
    }

    _nextLiveRefresh = now.add(_liveRefreshInterval);
    if (closing ||
        (session == MarketSession.open &&
            !(_nextIntradayChartRefresh?.isAfter(now) ?? false))) {
      _nextIntradayChartRefresh = now.add(_intradayChartInterval);
      ref.invalidate(portfolioIntradayHistoryProvider(day));
    }
    // At 15:00-15:05 closing rollover, A-share session has already flipped to
    // MarketSession.closed so intradayOnly (refreshLive) would skip every
    // A-share/ETF and skip ensureTodaySnapshot(force: true). Run a full
    // refresh once at close so closing prices and today's snapshot settle.
    unawaited(
      _refreshPrices(
        showSnack: false,
        intradayOnly: !dayRolledOver && !localDayRolledOver && !closing,
      ),
    );
  }

  @override
  void dispose() {
    _sessionTimer.cancel();
    _lifecycle.dispose();
    _refreshing.dispose();
    super.dispose();
  }

  Future<void> _refreshPrices({
    bool showSnack = true,
    bool intradayOnly = false,
  }) async {
    if (_refreshing.value) return;
    _refreshing.value = true;
    if (showSnack) {
      ref.invalidate(
        portfolioIntradayHistoryProvider(
          todayKey(chinaMarketTime(widget.clock())),
        ),
      );
    }
    MarketRefreshResult? result;
    try {
      final market = ref.read(marketServiceProvider);
      result = intradayOnly
          ? await market.refreshLive(now: widget.clock())
          : await market.refreshAll();
      if (!mounted) return;
      // Overview refresh updates today's quotes and today's snapshot only
      // (using HoldingReplay cost basis via SnapshotService). Historical
      // multi-day rebuilds are decoupled: cold-start silently fills missing
      // yesterday gaps, and full rebuilds are user-triggered from Settings
      // or the Review banner.
      if (!intradayOnly) {
        await ref.read(snapshotServiceProvider).ensureTodaySnapshot(force: true);
      }
      // FX rates may have changed with the refresh.
      ref.invalidate(cnyRatesProvider);
      // Prices are fresh: re-evaluate alert rules and notify for anything
      // newly fired (no-op when disabled or nothing changed today).
      if (!intradayOnly) {
        unawaited(ref.read(alertNotificationServiceProvider).checkAndNotify());
      }
      final time = chinaMarketTime(result.fetchedAt);
      final session = aShareSession(time);
      final closing =
          session == MarketSession.closed && time.hour == 15 && time.minute < 5;
      if (closing && result.failed == 0 && result.updated == 0) {
        _closingSampleDay = todayKey(time);
      }
      if (result.updated > 0 &&
          (session == MarketSession.open ||
              (session == MarketSession.lunch &&
                  time.hour == 11 &&
                  time.minute == 30) ||
              closing)) {
        try {
          await recordPortfolioSample(
            ref.read(daoProvider),
            ref.read(marketServiceProvider),
            result.fetchedAt,
          );
          if (closing) _closingSampleDay = todayKey(time);
        } catch (error, stack) {
          debugPrint('Intraday sample failed: $error\n$stack');
        }
      }
    } catch (_) {
      result = null;
    } finally {
      if (mounted) _refreshing.value = false;
    }
    if (!mounted) return;
    final String message;
    if (result == null || (result.updated == 0 && result.failed > 0)) {
      message = '行情刷新失败，请稍后重试';
      setState(() => _refreshIssue = '行情刷新失败');
    } else if (result.updated == 0) {
      message = '暂无可更新行情';
      setState(() => _refreshIssue = message);
    } else {
      final failed = result.failed;
      final fetchedAt = result.fetchedAt;
      message = failed == 0
          ? '行情已更新 (${result.updated} 项)'
          : '更新 ${result.updated} 项，失败 $failed 项';
      setState(() {
        _lastRefreshAt = fetchedAt;
        _refreshIssue = failed == 0 ? null : '$failed 项未更新';
      });
    }
    if (showSnack) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = ref.watch(summaryProvider);
    final holdings = ref.watch(holdingsProvider);
    // Silently fills multi-day snapshot gaps on cold start without touching
    // manual pull-to-refresh or running full historical rebuilds.
    ref.watch(historySyncProvider);
    return KeyShortcuts(
      onKeyDown: (key) {
        if (key == LogicalKeyboardKey.keyR) _refreshPrices(showSnack: true);
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('总览'),
          actions: const [OverviewAppBarActions()],
        ),
        body: holdings.when(
          data: (list) {
            if (list.isEmpty) {
              return PortfolioWelcome(
                hasAccounts:
                    ref.watch(accountsProvider).valueOrNull?.isNotEmpty ??
                    false,
              );
            }
            // 保留上一次成功的汇总值：行情/汇率后台刷新会 invalidate
            // summaryProvider 使其短暂进入 loading —— 此时若用 when 的
            // loading 分支会把整个 ListView（含净值趋势图）卸载，图表内部
            // 的视图/区间/指数选择全部重置，表现成"总览页重新加载、跳回
            // 总览"。用 valueOrNull 在重算期间继续渲染旧数据，只在真正
            // 首次加载（无旧值）时显示全屏 loading。
            final s = summary.valueOrNull;
            if (s == null) {
              return summary.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => ErrorState(
                  message: '总览计算失败，请重试',
                  onRetry: () => ref.invalidate(summaryProvider),
                ),
                data: (v) => _buildBody(v),
              );
            }
            return Stack(
              children: [
                _buildBody(s),
                if (summary.isLoading)
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ErrorState(
            message: '持仓数据加载失败，请重试',
            onRetry: () => ref.invalidate(holdingsProvider),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(PortfolioSummary s) {
    final context = this.context;
    return RefreshIndicator(
      onRefresh: () => _refreshPrices(showSnack: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.all(Responsive.isPhone(context) ? T.s3 : T.s5),
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: _refreshing,
            builder: (context, refreshing, _) => Wrap(
              spacing: T.s2,
              runSpacing: T.s1,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SessionChip(session: _session),
                if (refreshing)
                  Text('正在刷新行情…', style: context.palette.label())
                else ...[
                  if (_lastRefreshAt case final time?)
                    Text(
                      '行情更新于 ${_formatLiveTime(time)}',
                      style: context.palette.label(color: context.palette.text3),
                    ),
                  if (_refreshIssue case final issue?)
                    Text(issue, style: context.palette.label()),
                ],
              ],
            ),
          ),
          const SizedBox(height: T.s2),
          if (s.missingCurrencies.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _showPendingConversions(s.missingCurrencies),
                icon: Icon(Icons.info_outline, size: 16, color: context.palette.warning),
                label: Text(
                  '部分资产待折算 · ${(s.missingCurrencies.toList()..sort()).join('、')}',
                  style: context.palette.label(color: context.palette.warning),
                ),
              ),
            ),
          // Hero row: bank-card-proportioned AssetOverviewCard paired with
          // intraday chart on wide desktop, stacked cleanly on phone.
          LayoutBuilder(
            builder: (context, constraints) {
              final showIntraday = _session.showsIntradayTrend;
              if (constraints.maxWidth < 960) {
                return Column(
                  children: [
                    _KpiRow(summary: s),
                    if (showIntraday) ...[
                      const SizedBox(height: T.s3),
                      PortfolioIntradayCard(day: _marketDay, session: _session),
                    ],
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 396, child: _KpiRow(summary: s)),
                  if (showIntraday) ...[
                    const SizedBox(width: T.s3),
                    Expanded(
                      child: PortfolioIntradayCard(
                        day: _marketDay,
                        session: _session,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: T.s3),
          // 轮动焦点卡：开市展示今日最佳/最差/本月最佳，休市自动补位累计最赚/最大仓位。
          const RotatingSpotlightCard(),
          const SizedBox(height: T.s3),
          // 待办事项 + 原版圆环资产配置（长期净值趋势图已移至「复盘」页）
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 960) {
                return Column(
                  children: [
                    _PortfolioTodoCard(summary: s),
                    const SizedBox(height: T.s3),
                    AllocationCard(summary: s),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 2, child: _PortfolioTodoCard(summary: s)),
                  const SizedBox(width: T.s3),
                  Expanded(flex: 3, child: AllocationCard(summary: s)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showPendingConversions(Set<String> currencies) async {
    final holdings =
        ref.read(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final rates =
        ref.read(cnyRatesProvider).valueOrNull ?? const <String, double>{};
    final hide = ref.read(hideAmountsProvider);
    final pending = holdings
        .where(
          (row) =>
              row.quantity != 0 &&
              currencies.contains(row.currency.toUpperCase()) &&
              valueRateOfOrNull(row, rates) == null,
        )
        .toList();
    final unlisted =
        currencies
            .difference(
              pending.map((row) => row.currency.toUpperCase()).toSet(),
            )
            .toList()
          ..sort();
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .75,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
            children: [
              Text(
                '待折算资产',
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
              const SizedBox(height: T.s2),
              const Text('人民币汇总仅包含已有汇率的金额。'),
              for (final row in pending)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(row.name),
                  subtitle: Text('缺少 ${row.currency} 汇率'),
                  trailing: Text(
                    hide
                        ? Formats.masked()
                        : Formats.money(
                            AssetType.fromStorage(row.assetType)
                                        .isAmountBased ||
                                    AssetType.fromStorage(row.assetType) ==
                                        AssetType.liability
                                ? row.quantity
                                : row.quantity * row.latestPrice,
                            row.currency,
                          ),
                  ),
                  onTap: () => Navigator.pop(sheetContext, row.id),
                ),
              if (unlisted.isNotEmpty)
                Text('${unlisted.join('、')} 的历史收益或成本也有待折算。'),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      await openHoldingDetails(context, selected);
    }
  }
  static String _formatLiveTime(DateTime t) {
    final local = t.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }
}

class _KpiRow extends ConsumerWidget {
  const _KpiRow({required this.summary});

  final PortfolioSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideAmountsProvider);
    final todayEarning = ref.watch(liveTodayEarningProvider);
    return AssetOverviewCard(
      totalAssets: summary.totalAssets,
      totalLiabilities: summary.totalLiabilities,
      netWorth: summary.netWorth,
      todayProfit: todayEarning?.profit,
      todayPct: todayEarning?.pct,
      todayLabel: '今日收益',
      todaySource: todayEarning == null
          ? '缺少可比较的快照'
          : todayEarning.live
          ? '更新于 ${_PortfolioPageState._formatLiveTime(todayEarning.updatedAt)}'
          : '更新于 ${Formats.dateTime(todayEarning.updatedAt.toLocal())}',
      onOpenEarnings: () => context.push(
        '/earnings-calendar?date=${Formats.date(DateTime.now())}',
      ),
      onOpenTodayDetail: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) {
          final now = DateTime.now();
          return DayDetailSheet(
            date: now,
            intradayKey: todayKey(chinaMarketTime(now)),
          );
        },
      ),
      hidden: hidden,
      onToggleHidden: () {
        final now = ref.read(hideAmountsProvider);
        ref.read(hideAmountsProvider.notifier).state = !now;
      },
    );
  }
}

bool _isRepaymentLabel(String label) {
  const keywords = ['还款', '信用卡', '花呗', '白条', '房贷', '车贷', '借呗', '分期'];
  return keywords.any(label.contains);
}

void _showCreditCardCompareSheet(
  BuildContext context,
  List<CreditCardRecommendation> ranked, {
  required bool hidden,
}) {
  final palette = context.palette;
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(T.s4, 0, T.s4, T.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '今日免息期排行',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.text1,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '按今日刷卡可享免息天数从长到短排序',
            style: palette.label(size: 11, color: palette.text3),
          ),
          const SizedBox(height: T.s3),
          for (var i = 0; i < ranked.length; i++) ...[
            if (i > 0) Divider(height: 1, color: palette.borderSoft),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                ranked[i].holding.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: palette.text1,
                                ),
                              ),
                            ),
                            if (i == 0) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(T.rInput),
                                ),
                                child: Text(
                                  '今日最划算',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '账单日${ranked[i].cycle.statementDay}号 · 还款日${ranked[i].cycle.repaymentDay}号 · ${ranked[i].dueDate.month}月${ranked[i].dueDate.day}日还',
                          style: palette.mono(size: 11, color: palette.text3),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: T.s2),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '${ranked[i].interestFreeDays} 天免息',
                        style: palette.mono(
                          size: 13,
                          weight: FontWeight.w700,
                          color: i == 0 ? palette.accent : palette.text1,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '待还 ${hidden ? Formats.masked() : Formats.amountCompact(ranked[i].holding.quantity)}',
                        style: palette.mono(size: 11, color: palette.text3),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

/// Lightweight overview action reminders (repayment due dates, calibration
/// cadence & target allocation drift).
class _PortfolioTodoCard extends ConsumerWidget {
  const _PortfolioTodoCard({required this.summary});

  final PortfolioSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.palette;
    final hidden = ref.watch(hideAmountsProvider);
    final holdings =
        ref.watch(holdingsProvider).valueOrNull ?? const <HoldingRow>[];
    final txns =
        ref.watch(transactionsProvider).valueOrNull ?? const <TransactionRow>[];
    final rules =
        ref.watch(alertRulesProvider).valueOrNull ?? const <AlertRuleRow>[];
    final plan =
        ref.watch(targetAllocationProvider).valueOrNull ??
        const <AssetCategory, double>{};

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final todos =
        <({String text, String cta, bool warn, VoidCallback onTap})>[];

    // 1. Upcoming credit card & recurring cashflow due dates (soonest first).
    final upcoming =
        <
          ({
            int daysUntil,
            String text,
            String cta,
            bool warn,
            VoidCallback onTap,
          })
        >[];
    final coveredLiabilityIds = <int>{};

    for (final rule in rules) {
      if (!rule.enabled ||
          AlertRuleType.fromStorage(rule.type) != AlertRuleType.cashflow) {
        continue;
      }
      Map<String, dynamic> params;
      try {
        final decoded = jsonDecode(rule.params);
        params = decoded is Map<String, dynamic> ? decoded : const {};
      } catch (_) {
        continue;
      }
      final day = ((params['dayOfMonth'] as num?)?.toInt() ?? 1).clamp(1, 31);
      final rawLabel = (params['label'] ?? '').toString().trim();
      final label = rawLabel.isNotEmpty ? rawLabel : rule.name;
      final advance = ((params['advanceDays'] as num?)?.toInt() ?? 0).clamp(
        0,
        30,
      );
      final window = advance > 0 ? advance : 5;
      final shortMonth = params['shortMonthLastDay'] == true;
      final due = nextMonthlyDueDate(today, day, shortMonthLastDay: shortMonth);
      if (due == null) continue;
      final daysUntil = DateTime.utc(
        due.year,
        due.month,
        due.day,
      ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
      if (daysUntil < 0 || daysUntil > window) continue;
      final isRepay = _isRepaymentLabel(label);
      final activeLiabilities = holdings
          .where(
            (h) =>
                !h.archived &&
                AssetType.fromStorage(h.assetType) == AssetType.liability,
          )
          .toList();
      final matchedLiability = activeLiabilities
          .where((h) => label.contains(h.name) || h.name.contains(label))
          .firstOrNull ??
          (activeLiabilities.length == 1 ? activeLiabilities.first : null);
      if (isRepay && matchedLiability != null) {
        coveredLiabilityIds.add(matchedLiability.id);
        final stmtDay =
            parseStatementDay(matchedLiability.note) ??
            parseStatementDay(matchedLiability.name);
        if (hasRepaymentForDueCycle(
          txns,
          liabilityId: matchedLiability.id,
          dueDate: due,
          statementDay: stmtDay,
        )) {
          continue;
        }
      }
      upcoming.add((
        daysUntil: daysUntil,
        text: daysUntil == 0
            ? '今天是「$label」日（${due.month}月${due.day}日）'
            : '「$label」还有 $daysUntil 天到期（${due.month}月${due.day}日）',
        cta: isRepay ? '去还款' : '去查看',
        warn: daysUntil <= 2,
        onTap: isRepay
            ? () {
                if (matchedLiability != null) {
                  showAccountTransactionDialog(
                    context,
                    ref,
                    matchedLiability.accountId,
                    initialTargetId: matchedLiability.id,
                  );
                } else if (holdings.isNotEmpty) {
                  showAccountTransactionDialog(
                    context,
                    ref,
                    holdings.first.accountId,
                    allowAnySource: true,
                  );
                } else {
                  showQuickRecordSheet(context, ref);
                }
              }
            : () => context.push('/alerts'),
      ));
    }

    for (final h in holdings) {
      if (h.archived || coveredLiabilityIds.contains(h.id)) continue;
      if (AssetType.fromStorage(h.assetType) != AssetType.liability) continue;
      final day = parseRepaymentDay(h.note) ?? parseRepaymentDay(h.name);
      if (day == null) continue;
      final due = nextMonthlyDueDate(today, day);
      if (due == null) continue;
      final daysUntil = DateTime.utc(
        due.year,
        due.month,
        due.day,
      ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
      if (daysUntil < 0 || daysUntil > 5) continue;
      final stmtDay = parseStatementDay(h.note) ?? parseStatementDay(h.name);
      if (hasRepaymentForDueCycle(
        txns,
        liabilityId: h.id,
        dueDate: due,
        statementDay: stmtDay,
      )) {
        continue;
      }
      upcoming.add((
        daysUntil: daysUntil,
        text: daysUntil == 0
            ? '今天「${h.name}」还款日（${due.month}月${due.day}日）'
            : '「${h.name}」还有 $daysUntil 天还款（${due.month}月${due.day}日）',
        cta: '去还款',
        warn: daysUntil <= 2,
        onTap: () => showAccountTransactionDialog(
          context,
          ref,
          h.accountId,
          initialTargetId: h.id,
        ),
      ));
    }

    upcoming.sort((a, b) => a.daysUntil.compareTo(b.daysUntil));
    for (final u in upcoming) {
      todos.add((text: u.text, cta: u.cta, warn: u.warn, onTap: u.onTap));
    }

    // 2. Balance calibration cadence reminder.
    final hasCalibratable = holdings.any((h) {
      if (h.archived) return false;
      final t = AssetType.fromStorage(h.assetType);
      return t.isAmountBased || t == AssetType.liability;
    });
    final lastCalibration = txns
        .where((t) => t.type == TransactionType.calibration.storageName)
        .map((t) => t.occurredAt)
        .fold<DateTime?>(
          null,
          (latest, d) => latest == null || d.isAfter(latest) ? d : latest,
        );
    final daysSinceCalibration = lastCalibration == null
        ? null
        : now.difference(lastCalibration).inDays;
    final needsCalibration =
        hasCalibratable &&
        (daysSinceCalibration == null || daysSinceCalibration >= 7);

    if (needsCalibration) {
      todos.add((
        text: daysSinceCalibration == null
            ? '现金/理财/信用卡尚未进行过余额校准'
            : '日常账户已 $daysSinceCalibration 天未校准余额',
        cta: '去对账',
        warn: true,
        onTap: () => showBalanceCalibrationSheet(context),
      ));
    }

    // 2b. Manual-NAV holding update cadence reminder (>= 7 days since last NAV).
    final manualNavHoldings = holdings
        .where((h) => !h.archived && !isHoldingClosed(h) && hasManualNav(h))
        .toList();
    if (manualNavHoldings.isNotEmpty) {
      var staleCount = 0;
      int? maxStaleDays;
      for (final h in manualNavHoldings) {
        final hist = decodeNavHistory(h.manualNavHistory);
        if (hist.isEmpty) {
          staleCount++;
          continue;
        }
        final latestKey = hist.keys.reduce(
          (a, b) => a.compareTo(b) >= 0 ? a : b,
        );
        final latestDate = DateTime.tryParse(latestKey);
        if (latestDate == null) {
          staleCount++;
          continue;
        }
        final ageDays = today.difference(DateUtils.dateOnly(latestDate)).inDays;
        if (ageDays >= 7) {
          staleCount++;
          if (maxStaleDays == null || ageDays > maxStaleDays) {
            maxStaleDays = ageDays;
          }
        }
      }
      if (staleCount > 0) {
        todos.add((
          text: maxStaleDays == null
              ? '$staleCount 只净值产品尚未记录最新净值'
              : '$staleCount 只净值产品已 $maxStaleDays 天未更新净值',
          cta: '去更新',
          warn: true,
          onTap: () => showBalanceCalibrationSheet(context, initialTab: 1),
        ));
      }
    }

    // 3. Target allocation drift (shared 0–100 unit formula; opens editor directly).
    final worstDev = maxAllocationDeviation(
      categoryValues: {
        for (final b in summary.categoryBreakdown) b.category: b.marketValue,
      },
      totalAssets: summary.totalAssets,
      plan: plan,
    );
    if (worstDev != null && worstDev.devPp.abs() >= 5) {
      todos.add((
        text:
            '${worstDev.category.label}占比偏离目标 ${worstDev.devPp > 0 ? '+' : ''}${worstDev.devPp} pp',
        cta: '调目标占比',
        warn: false,
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => TargetAllocationDialog(summary: summary),
        ),
      ));
    }

    // 4. Optimal interest-free credit card suggestion for today.
    final rankedCards = rankCreditCardsForToday(holdings, now: today);
    if (rankedCards.isNotEmpty) {
      final best = rankedCards.first;
      todos.add((
        text:
            '今日推荐刷「${best.holding.name}」· 享 ${best.interestFreeDays} 天免息（${best.dueDate.month}月${best.dueDate.day}日还）',
        cta: rankedCards.length > 1 ? '对比' : '详情',
        warn: false,
        onTap: () => _showCreditCardCompareSheet(
          context,
          rankedCards,
          hidden: hidden,
        ),
      ));
    }

    if (todos.isEmpty) {
      return TerminalCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_outline, size: 16, color: palette.down),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '账本状态良好，暂无待处理事项',
                    style: palette.label(size: 12, color: palette.text2),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              runSpacing: 2,
              children: [
                if (hasCalibratable)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => showBalanceCalibrationSheet(context),
                    child: const Text('余额校准'),
                  ),
                if (manualNavHoldings.isNotEmpty)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () =>
                        showBalanceCalibrationSheet(context, initialTab: 1),
                    child: const Text('更新净值'),
                  ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => context.push('/alerts'),
                  child: const Text('提醒'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return TerminalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: SectionHeader(label: '待办事项 (${todos.length})')),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                onPressed: () => context.push('/alerts'),
                child: Text(
                  '管理提醒 ›',
                  style: palette.label(size: 11, color: palette.text3),
                ),
              ),
            ],
          ),
          const SizedBox(height: T.s2),
          for (var i = 0; i < todos.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: palette.bg,
                borderRadius: BorderRadius.circular(T.rInput),
                border: Border.all(color: palette.borderSoft),
              ),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 18,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: todos[i].warn ? palette.warning : palette.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      todos[i].text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: palette.text1),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: todos[i].onTap,
                    child: Text('${todos[i].cta} ›'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
