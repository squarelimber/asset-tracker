import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../services/market/kline_source.dart';
import '../../components/error_state.dart';
import '../../components/intraday_line_chart.dart';
import '../../components/kline_chart.dart';
import '../../components/terminal_card.dart';
import '../../components/terminal_choice.dart';
import '../../tokens.dart';
import 'watchlist_store.dart';

/// Historical candlesticks and intraday chart for an index, commodity, FX pair, or security.
class KlinePage extends StatefulWidget {
  const KlinePage({
    super.key,
    this.initialSymbol = 'sh000001',
    this.initialName,
    this.source,
  });

  final String initialSymbol;
  final String? initialName;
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
  late Future<List<CandleBar>> _bars;
  Future<MarketIntraday?>? _intraday;

  @override
  void initState() {
    super.initState();
    _source = widget.source ?? KlineSource();
    _symbol = widget.initialSymbol;
    _loadBars();
  }

  @override
  void didUpdateWidget(covariant KlinePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSymbol != widget.initialSymbol) {
      _symbol = widget.initialSymbol;
      _intraday = null;
      if (_mode == _ChartMode.intraday && !supportsMarketIntraday(_symbol)) {
        _mode = _ChartMode.day;
      }
      if (_mode == _ChartMode.intraday) {
        _loadIntraday();
      }
      // Always refresh daily bars so the top quote header reflects the new
      // symbol even while viewing intraday.
      _loadBars();
    }
  }

  KlinePeriod get _period => switch (_mode) {
    _ChartMode.week => KlinePeriod.week,
    _ChartMode.month => KlinePeriod.month,
    _ => KlinePeriod.day,
  };

  void _loadBars() {
    _bars = _source.fetch(_symbol, _period);
  }

  void _loadIntraday() {
    _intraday = _source.fetchIntraday(_symbol);
  }

  Future<void> _refresh() async {
    setState(() {
      if (_mode == _ChartMode.intraday) {
        _loadIntraday();
      }
      // Always refresh daily bars so the top quote header reflects the new
      // symbol even while viewing intraday.
      _loadBars();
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
    if (widget.source == null) _source.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isIndex = _symbols.containsKey(_symbol);
    final isGlobal = _globalNames.containsKey(_symbol);
    final isFx = isFxKlineSymbol(_symbol);
    final hasIntraday = supportsMarketIntraday(_symbol);
    final name =
        _symbols[_symbol] ??
        widget.initialName ??
        _globalNames[_symbol] ??
        _symbol;
    final unit = _displayUnits[_symbol];
    final sourceLabel = klineSourceLabel(_symbol);
    final hasProviderScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
        null;
    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isIndex
              ? '指数 K 线'
              : isGlobal
              ? '行情 K 线'
              : '证券 K 线',
        ),
        actions: [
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
                            if (_mode == _ChartMode.intraday) {
                              _loadIntraday();
                            }
                            _loadBars();
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: T.s3),
              ],
              FutureBuilder<List<CandleBar>>(
                key: ValueKey('$_symbol-$_period'),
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
                                '数据截至 ${Formats.date(latest.date)} · $sourceLabel',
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
                            ] else if (snapshot.connectionState !=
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
                                      _loadBars();
                                    }
                                  } else {
                                    _loadBars();
                                  }
                                });
                              },
                            ),
                            const SizedBox(height: T.s3),
                            if (_mode == _ChartMode.intraday)
                              _buildIntradaySection(context)
                            else if (snapshot.connectionState !=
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
                                  onRetry: () => setState(_loadBars),
                                ),
                              )
                            else
                              KlineChart(
                                bars: bars,
                                period: _period,
                                decimals: isFx ? 4 : null,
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

  Widget _buildIntradaySection(BuildContext context) {
    final p = context.palette;
    final closeMinute = _symbol.startsWith('hk') ? 960 : 900;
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
              lastMinute: closeMinute,
              morningEnd: closeMinute == 960 ? 720 : 690,
              maxGap: 2,
              formatValue: Formats.plainNum,
            ),
          ],
        );
      },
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
      (e) => e.symbol.toLowerCase() == symbol.toLowerCase(),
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
