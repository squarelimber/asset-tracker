import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/closed_holding.dart';
import '../../../domain/holding_kline.dart';
import '../../../domain/holding_trade_cost.dart';
import '../../../domain/instrument_registry.dart';
import '../../../domain/portfolio_intraday.dart';
import '../../../services/market/kline_source.dart';
import '../../components/error_state.dart';
import '../../components/intraday_line_chart.dart';
import '../../components/kline_chart.dart';
import '../../components/terminal_card.dart';
import '../../components/terminal_choice.dart';
import '../../components/transaction_details.dart';
import '../../tokens.dart';
import '../alerts/alert_rule_editor.dart';
import '../assets/instrument_detail_page.dart';
import '../transaction_dialogs.dart';
import 'watchlist_store.dart';

/// Unified historical candlesticks and intraday chart page for indices,
/// commodities, FX pairs, watchlist securities, and held positions.
///
/// When rendered inside a [ProviderScope], automatically matches any local
/// holdings for the displayed symbol, overlays B / S / T trade markers on
/// unadjusted candles and intraday points, and surfaces a compact holding
/// summary with quick actions.
class KlinePage extends StatefulWidget {
  const KlinePage({
    super.key,
    this.initialSymbol = 'sh000001',
    this.initialName,
    this.initialHoldingId,
    this.fromInstrumentDetail = false,
    this.source,
  });

  final String initialSymbol;
  final String? initialName;
  final int? initialHoldingId;
  final bool fromInstrumentDetail;
  final KlineSource? source;

  @override
  State<KlinePage> createState() => _KlinePageState();
}

enum _ChartMode { intraday, day, week, month }

class _KlinePageState extends State<KlinePage> {
  static const _symbols = {
    'sh000001': '上证指数',
    'sz399001': '深证成指',
    'sz399006': '创业板指',
  };

  static const _globalNames = {
    'gb_ixic': '纳斯达克',
    r'gb_$dji': '道琼斯',
    'gb_inx': '标普500',
    'rt_hkHSI': '恒生指数',
    'rt_hkHSTECH': '恒生科技',
    'hf_XAU': '伦敦金',
    'hf_GC': '纽约金',
    'hf_CL': 'WTI原油',
    'fx_susdcny': '美元人民币',
    'fx_seurcny': '欧元人民币',
    'fx_shkdcny': '港币人民币',
    'fx_sgbpcny': '英镑人民币',
    'fx_sjpycny': '日元人民币',
    'fx_saudcny': '澳元人民币',
    'fx_scadcny': '加元人民币',
    'fx_schfcny': '瑞郎人民币',
  };

  static const _displayUnits = {
    'hf_XAU': '美元/盎司',
    'hf_GC': '美元/盎司',
    'hf_CL': '美元/桶',
  };

  late String _symbol;
  late final KlineSource _source;
  _ChartMode _mode = _ChartMode.day;
  Future<List<CandleBar>>? _bars;
  Future<MarketIntraday?>? _intraday;

  /// Null means follow automatic mode: unadjusted (`false`) whenever trade
  /// markers exist so markers align with raw trade prices, adjusted (`true`)
  /// otherwise.
  bool? _userAdjustedOverride;
  bool _loadedAdjusted = true;

  /// Null means show all matching accounts merged; non-null filters summary
  /// and B/S markers to a single holding row.
  int? _selectedHoldingId;

  /// Latest close price from the loaded K-line bars, used as fallback reference
  /// price for quick price alerts on non-held watchlist/searched securities.
  final _latestBarClose = ValueNotifier<double?>(null);

  @override
  void initState() {
    super.initState();
    _source = widget.source ?? KlineSource();
    _symbol = widget.initialSymbol;
    _selectedHoldingId = widget.initialHoldingId;
  }

  @override
  void didUpdateWidget(covariant KlinePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSymbol != widget.initialSymbol ||
        oldWidget.initialHoldingId != widget.initialHoldingId) {
      _symbol = widget.initialSymbol;
      _selectedHoldingId = widget.initialHoldingId;
      _userAdjustedOverride = null;
      _bars = null;
      _intraday = null;
      _latestBarClose.value = null;
      if (_mode == _ChartMode.intraday && !supportsMarketIntraday(_symbol)) {
        _mode = _ChartMode.day;
      }
      if (_mode == _ChartMode.intraday) {
        _loadIntraday();
      }
    }
  }

  KlinePeriod get _period => switch (_mode) {
    _ChartMode.week => KlinePeriod.week,
    _ChartMode.month => KlinePeriod.month,
    _ => KlinePeriod.day,
  };

  void _loadBars({required bool adjusted}) {
    _loadedAdjusted = adjusted;
    final symbolSnapshot = _symbol;
    final future = _source.fetch(_symbol, _period, adjusted: adjusted);
    _bars = future;
    future.then((bars) {
      if (!mounted || _symbol != symbolSnapshot || bars.isEmpty) return;
      final close = bars.last.close;
      if (close.isFinite && close > 0 && _latestBarClose.value != close) {
        _latestBarClose.value = close;
      }
    }).catchError((_) {});
  }

  void _loadIntraday() {
    _intraday = _source.fetchIntraday(_symbol);
  }

  Future<void> _refresh() async {
    setState(() {
      if (_mode == _ChartMode.intraday) {
        _loadIntraday();
      }
      // Always refresh daily bars so the top quote header reflects the latest
      // quote even while viewing intraday.
      _loadBars(adjusted: _loadedAdjusted);
    });
    try {
      if (_mode == _ChartMode.intraday) {
        await _intraday;
      } else {
        await _bars;
      }
    } catch (_) {
      // Handled by FutureBuilder error state.
    }
  }

  String _displayCode(String symbol) {
    if (symbol.startsWith('hf_')) return symbol.substring(3).toUpperCase();
    if (symbol.startsWith('fx_s') && symbol.length == 10) {
      final pair = symbol.substring(4).toUpperCase();
      return '${pair.substring(0, 3)}/${pair.substring(3)}';
    }
    if (symbol.startsWith('gb_')) {
      return symbol.substring(3).replaceAll(r'$', '').toUpperCase();
    }
    if (symbol.startsWith('rt_')) return symbol.substring(3).toUpperCase();
    return symbol.toUpperCase();
  }

  String _formatQuotePrice(double value, {required bool isFx}) {
    if (isFx) return value.toStringAsFixed(4);
    if (value.abs() < 10) return value.toStringAsFixed(3);
    return Formats.num(value);
  }

  @override
  void dispose() {
    _latestBarClose.dispose();
    if (widget.source == null) _source.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasProviderScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    if (!hasProviderScope) {
      return _buildScaffold(
        context,
        ref: null,
        hasProviderScope: false,
        hide: false,
        holdingsReady: true,
        matchedHoldings: const [],
        accountNames: const {},
        txnsByHolding: const {},
        txnsLoading: false,
        txnsErrorHoldingIds: const [],
      );
    }

    return Consumer(
      builder: (context, ref, _) {
        final isIndex = _symbols.containsKey(_symbol);
        final isGlobal = _globalNames.containsKey(_symbol);
        final hide = ref.watch(hideAmountsProvider);

        if (isIndex || isGlobal) {
          return _buildScaffold(
            context,
            ref: ref,
            hasProviderScope: true,
            hide: hide,
            holdingsReady: true,
            matchedHoldings: const [],
            accountNames: const {},
            txnsByHolding: const {},
            txnsLoading: false,
            txnsErrorHoldingIds: const [],
          );
        }

        final holdingsAsync = ref.watch(holdingsProvider);
        final holdingsReady = !holdingsAsync.isLoading || holdingsAsync.hasValue;
        final allHoldings = holdingsAsync.valueOrNull ?? const <HoldingRow>[];
        final matchedHoldings = holdingsMatchingKlineSymbol(
          allHoldings,
          _symbol,
        );

        final accounts =
            ref.watch(accountsProvider).valueOrNull ?? const <AccountRow>[];
        final accountNames = {for (final a in accounts) a.id: a.name};

        final txnsByHolding = <int, List<TransactionRow>>{};
        var txnsLoading = false;
        final txnsErrorHoldingIds = <int>[];
        for (final h in matchedHoldings) {
          final async = ref.watch(transactionsByHoldingProvider(h.id));
          if (async.isLoading && !async.hasValue) {
            txnsLoading = true;
          }
          if (async.hasError) {
            txnsErrorHoldingIds.add(h.id);
          }
          txnsByHolding[h.id] = async.valueOrNull ?? const <TransactionRow>[];
        }

        return _buildScaffold(
          context,
          ref: ref,
          hasProviderScope: true,
          hide: hide,
          holdingsReady: holdingsReady,
          matchedHoldings: matchedHoldings,
          accountNames: accountNames,
          txnsByHolding: txnsByHolding,
          txnsLoading: txnsLoading,
          txnsErrorHoldingIds: txnsErrorHoldingIds,
        );
      },
    );
  }

  Widget _buildScaffold(
    BuildContext context, {
    required WidgetRef? ref,
    required bool hasProviderScope,
    required bool hide,
    required bool holdingsReady,
    required List<HoldingRow> matchedHoldings,
    required Map<int, String> accountNames,
    required Map<int, List<TransactionRow>> txnsByHolding,
    required bool txnsLoading,
    required List<int> txnsErrorHoldingIds,
  }) {
    final p = context.palette;
    final isIndex = _symbols.containsKey(_symbol);
    final isGlobal = _globalNames.containsKey(_symbol);
    final isFx = isFxKlineSymbol(_symbol);
    final hasIntraday = supportsMarketIntraday(_symbol);

    // Resolve active holding filter (if the pre-selected holding disappeared,
    // gracefully fall back to merged all-accounts view).
    final selectedHoldingId =
        _selectedHoldingId != null &&
            matchedHoldings.any((h) => h.id == _selectedHoldingId)
        ? _selectedHoldingId
        : null;
    final scopedHoldings = selectedHoldingId == null
        ? matchedHoldings
        : matchedHoldings.where((h) => h.id == selectedHoldingId).toList();
    final scopedHoldingIds = scopedHoldings.map((h) => h.id).toSet();

    final allMatchedTxns = <TransactionRow>[
      for (final h in matchedHoldings) ...?txnsByHolding[h.id],
    ];
    final scopedTxns = <TransactionRow>[
      for (final h in scopedHoldings) ...?txnsByHolding[h.id],
    ];
    final allMarkers = buildKlineTradeMarkersForHoldings(
      allMatchedTxns,
      matchedHoldings.map((h) => h.id).toSet(),
    );
    final activeMarkers = selectedHoldingId == null
        ? allMarkers
        : buildKlineTradeMarkersForHoldings(scopedTxns, scopedHoldingIds);

    final hasTrades = allMarkers.isNotEmpty;
    final desiredAdjusted = _userAdjustedOverride ?? !hasTrades;

    // Wait briefly for initial local holdings/transactions streams to emit
    // before firing the first K-line request so we hit the right adjusted/bfq
    // endpoint on the very first fetch without double-fetching.
    final waitingForHoldingMetadata =
        !isIndex &&
        !isGlobal &&
        hasProviderScope &&
        (!holdingsReady || (matchedHoldings.isNotEmpty && txnsLoading));

    if (!waitingForHoldingMetadata) {
      if (_bars == null) {
        _loadBars(adjusted: desiredAdjusted);
      } else if (_userAdjustedOverride == null &&
          _loadedAdjusted != desiredAdjusted) {
        // Auto-switch between qfq/bfq if trades were newly added or deleted.
        _loadBars(adjusted: desiredAdjusted);
      }
    }

    final showMarkers = !_loadedAdjusted && activeMarkers.isNotEmpty;
    final primaryHolding = matchedHoldings.isNotEmpty
        ? matchedHoldings.first
        : null;
    final name =
        _symbols[_symbol] ??
        widget.initialName ??
        primaryHolding?.name ??
        _globalNames[_symbol] ??
        _symbol;
    final unit = _displayUnits[_symbol];
    final sourceLabel = klineSourceLabel(_symbol);
    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;

    // Weighted average trade cost of the currently scoped active holdings,
    // used to draw the horizontal cost reference line on the K-line chart.
    final activeScoped = scopedHoldings
        .where((h) => !isHoldingClosed(h) && !h.archived)
        .toList();
    var scopedQty = 0.0;
    var scopedCostSum = 0.0;
    for (final h in activeScoped) {
      final uc = holdingTradeCostPrice(
        h,
        txnsByHolding[h.id] ?? const <TransactionRow>[],
      );
      scopedQty += h.quantity;
      scopedCostSum += h.quantity * uc;
    }
    final activeAvgUnitCost = scopedQty > 0 ? scopedCostSum / scopedQty : 0.0;
    final referencePrice = activeScoped
        .map((h) => h.latestPrice)
        .firstWhere((v) => v > 0, orElse: () => 0.0);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isIndex
              ? '指数 K 线'
              : isGlobal
              ? '行情 K 线'
              : matchedHoldings.isNotEmpty
              ? '持仓 K 线'
              : '证券 K 线',
        ),
        actions: [
          if (!isIndex && !isGlobal && hasProviderScope)
            _KlineAlertButton(
              symbol: _symbol,
              name: name,
              holdingPrice: referencePrice > 0 ? referencePrice : null,
              latestBarClose: _latestBarClose,
              holdingId: primaryHolding?.id,
            ),
          if (!isIndex && !isGlobal && hasProviderScope)
            _KlineWatchlistButton(symbol: _symbol, name: name),
        ],
      ),
      body: ResponsiveShell(
        padding: EdgeInsets.zero,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(pad),
            children: [
              if (isIndex) ...[
                Wrap(
                  spacing: T.s2,
                  runSpacing: T.s1,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final entry in _symbols.entries)
                      TerminalChoice(
                        label: entry.value,
                        selected: _symbol == entry.key,
                        onPressed: () {
                          if (_symbol == entry.key) return;
                          setState(() {
                            _symbol = entry.key;
                            _intraday = null;
                            _userAdjustedOverride = null;
                            if (_mode == _ChartMode.intraday) {
                              _loadIntraday();
                            }
                            _loadBars(adjusted: true);
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: T.s3),
              ],
              FutureBuilder<List<CandleBar>>(
                key: ValueKey('$_symbol-$_period-$_loadedAdjusted'),
                future: _bars,
                builder: (context, snapshot) {
                  final bars = snapshot.data ?? const <CandleBar>[];
                  final latest = bars.isNotEmpty ? bars.last : null;
                  final prev = bars.length >= 2 ? bars[bars.length - 2] : null;
                  final prevClose = prev?.close ?? latest?.open;
                  final change = (latest != null && prevClose != null)
                      ? latest.close - prevClose
                      : null;
                  final changePct =
                      (change != null && prevClose != null && prevClose > 0)
                      ? change / prevClose
                      : null;
                  final changeColor = change == null
                      ? p.text2
                      : p.changeColor(change);
                  final matchedMarkerCount = showMarkers && bars.isNotEmpty
                      ? mapKlineMarkersToBars(bars, activeMarkers, _period)
                            .values
                            .fold<int>(0, (count, items) => count + items.length)
                      : 0;

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Modern Quote Header Card
                      TerminalCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: p.text1,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: T.s2),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.surface2,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    _displayCode(_symbol),
                                    style: p.mono(size: 11, color: p.text3),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: T.s2),
                            if (latest != null) ...[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Flexible(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        _formatQuotePrice(
                                          latest.close,
                                          isFx: isFx,
                                        ),
                                        style: p.mono(
                                          size: 24,
                                          weight: FontWeight.w700,
                                          color: changeColor,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (unit != null) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      unit,
                                      style: p.label(size: 11, color: p.text3),
                                    ),
                                  ],
                                  if (change != null && changePct != null) ...[
                                    const SizedBox(width: T.s2),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: changeColor.withValues(
                                          alpha: 0.14,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          T.rInput,
                                        ),
                                      ),
                                      child: Text(
                                        '${change >= 0 ? '+' : ''}${_formatQuotePrice(change, isFx: isFx)}  '
                                        '${changePct >= 0 ? '+' : ''}${Formats.pct(changePct)}',
                                        style: p.mono(
                                          size: 11,
                                          weight: FontWeight.w600,
                                          color: changeColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '数据截至 ${Formats.date(latest.date)} · $sourceLabel'
                                '${!isIndex && !isGlobal && !isFx ? (_mode == _ChartMode.intraday ? ' · 分时' : (_loadedAdjusted ? ' · 前复权' : ' · 未复权')) : ''}',
                                style: p.label(size: 11),
                              ),
                              if (DateTime.now()
                                      .difference(latest.date)
                                      .inDays >
                                  14)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    '行情已较长时间未更新，标的可能已停牌或退市。',
                                    style: p.label(
                                      size: 11,
                                      color: p.warning,
                                    ),
                                  ),
                                ),
                            ] else if (_bars == null ||
                                snapshot.connectionState !=
                                    ConnectionState.done) ...[
                              Text(
                                '正在加载行情数据…',
                                style: p.label(size: 12),
                              ),
                            ] else ...[
                              Text(
                                '暂无报价 · $sourceLabel',
                                style: p.label(size: 12),
                              ),
                            ],
                          ],
                        ),
                      ),

                      // Compact Holding Summary Strip (only when symbol is held)
                      if (matchedHoldings.isNotEmpty && ref != null) ...[
                        const SizedBox(height: T.s3),
                        _HoldingOverlayCard(
                          matchedHoldings: matchedHoldings,
                          scopedHoldings: scopedHoldings,
                          selectedHoldingId: selectedHoldingId,
                          accountNames: accountNames,
                          txnsByHolding: txnsByHolding,
                          hide: hide,
                          showDetailLink: !widget.fromInstrumentDetail,
                          onSelectHolding: (id) =>
                              setState(() => _selectedHoldingId = id),
                          onOpenDetail: () => _openInstrumentDetail(
                            context,
                            instrumentKeyForHolding(matchedHoldings.first),
                          ),
                          onRecordTrade: (target) =>
                              showHoldingTransactionDialog(context, ref, target),
                        ),
                      ],

                      const SizedBox(height: T.s3),

                      // Chart Card with Segmented Period Selector
                      TerminalCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SegmentedButton<_ChartMode>(
                              showSelectedIcon: false,
                              segments: [
                                if (hasIntraday)
                                  const ButtonSegment<_ChartMode>(
                                    value: _ChartMode.intraday,
                                    label: Text('分时'),
                                  ),
                                const ButtonSegment<_ChartMode>(
                                  value: _ChartMode.day,
                                  label: Text('日 K'),
                                ),
                                const ButtonSegment<_ChartMode>(
                                  value: _ChartMode.week,
                                  label: Text('周 K'),
                                ),
                                const ButtonSegment<_ChartMode>(
                                  value: _ChartMode.month,
                                  label: Text('月 K'),
                                ),
                              ],
                              selected: {_mode},
                              onSelectionChanged: (selection) {
                                final next = selection.first;
                                if (next == _mode) return;
                                setState(() {
                                  final prevPeriod = _period;
                                  _mode = next;
                                  if (next == _ChartMode.intraday) {
                                    if (_intraday == null) _loadIntraday();
                                    // Reload daily bars when returning from
                                    // weekly/monthly K-line so the quote header
                                    // shows today's change rather than weekly/monthly.
                                    if (prevPeriod != KlinePeriod.day) {
                                      _loadBars(adjusted: _loadedAdjusted);
                                    }
                                  } else {
                                    _loadBars(adjusted: _loadedAdjusted);
                                  }
                                });
                              },
                            ),
                            if (hasTrades && _mode != _ChartMode.intraday) ...[
                              const SizedBox(height: T.s2),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _loadedAdjusted
                                          ? '前复权走势视图（切回未复权显示 B/S 点位）'
                                          : activeMarkers.isEmpty
                                          ? '当前账户暂无买卖交易标记（未复权）'
                                          : (hide
                                                ? 'B 买入 · S 卖出 · T 同日买卖（已隐藏价格）'
                                                : 'B 买入 · S 卖出 · T 同日买卖（按原始成交价）'),
                                      style: p.label(size: 11),
                                    ),
                                  ),
                                  const SizedBox(width: T.s2),
                                  InkWell(
                                    borderRadius: BorderRadius.circular(
                                      T.rInput,
                                    ),
                                    onTap: () {
                                      final nextAdjusted = !_loadedAdjusted;
                                      setState(() {
                                        _userAdjustedOverride = nextAdjusted;
                                        _loadBars(adjusted: nextAdjusted);
                                      });
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.surface2,
                                        borderRadius: BorderRadius.circular(
                                          T.rInput,
                                        ),
                                        border: Border.all(
                                          color: _loadedAdjusted
                                              ? p.border
                                              : p.accent.withValues(alpha: 0.6),
                                        ),
                                      ),
                                      child: Text(
                                        _loadedAdjusted ? '前复权 ⇄' : '未复权 ⇄',
                                        style: p.label(
                                          size: 11,
                                          color: _loadedAdjusted
                                              ? p.text2
                                              : p.accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: T.s3),
                            if (_mode == _ChartMode.intraday)
                              _buildIntradaySection(
                                context,
                                scopedHoldings: scopedHoldings,
                                scopedTxns: scopedTxns,
                                hidden: hide,
                              )
                            else if (_bars == null ||
                                snapshot.connectionState !=
                                    ConnectionState.done)
                              const SizedBox(
                                height: 340,
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            else if (snapshot.hasError || bars.isEmpty)
                              SizedBox(
                                height: 300,
                                child: ErrorState(
                                  message: '未能获取 K 线数据，请检查网络后重试',
                                  onRetry: () => setState(
                                    () => _loadBars(adjusted: _loadedAdjusted),
                                  ),
                                ),
                              )
                            else ...[
                              KlineChart(
                                bars: bars,
                                period: _period,
                                decimals: isFx ? 4 : null,
                                markers: showMarkers ? activeMarkers : const [],
                                hideTradePrices: hide,
                                costPrice: (!hide && activeAvgUnitCost > 0)
                                    ? activeAvgUnitCost
                                    : null,
                                onMarkerTap: showMarkers
                                    ? (items) => _showMarkersSheet(
                                        context,
                                        items,
                                        accountNames: accountNames,
                                        showAccount:
                                            selectedHoldingId == null &&
                                            matchedHoldings.length > 1,
                                      )
                                    : null,
                              ),
                              if (showMarkers &&
                                  matchedMarkerCount < activeMarkers.length)
                                Padding(
                                  padding: const EdgeInsets.only(top: T.s2),
                                  child: Text(
                                    '部分交易无对应 K 线，可在持仓详情流水查看。',
                                    style: p.label(size: 11),
                                  ),
                                ),
                              if (showMarkers && _symbol.startsWith('us'))
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    '美股交易请将记录日期设为交易所的成交日期。',
                                    style: p.label(size: 11),
                                  ),
                                ),
                            ],
                            if (txnsLoading && matchedHoldings.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: T.s2),
                                child: Text(
                                  '交易标记加载中…',
                                  style: p.label(size: 11),
                                ),
                              ),
                            if (txnsErrorHoldingIds.isNotEmpty && ref != null)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton(
                                  onPressed: () {
                                    for (final id in txnsErrorHoldingIds) {
                                      ref.invalidate(
                                        transactionsByHoldingProvider(id),
                                      );
                                    }
                                  },
                                  child: const Text('交易标记加载失败，点击重试'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openInstrumentDetail(BuildContext context, String instrumentKey) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push(
        Uri(
          path: '/instrument',
          queryParameters: {'key': instrumentKey},
        ).toString(),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => InstrumentDetailPage(instrumentKey: instrumentKey),
      ),
    );
  }

  Widget _buildIntradaySection(
    BuildContext context, {
    required List<HoldingRow> scopedHoldings,
    required List<TransactionRow> scopedTxns,
    required bool hidden,
  }) {
    final p = context.palette;
    final closeMinute = _symbol.startsWith('hk') ? 960 : 900;
    final scopedIds = scopedHoldings.map((h) => h.id).toSet();
    return FutureBuilder<MarketIntraday?>(
      future: _intraday,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(
            height: 260,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final data = snapshot.data;
        if (data == null || data.points.isEmpty) {
          return SizedBox(
            height: 240,
            child: ErrorState(
              message: '暂无分时行情，请稍后重试',
              onRetry: () => setState(_loadIntraday),
            ),
          );
        }
        final trades = [
          for (final t in scopedTxns)
            if (scopedIds.contains(t.holdingId) &&
                (t.type == 'buy' || t.type == 'sell') &&
                todayKey(chinaMarketTime(t.occurredAt)) == data.date)
              (transaction: t, time: chinaMarketTime(t.occurredAt)),
        ];
        final markers = [
          if (!hidden)
            for (final trade in trades)
              if (trade.transaction.price case final price?)
                if (price.isFinite &&
                    price > 0 &&
                    trade.time.hour * 60 + trade.time.minute >=
                        data.points.first.minute &&
                    trade.time.hour * 60 + trade.time.minute <=
                        data.points.last.minute)
                  (
                    minute: trade.time.hour * 60 + trade.time.minute,
                    value: price,
                    color: trade.transaction.type == 'buy' ? p.up : p.down,
                  ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${data.date} · 截至 ${minuteLabel(data.points.last.minute)} · 北京时间',
              style: p.label(size: 11),
            ),
            const SizedBox(height: T.s2),
            IntradayLineChart(
              points: data.points,
              markers: markers,
              lastMinute: closeMinute,
              morningEnd: closeMinute == 960 ? 720 : 690,
              maxGap: 2,
              formatValue: Formats.plainNum,
            ),
            if (trades.isNotEmpty) ...[
              const SizedBox(height: T.s2),
              Wrap(
                spacing: T.s2,
                runSpacing: T.s1,
                children: [
                  for (final trade in trades)
                    ActionChip(
                      onPressed: () =>
                          showTransactionDetails(context, trade.transaction),
                      label: Text(
                        '${trade.transaction.type == 'buy' ? '买入' : '卖出'} ${minuteLabel(trade.time.hour * 60 + trade.time.minute)}',
                      ),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  void _showMarkersSheet(
    BuildContext context,
    List<KlineTradeMarker> markers, {
    required Map<int, String> accountNames,
    required bool showAccount,
  }) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => Consumer(
        builder: (context, ref, _) {
          final hide = ref.watch(hideAmountsProvider);
          final p = context.palette;
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(T.s4),
              children: [
                const Text(
                  '交易记录',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                for (final marker in markers) ...[
                  const SizedBox(height: T.s2),
                  Text(Formats.date(marker.date), style: p.label()),
                  for (final transaction in marker.transactions)
                    InkWell(
                      onTap: () => showTransactionDetails(context, transaction),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: T.s2),
                        child: Text(
                          [
                            if (showAccount)
                              accountNames[transaction.accountId] ??
                                  '账户 #${transaction.accountId}',
                            transaction.type == 'buy' ? '买入' : '卖出',
                            if (transaction.price != null)
                              '成交价 ${hide ? '****' : Formats.plainNum(transaction.price!)}',
                            if (transaction.quantity != null)
                              '数量 ${hide ? '****' : Formats.smartNum(transaction.quantity!)}',
                            '金额 ${hide ? '****' : Formats.money(transaction.amount, transaction.currency)}',
                          ].join(' · '),
                          style: p.mono(size: 12),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HoldingOverlayCard extends StatelessWidget {
  const _HoldingOverlayCard({
    required this.matchedHoldings,
    required this.scopedHoldings,
    required this.selectedHoldingId,
    required this.accountNames,
    required this.txnsByHolding,
    required this.hide,
    required this.showDetailLink,
    required this.onSelectHolding,
    required this.onOpenDetail,
    required this.onRecordTrade,
  });

  final List<HoldingRow> matchedHoldings;
  final List<HoldingRow> scopedHoldings;
  final int? selectedHoldingId;
  final Map<int, String> accountNames;
  final Map<int, List<TransactionRow>> txnsByHolding;
  final bool hide;
  final bool showDetailLink;
  final ValueChanged<int?> onSelectHolding;
  final VoidCallback onOpenDetail;
  final Future<void> Function(HoldingRow holding) onRecordTrade;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final activeScoped = scopedHoldings
        .where((h) => !isHoldingClosed(h) && !h.archived)
        .toList();
    final primary = activeScoped.isNotEmpty
        ? activeScoped.first
        : scopedHoldings.first;
    final displayCurrency = isFxLinked(primary) ? 'CNY' : primary.currency;

    var totalQty = 0.0;
    var totalValue = 0.0;
    var totalCost = 0.0;
    for (final h in activeScoped) {
      final unitCost = holdingTradeCostPrice(
        h,
        txnsByHolding[h.id] ?? const <TransactionRow>[],
      );
      final price = h.latestPrice > 0 ? h.latestPrice : unitCost;
      totalQty += h.quantity;
      totalValue += h.quantity * price;
      totalCost += h.quantity * unitCost;
    }
    final avgUnitCost = totalQty > 0 ? totalCost / totalQty : 0.0;
    final profit = totalValue - totalCost;
    final isClosedAll = activeScoped.isEmpty;

    Future<void> handleRecord() async {
      if (activeScoped.length == 1) {
        await onRecordTrade(activeScoped.single);
        return;
      }
      if (activeScoped.isEmpty) {
        await onRecordTrade(primary);
        return;
      }
      final picked = await showModalBottomSheet<HoldingRow>(
        context: context,
        builder: (sheetCtx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(T.s4),
            children: [
              const Text(
                '选择记账账户',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: T.s2),
              for (final h in activeScoped)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(accountNames[h.accountId] ?? '账户 #${h.accountId}'),
                  subtitle: Text(
                    '持仓 ${hide ? '****' : Formats.smartNum(h.quantity)} 份',
                    style: p.label(size: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right, size: 18),
                  onTap: () => Navigator.of(sheetCtx).pop(h),
                ),
            ],
          ),
        ),
      );
      if (picked != null && context.mounted) {
        await onRecordTrade(picked);
      }
    }

    return TerminalCard(
      padding: const EdgeInsets.all(T.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isClosedAll
                    ? Icons.history_toggle_off_rounded
                    : Icons.account_balance_wallet_outlined,
                size: 15,
                color: isClosedAll ? p.text3 : p.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isClosedAll
                      ? '已清仓 · 历史交易标记'
                      : matchedHoldings.length > 1 && selectedHoldingId == null
                      ? '我的持仓 · ${matchedHoldings.length} 个账户'
                      : '我的持仓',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.text1,
                  ),
                ),
              ),
              if (showDetailLink)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onOpenDetail,
                  child: const Text('持仓详情', style: TextStyle(fontSize: 12)),
                ),
              const SizedBox(width: 4),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: handleRecord,
                icon: const Icon(Icons.edit_note, size: 15),
                label: const Text('记一笔', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (matchedHoldings.length > 1) ...[
            const SizedBox(height: T.s2),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                TerminalChoice(
                  label: '全部账户',
                  selected: selectedHoldingId == null,
                  onPressed: () => onSelectHolding(null),
                ),
                for (final h in matchedHoldings)
                  TerminalChoice(
                    label: accountNames[h.accountId] ?? '账户 #${h.accountId}',
                    selected: selectedHoldingId == h.id,
                    onPressed: () => onSelectHolding(h.id),
                  ),
              ],
            ),
          ],
          if (!isClosedAll) ...[
            const SizedBox(height: T.s2),
            Wrap(
              spacing: T.s4,
              runSpacing: T.s1,
              children: [
                Text(
                  '持有市值 ${hide ? '****' : Formats.money(totalValue, displayCurrency)}',
                  style: p.mono(size: 12),
                ),
                Text(
                  '持仓收益 ${hide ? '****' : Formats.money(profit, displayCurrency)}',
                  style: p.mono(
                    size: 12,
                    color: hide ? p.text1 : p.changeColor(profit),
                  ),
                ),
                Text(
                  '成本价 ${hide ? '****' : Formats.plainNum(avgUnitCost)}',
                  style: p.mono(size: 12),
                ),
                if (avgUnitCost > 0 && totalQty > 0)
                  Builder(
                    builder: (_) {
                      final avgPrice = totalValue / totalQty;
                      final dist = (avgPrice - avgUnitCost) / avgUnitCost;
                      return Text(
                        hide
                            ? '距成本 ****'
                            : '距成本 ${dist >= 0 ? '+' : ''}${Formats.pct(dist)}',
                        style: p.mono(
                          size: 12,
                          color: hide ? p.text1 : p.changeColor(dist),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _KlineAlertButton extends ConsumerWidget {
  const _KlineAlertButton({
    required this.symbol,
    required this.name,
    this.holdingPrice,
    required this.latestBarClose,
    this.holdingId,
  });

  final String symbol;
  final String name;
  final double? holdingPrice;
  final ValueNotifier<double?> latestBarClose;
  final int? holdingId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules =
        ref.watch(alertRulesProvider).valueOrNull ?? const <AlertRuleRow>[];
    final hasActive = rules.any((r) {
      if (!r.enabled) return false;
      if (AlertRuleType.fromStorage(r.type) != AlertRuleType.priceTarget) {
        return false;
      }
      final params = decodeRuleParams(r.params);
      return klineSymbolsMatch(params['symbol']?.toString() ?? '', symbol);
    });
    return IconButton(
      tooltip: '价格预警',
      onPressed: () {
        final effectivePrice = holdingPrice ?? latestBarClose.value;
        showQuickPriceAlertDialog(
          context,
          ref,
          symbol: symbol,
          name: name,
          currentPrice: effectivePrice,
          holdingId: holdingId,
        );
      },
      icon: Icon(
        hasActive
            ? Icons.notifications_active
            : Icons.notifications_none_outlined,
        size: 20,
        color: hasActive ? context.palette.accent : null,
      ),
    );
  }
}

class _KlineWatchlistButton extends ConsumerWidget {
  const _KlineWatchlistButton({required this.symbol, required this.name});

  final String symbol;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final watchlist =
        ref.watch(marketWatchlistProvider).valueOrNull ??
        const <WatchlistItem>[];
    final inWatchlist = watchlist.any(
      (e) => klineSymbolsMatch(e.symbol, symbol),
    );
    return TextButton.icon(
      onPressed: () async {
        final dao = ref.read(daoProvider);
        final added = await toggleWatchlistItem(
          dao,
          WatchlistItem(symbol: symbol, name: name),
        );
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(added ? '已加入关注自选' : '已移出关注自选')),
        );
      },
      icon: Icon(
        inWatchlist ? Icons.check_circle_outline : Icons.add_circle_outline,
        size: 16,
      ),
      label: Text(inWatchlist ? '已关注' : '加自选'),
    );
  }
}
