import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/global_market_session.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../services/market/global_quote_source.dart';
import '../../../services/market/kline_source.dart';
import '../../../services/market/market_data_source.dart';
import '../../components/delta_text.dart';
import '../../components/error_state.dart';
import '../../components/key_shortcuts.dart';
import '../../components/quote_table.dart';
import '../../components/terminal_card.dart';
import '../../components/terminal_choice.dart';
import '../../tokens.dart';
import '../assets/instrument_detail_page.dart';
import 'watchlist_store.dart';

/// In-memory TTL cache so revisiting the page (or re-entering the provider)
/// does not refetch and flash a spinner within [ttl].
final _quotesCache = _QuotesCache();

class _QuotesCache {
  static const ttl = Duration(seconds: 60);

  List<GlobalQuote>? items;
  DateTime? fetchedAt;

  bool get isFresh =>
      items != null &&
      fetchedAt != null &&
      DateTime.now().difference(fetchedAt!) < ttl;
}

final quotesProvider = FutureProvider<List<GlobalQuote>>((ref) async {
  if (_quotesCache.isFresh) return _quotesCache.items!;
  final source = GlobalQuoteSource();
  try {
    final items = await source.fetch();
    if (items.isNotEmpty) {
      _quotesCache.items = items;
      _quotesCache.fetchedAt = DateTime.now();
    }
    return items;
  } finally {
    source.close();
  }
});

QuoteMarket _marketForGroup(String group) => switch (group) {
  'A股' => QuoteMarket.china,
  '亚太' => QuoteMarket.hongKong,
  '美股' => QuoteMarket.us,
  '商品' => QuoteMarket.commodity,
  _ => QuoteMarket.forex,
};

String _sessionLabel(String group) {
  if (group == '亚太') {
    final hk = quoteMarketSession(QuoteMarket.hongKong);
    final jp = quoteMarketSession(QuoteMarket.japan);
    if (hk == QuoteMarketSession.open || jp == QuoteMarketSession.open) {
      return '交易中';
    }
    return quoteMarketSessionLabel(hk);
  }
  return quoteMarketSessionLabel(quoteMarketSession(_marketForGroup(group)));
}

bool _sessionOpen(String group) {
  if (group == '亚太') {
    return quoteMarketSession(QuoteMarket.hongKong) ==
            QuoteMarketSession.open ||
        quoteMarketSession(QuoteMarket.japan) == QuoteMarketSession.open;
  }
  return quoteMarketSession(_marketForGroup(group)) == QuoteMarketSession.open;
}

enum _MarketsTab { watchlist, global }

enum _ChangePillMode { pct, amount, costDistance }

extension _ChangePillModeLabel on _ChangePillMode {
  String get label => switch (this) {
    _ChangePillMode.pct => '今日涨跌%',
    _ChangePillMode.amount => '今日涨跌额',
    _ChangePillMode.costDistance => '距成本价%',
  };

  _ChangePillMode get next => switch (this) {
    _ChangePillMode.pct => _ChangePillMode.amount,
    _ChangePillMode.amount => _ChangePillMode.costDistance,
    _ChangePillMode.costDistance => _ChangePillMode.pct,
  };
}

class _HeldMarketEntry {
  const _HeldMarketEntry({
    required this.instrumentKey,
    required this.name,
    required this.symbol,
    required this.klineSymbol,
    required this.badge,
    required this.currency,
    required this.price,
    required this.change,
    required this.changePct,
    required this.unitCost,
    required this.holdings,
  });

  final String instrumentKey;
  final String name;
  final String symbol;
  final String? klineSymbol;
  final String badge;
  final String currency;
  final double price;
  final double? change;
  final double? changePct;
  final double? unitCost;
  final List<HoldingRow> holdings;

  double? get costDistancePct =>
      (unitCost != null && unitCost! > 0 && price > 0)
      ? (price - unitCost!) / unitCost!
      : null;
}

class _SelectedMarketTarget {
  const _SelectedMarketTarget({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.price,
    this.currency,
    this.change,
    this.changePct,
    this.unitCost,
    this.unit,
    this.fxSymbol,
    this.klineSymbol,
    this.heldInstrumentKey,
    this.heldRows,
    this.watchlistItem,
  });

  final String id;
  final String title;
  final String subtitle;
  final String badge;
  final double price;
  final String? currency;
  final double? change;
  final double? changePct;
  final double? unitCost;
  final String? unit;
  final String? fxSymbol;
  final String? klineSymbol;
  final String? heldInstrumentKey;
  final List<HoldingRow>? heldRows;
  final WatchlistItem? watchlistItem;
}

bool _isExchangeTradedHolding(HoldingRow h) {
  final type = AssetType.fromStorage(h.assetType);
  final source = MarketSource.fromStorage(h.marketSource);
  return switch (type) {
    AssetType.stock ||
    AssetType.etf ||
    AssetType.futures ||
    AssetType.crypto => true,
    AssetType.bond => source == MarketSource.sina,
    AssetType.mutualFund =>
      source == MarketSource.sina ||
          (h.symbol != null && exchangeFundSymbol(h.symbol!) != null),
    _ => false,
  };
}

String? _klineSymbolForHolding(HoldingRow h) {
  final sym = cacheSymbolFor(h);
  if (sym == null) return null;
  if (supportsMarketIntraday(sym) || sym.startsWith('us')) return sym;
  return null;
}

bool _supportsKlineCode(String code) {
  final lower = code.toLowerCase();
  return const {'sh000001', 'sz399001', 'sz399006'}.contains(lower) ||
      supportsMarketIntraday(lower) ||
      lower.startsWith('us');
}

class MarketsPage extends ConsumerStatefulWidget {
  const MarketsPage({super.key});

  @override
  ConsumerState<MarketsPage> createState() => _MarketsPageState();
}

class _MarketsPageState extends ConsumerState<MarketsPage> {
  final _refreshing = ValueNotifier<bool>(false);
  _MarketsTab _activeTab = _MarketsTab.watchlist;
  String _selectedGroup = '全部';
  _ChangePillMode _pillMode = _ChangePillMode.pct;
  _SelectedMarketTarget? _selectedTarget;
  late final Timer _sessionTimer;

  static const _groupNames = ['A股', '亚太', '美股', '商品', '汇率'];
  static const _coreMacroCodes = [
    'sh000001',
    'gb_ixic',
    'hf_XAU',
    'fx_susdcny',
  ];

  @override
  void initState() {
    super.initState();
    _sessionTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _sessionTimer.cancel();
    _refreshing.dispose();
    super.dispose();
  }

  List<_HeldMarketEntry> _buildHeldEntries(
    Map<String, List<HoldingRow>> groups,
    Map<String, PriceCacheRow> priceCache,
    Map<int, double> tradeCosts,
  ) {
    final entries = <_HeldMarketEntry>[];
    for (final entry in groups.entries) {
      final active = entry.value.where((h) => h.quantity > 0).toList();
      if (active.isEmpty) continue;
      final first = active.first;
      if (!_isExchangeTradedHolding(first)) continue;
      final type = AssetType.fromStorage(first.assetType);

      final cached = cachedQuoteForHolding(priceCache, first);
      final price = cached != null && cached.price > 0
          ? cached.price
          : (first.latestPrice > 0 ? first.latestPrice : first.costPrice);

      var totalQty = 0.0;
      var weightedCostSum = 0.0;
      for (final h in active) {
        final unit = tradeCosts[h.id] ?? h.costPrice;
        totalQty += h.quantity;
        weightedCostSum += unit * h.quantity;
      }
      final unitCost = totalQty > 0 ? weightedCostSum / totalQty : null;

      final sym = (first.symbol ?? '').trim().isNotEmpty
          ? first.symbol!.trim().toUpperCase()
          : type.label;

      entries.add(
        _HeldMarketEntry(
          instrumentKey: entry.key,
          name: first.name,
          symbol: sym,
          klineSymbol: _klineSymbolForHolding(first),
          badge: type.label,
          currency: first.currency,
          price: price,
          change: cached?.change,
          changePct: cached?.changePct,
          unitCost: unitCost,
          holdings: active,
        ),
      );
    }
    return entries;
  }

  List<GlobalQuote> _macroBarometerItems(List<GlobalQuote> all) {
    final byCode = {for (final q in all) q.code: q};
    final pinned = <GlobalQuote>[
      for (final code in _coreMacroCodes)
        if (byCode.containsKey(code)) byCode[code]!,
    ];
    if (pinned.isNotEmpty) return pinned;
    return all.take(4).toList();
  }

  Map<String, List<GlobalQuote>> _groupedGlobal(List<GlobalQuote> all) {
    final groups = <String, List<GlobalQuote>>{};
    for (final q in all) {
      final group = switch (q.group) {
        'A股' => 'A股',
        '亚太' => '亚太',
        '欧美' => '美股',
        '大宗商品' => '商品',
        '货币' => '汇率',
        _ => q.group,
      };
      groups.putIfAbsent(group, () => []).add(q);
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final quotesAsync = ref.watch(quotesProvider);
    final groupsMap = ref.watch(instrumentGroupsProvider);
    final priceCache =
        ref.watch(priceCacheProvider).valueOrNull ??
        const <String, PriceCacheRow>{};
    final tradeCosts = ref.watch(holdingTradeCostPricesProvider);
    final watchlist =
        ref.watch(marketWatchlistProvider).valueOrNull ??
        const <WatchlistItem>[];
    final watchQuotes =
        ref.watch(watchlistQuotesProvider).valueOrNull ??
        const <String, MarketQuote>{};

    final heldEntries = _buildHeldEntries(groupsMap, priceCache, tradeCosts);
    final allGlobalQuotes = quotesAsync.valueOrNull ?? const <GlobalQuote>[];
    final macroItems = _macroBarometerItems(allGlobalQuotes);
    final isDesktop = Responsive.isDesktop(context);

    final selected =
        _selectedTarget ??
        _defaultDesktopTarget(heldEntries, watchlist, watchQuotes, macroItems);

    return KeyShortcuts(
      onKeyDown: (key) {
        if (key == LogicalKeyboardKey.keyR) _refresh(showSnack: true);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('行情'),
          actions: [
            IconButton(
              tooltip: '搜索股票和 ETF',
              icon: const Icon(Icons.search),
              onPressed: () => context.push('/markets/search'),
            ),
            IconButton(
              tooltip: '指数 K 线',
              icon: const Icon(Icons.candlestick_chart_outlined),
              onPressed: () => context.push('/markets/kline'),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: _refreshing,
              builder: (context, refreshing, _) {
                final label = refreshing ? '正在刷新行情' : '刷新行情';
                final icon = refreshing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18);
                final onPressed = refreshing
                    ? null
                    : () => _refresh(showSnack: true);
                if (isDesktop) {
                  return Padding(
                    padding: const EdgeInsets.only(right: T.s3),
                    child: TextButton.icon(
                      onPressed: onPressed,
                      icon: icon,
                      label: Text(label),
                    ),
                  );
                }
                return IconButton(
                  tooltip: label,
                  icon: icon,
                  onPressed: onPressed,
                );
              },
            ),
          ],
        ),
        body: isDesktop
            ? ResponsiveShell(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 372,
                      child: RefreshIndicator(
                        onRefresh: _refresh,
                        child: _buildListColumn(
                          context,
                          quotesAsync: quotesAsync,
                          macroItems: macroItems,
                          heldEntries: heldEntries,
                          watchlist: watchlist,
                          watchQuotes: watchQuotes,
                          compactMacro: true,
                          selectedId: selected?.id,
                          isDesktop: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: T.s4),
                    Expanded(
                      child: _DesktopQuoteDetailPane(
                        target: selected,
                        watchlist: watchlist,
                        onOpenKline: (symbol, name) => context.push(
                          Uri(
                            path: '/markets/kline',
                            queryParameters: name == null
                                ? {'symbol': symbol}
                                : {'symbol': symbol, 'name': name},
                          ).toString(),
                        ),
                        onOpenInstrument: (key, _) {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  InstrumentDetailPage(instrumentKey: key),
                            ),
                          );
                        },
                        onToggleWatchlist: (item) => _toggleWatchlist(item),
                      ),
                    ),
                  ],
                ),
              )
            : ResponsiveShell(
                child: RefreshIndicator(
                  onRefresh: _refresh,
                  child: _buildListColumn(
                    context,
                    quotesAsync: quotesAsync,
                    macroItems: macroItems,
                    heldEntries: heldEntries,
                    watchlist: watchlist,
                    watchQuotes: watchQuotes,
                    compactMacro: MediaQuery.sizeOf(context).width < 640,
                    selectedId: null,
                    isDesktop: false,
                  ),
                ),
              ),
      ),
    );
  }

  _SelectedMarketTarget? _defaultDesktopTarget(
    List<_HeldMarketEntry> held,
    List<WatchlistItem> watchlist,
    Map<String, MarketQuote> watchQuotes,
    List<GlobalQuote> macro,
  ) {
    if (held.isNotEmpty) return _targetFromHeld(held.first);
    if (macro.isNotEmpty) return _targetFromGlobal(macro.first);
    if (watchlist.isNotEmpty) {
      final item = watchlist.first;
      return _targetFromWatch(item, watchQuotes[item.symbol.toLowerCase()]);
    }
    return null;
  }

  Widget _buildListColumn(
    BuildContext context, {
    required AsyncValue<List<GlobalQuote>> quotesAsync,
    required List<GlobalQuote> macroItems,
    required List<_HeldMarketEntry> heldEntries,
    required List<WatchlistItem> watchlist,
    required Map<String, MarketQuote> watchQuotes,
    required bool compactMacro,
    required String? selectedId,
    required bool isDesktop,
  }) {
    final p = context.palette;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        // Top search trigger bar
        InkWell(
          borderRadius: BorderRadius.circular(T.rCard),
          onTap: () => context.push('/markets/search'),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: 10),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                Icon(Icons.search, size: 18, color: p.text3),
                const SizedBox(width: T.s2),
                Expanded(
                  child: Text(
                    '搜索 A股 / ETF / 港股 / 美股代码或名称',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: p.text3),
                  ),
                ),
                Text(
                  'K 线',
                  style: p.label(size: 11, color: p.accent),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: T.s3),

        // Pinned 4-card core macro barometer (always visible on both tabs)
        if (macroItems.isNotEmpty) ...[
          _MacroBarometerStrip(
            items: macroItems,
            twoByTwo: compactMacro,
            selectedId: selectedId,
            onTap: (q) => _onGlobalTap(q, isDesktop: isDesktop),
          ),
          const SizedBox(height: T.s3),
        ],

        // Segmented switch: 自选与持仓 | 全球大盘
        Row(
          children: [
            Expanded(
              child: TerminalChoice(
                label: '自选与持仓',
                selected: _activeTab == _MarketsTab.watchlist,
                onPressed: () =>
                    setState(() => _activeTab = _MarketsTab.watchlist),
              ),
            ),
            const SizedBox(width: T.s2),
            Expanded(
              child: TerminalChoice(
                label: '全球大盘',
                selected: _activeTab == _MarketsTab.global,
                onPressed: () =>
                    setState(() => _activeTab = _MarketsTab.global),
              ),
            ),
          ],
        ),
        const SizedBox(height: T.s3),

        if (_activeTab == _MarketsTab.watchlist)
          ..._buildWatchlistAndHeldSection(
            context,
            heldEntries: heldEntries,
            watchlist: watchlist,
            watchQuotes: watchQuotes,
            selectedId: selectedId,
            isDesktop: isDesktop,
          )
        else
          ..._buildGlobalMarketsSection(
            context,
            quotesAsync: quotesAsync,
            selectedId: selectedId,
            isDesktop: isDesktop,
          ),

        const SizedBox(height: T.s2),
        Text(
          '数据来自${kIsWeb ? '腾讯' : '新浪'}财经公开接口，仅供参考。',
          style: p.label(),
        ),
        const SizedBox(height: T.s4),
      ],
    );
  }

  List<Widget> _buildWatchlistAndHeldSection(
    BuildContext context, {
    required List<_HeldMarketEntry> heldEntries,
    required List<WatchlistItem> watchlist,
    required Map<String, MarketQuote> watchQuotes,
    required String? selectedId,
    required bool isDesktop,
  }) {
    final p = context.palette;
    return [
      // Section A: Exchange-traded held instruments (privacy-safe, no stars)
      Row(
        children: [
          Expanded(
            child: Text(
              '场内持仓 (${heldEntries.length})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.text2,
              ),
            ),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(T.rInput),
            onTap: () => setState(() => _pillMode = _pillMode.next),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.swap_horiz, size: 13, color: p.accent),
                  const SizedBox(width: 4),
                  Text(
                    _pillMode.label,
                    style: p.label(size: 11, color: p.accent),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: T.s2),
      if (heldEntries.isEmpty)
        TerminalCard(
          child: Text(
            '暂无场内持仓，添加股票、ETF 等场内标的后将自动同步行情。',
            style: p.label(size: 12),
          ),
        )
      else
        TerminalCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < heldEntries.length; i++)
                _HeldQuoteRow(
                  entry: heldEntries[i],
                  pillMode: _pillMode,
                  selected: selectedId == 'held:${heldEntries[i].instrumentKey}',
                  showTopBorder: i > 0,
                  onTap: () => _onHeldTap(heldEntries[i], isDesktop: isDesktop),
                  onPillTap: () => setState(() => _pillMode = _pillMode.next),
                ),
            ],
          ),
        ),

      const SizedBox(height: T.s3),

      // Section B: Watchlist (non-held, clean rows, no yellow stars)
      Row(
        children: [
          Expanded(
            child: Text(
              '关注自选 (${watchlist.length})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.text2,
              ),
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => context.push('/markets/search'),
            icon: const Icon(Icons.add, size: 15),
            label: const Text('添加标的'),
          ),
        ],
      ),
      const SizedBox(height: T.s1),
      if (watchlist.isEmpty)
        TerminalCard(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '可搜索并关注尚未持仓的股票或 ETF，跟踪实时行情与 K 线。',
                  style: p.label(size: 12),
                ),
              ),
              const SizedBox(width: T.s2),
              OutlinedButton(
                onPressed: () => context.push('/markets/search'),
                child: const Text('去搜索'),
              ),
            ],
          ),
        )
      else
        TerminalCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < watchlist.length; i++)
                _WatchlistQuoteRow(
                  item: watchlist[i],
                  quote: watchQuotes[watchlist[i].symbol.toLowerCase()],
                  pillMode: _pillMode,
                  selected:
                      selectedId == 'watch:${watchlist[i].symbol.toLowerCase()}',
                  showTopBorder: i > 0,
                  onTap: () => _onWatchTap(
                    watchlist[i],
                    watchQuotes[watchlist[i].symbol.toLowerCase()],
                    isDesktop: isDesktop,
                  ),
                  onPillTap: () => setState(() => _pillMode = _pillMode.next),
                  onRemove: () => _removeWatchlist(watchlist[i]),
                ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildGlobalMarketsSection(
    BuildContext context, {
    required AsyncValue<List<GlobalQuote>> quotesAsync,
    required String? selectedId,
    required bool isDesktop,
  }) {
    return quotesAsync.when(
      data: (list) {
        if (list.isEmpty) {
          return [
            ErrorState(
              message: '行情加载失败，请检查网络后刷新',
              onRetry: () => ref.invalidate(quotesProvider),
            ),
          ];
        }
        final groups = _groupedGlobal(list);
        final tables = [
          for (final name in _groupNames)
            if (groups.containsKey(name) &&
                (_selectedGroup == '全部' || _selectedGroup == name))
              (
                name,
                [
                  for (final q in groups[name]!)
                    QuoteRow(
                      code: q.code,
                      name: q.name,
                      price: q.price,
                      change: q.change,
                      changePct: q.changePct,
                      unit: q.unit,
                      fxSymbol: q.fxSymbol,
                    ),
                ],
              ),
        ];
        return [
          Padding(
            padding: const EdgeInsets.only(bottom: T.s3),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final group in ['全部', ..._groupNames])
                    Padding(
                      padding: const EdgeInsets.only(right: T.s1),
                      child: SizedBox(
                        width: 64,
                        child: TerminalChoice(
                          label: group,
                          selected: _selectedGroup == group,
                          onPressed: () =>
                              setState(() => _selectedGroup = group),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (tables.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: T.s5),
              child: Center(child: Text('该分类暂无行情')),
            )
          else
            for (final (name, rows) in tables)
              QuoteTable(
                group: name,
                rows: rows,
                onQuoteTap: (row) {
                  final match = list.where((q) => q.code == row.code).firstOrNull;
                  if (match != null) {
                    _onGlobalTap(match, isDesktop: isDesktop);
                  } else {
                    _showQuoteDetailSheet(row);
                  }
                },
                sessionLabel: _sessionLabel(name),
                sessionOpen: _sessionOpen(name),
              ),
        ];
      },
      loading: () => const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: T.s5),
          child: Center(child: CircularProgressIndicator()),
        ),
      ],
      error: (_, _) => [
        ErrorState(
          message: '行情加载失败，请检查网络后重试',
          onRetry: () => ref.invalidate(quotesProvider),
        ),
      ],
    );
  }

  _SelectedMarketTarget _targetFromHeld(_HeldMarketEntry e) =>
      _SelectedMarketTarget(
        id: 'held:${e.instrumentKey}',
        title: e.name,
        subtitle: e.symbol,
        badge: e.badge,
        price: e.price,
        currency: e.currency,
        change: e.change,
        changePct: e.changePct,
        unitCost: e.unitCost,
        klineSymbol: e.klineSymbol,
        heldInstrumentKey: e.instrumentKey,
        heldRows: e.holdings,
      );

  _SelectedMarketTarget _targetFromWatch(
    WatchlistItem item,
    MarketQuote? quote,
  ) => _SelectedMarketTarget(
    id: 'watch:${item.symbol.toLowerCase()}',
    title: item.name,
    subtitle: item.symbol.toUpperCase(),
    badge: item.market ?? '自选',
    price: quote?.price ?? 0,
    currency: quote?.currency,
    change: quote?.change,
    changePct: quote?.changePct,
    klineSymbol: _supportsKlineCode(item.symbol) ? item.symbol : null,
    watchlistItem: item,
  );

  _SelectedMarketTarget _targetFromGlobal(GlobalQuote q) =>
      _SelectedMarketTarget(
        id: 'global:${q.code}',
        title: q.name,
        subtitle: q.code,
        badge: q.group,
        price: q.price,
        change: q.change,
        changePct: q.changePct,
        unit: q.unit,
        fxSymbol: q.fxSymbol,
        klineSymbol: _supportsKlineCode(q.code) ? q.code : null,
      );

  void _onHeldTap(_HeldMarketEntry entry, {required bool isDesktop}) {
    if (isDesktop) {
      setState(() => _selectedTarget = _targetFromHeld(entry));
      return;
    }
    if (entry.klineSymbol != null) {
      context.push(
        Uri(
          path: '/markets/kline',
          queryParameters: {'symbol': entry.klineSymbol!, 'name': entry.name},
        ).toString(),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            InstrumentDetailPage(instrumentKey: entry.instrumentKey),
      ),
    );
  }

  void _onWatchTap(
    WatchlistItem item,
    MarketQuote? quote, {
    required bool isDesktop,
  }) {
    if (isDesktop) {
      setState(() => _selectedTarget = _targetFromWatch(item, quote));
      return;
    }
    context.push(
      Uri(
        path: '/markets/kline',
        queryParameters: {'symbol': item.symbol, 'name': item.name},
      ).toString(),
    );
  }

  void _onGlobalTap(GlobalQuote q, {required bool isDesktop}) {
    if (isDesktop) {
      setState(() => _selectedTarget = _targetFromGlobal(q));
      return;
    }
    if (const {'sh000001', 'sz399001', 'sz399006'}.contains(q.code)) {
      context.push(
        Uri(
          path: '/markets/kline',
          queryParameters: {'symbol': q.code},
        ).toString(),
      );
      return;
    }
    _showQuoteDetailSheet(
      QuoteRow(
        code: q.code,
        name: q.name,
        price: q.price,
        change: q.change,
        changePct: q.changePct,
        unit: q.unit,
        fxSymbol: q.fxSymbol,
      ),
    );
  }

  Future<void> _removeWatchlist(WatchlistItem item) async {
    await removeWatchlistSymbol(ref.read(daoProvider), item.symbol);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将 ${item.name} 移出自选')),
    );
  }

  Future<void> _toggleWatchlist(WatchlistItem item) async {
    final added = await toggleWatchlistItem(ref.read(daoProvider), item);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(added ? '已加入关注自选' : '已移出关注自选')),
    );
  }

  Future<void> _refresh({bool showSnack = false}) async {
    if (_refreshing.value) return;
    _refreshing.value = true;
    final source = GlobalQuoteSource();
    try {
      final fresh = await source.fetch();
      if (!mounted) return;
      if (fresh.isNotEmpty) {
        _quotesCache.items = fresh;
        _quotesCache.fetchedAt = DateTime.now();
        ref.invalidate(quotesProvider);
      }
      ref.invalidate(watchlistQuotesProvider);
      if (showSnack) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(fresh.isEmpty ? '未获取到行情数据' : '行情已更新')),
        );
      }
    } catch (_) {
      if (showSnack && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _quotesCache.items != null ? '刷新失败，显示缓存数据' : '行情刷新失败，请稍后重试',
            ),
          ),
        );
      }
    } finally {
      source.close();
      if (mounted) _refreshing.value = false;
    }
  }

  void _showQuoteDetailSheet(QuoteRow r) {
    showModalBottomSheet(
      context: context,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(T.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              r.name,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: context.palette.text1,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              r.code,
              style: context.palette.mono(
                size: 12,
                color: context.palette.text3,
              ),
            ),
            const SizedBox(height: T.s3),
            Text(
              r.fxSymbol != null
                  ? r.price.toStringAsFixed(4)
                  : Formats.num(r.price),
              style: context.palette.mono(size: 26, weight: FontWeight.w700),
            ),
            const SizedBox(height: T.s2),
            DeltaText(
              value: r.changePct,
              text:
                  '${r.changePct >= 0 ? '+' : ''}${Formats.pct(r.changePct)}  '
                  '${r.change >= 0 ? '+' : ''}${Formats.amount(r.change)}',
            ),
            if (r.fxSymbol != null) ...[
              const SizedBox(height: T.s2),
              Text(
                '1 ${r.fxSymbol} = ${r.price.toStringAsFixed(4)} CNY',
                style: context.palette.mono(
                  size: 12,
                  color: context.palette.text2,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MacroBarometerStrip extends StatelessWidget {
  const _MacroBarometerStrip({
    required this.items,
    required this.twoByTwo,
    required this.selectedId,
    required this.onTap,
  });

  final List<GlobalQuote> items;
  final bool twoByTwo;
  final String? selectedId;
  final void Function(GlobalQuote) onTap;

  @override
  Widget build(BuildContext context) {
    Widget buildCard(GlobalQuote q) {
      final p = context.palette;
      final active = selectedId == 'global:${q.code}';
      final changeColor = p.changeColor(q.changePct);
      return InkWell(
        borderRadius: BorderRadius.circular(T.rCard),
        onTap: () => onTap(q),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: active ? p.surface2 : p.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(
              color: active ? p.accent : p.border,
              width: active ? 1.2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      q.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: p.text2,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  q.fxSymbol != null
                      ? q.price.toStringAsFixed(4)
                      : Formats.num(q.price),
                  style: p.mono(
                    size: 15,
                    weight: FontWeight.w700,
                    color: p.text1,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${q.changePct >= 0 ? '+' : ''}${Formats.pct(q.changePct)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: p.mono(
                  size: 11,
                  weight: FontWeight.w600,
                  color: changeColor,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!twoByTwo) {
      return Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: T.s2),
            Expanded(child: buildCard(items[i])),
          ],
        ],
      );
    }

    final firstRow = items.take(2).toList();
    final secondRow = items.skip(2).take(2).toList();
    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < firstRow.length; i++) ...[
              if (i > 0) const SizedBox(width: T.s2),
              Expanded(child: buildCard(firstRow[i])),
            ],
            if (firstRow.length == 1) const Expanded(child: SizedBox()),
          ],
        ),
        if (secondRow.isNotEmpty) ...[
          const SizedBox(height: T.s2),
          Row(
            children: [
              for (var i = 0; i < secondRow.length; i++) ...[
                if (i > 0) const SizedBox(width: T.s2),
                Expanded(child: buildCard(secondRow[i])),
              ],
              if (secondRow.length == 1) const Expanded(child: SizedBox()),
            ],
          ),
        ],
      ],
    );
  }
}

class _HeldQuoteRow extends StatelessWidget {
  const _HeldQuoteRow({
    required this.entry,
    required this.pillMode,
    required this.selected,
    required this.showTopBorder,
    required this.onTap,
    required this.onPillTap,
  });

  final _HeldMarketEntry entry;
  final _ChangePillMode pillMode;
  final bool selected;
  final bool showTopBorder;
  final VoidCallback onTap;
  final VoidCallback onPillTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (pillText, pillVal) = switch (pillMode) {
      _ChangePillMode.pct => (
        entry.changePct == null
            ? '--'
            : '${entry.changePct! >= 0 ? '+' : ''}${Formats.pct(entry.changePct!)}',
        entry.changePct,
      ),
      _ChangePillMode.amount => (
        entry.change == null
            ? '--'
            : '${entry.change! >= 0 ? '+' : ''}${Formats.smartNum(entry.change!)}',
        entry.change,
      ),
      _ChangePillMode.costDistance => (
        entry.costDistancePct == null
            ? '--'
            : '${entry.costDistancePct! >= 0 ? '+' : ''}${Formats.pct(entry.costDistancePct!)}',
        entry.costDistancePct,
      ),
    };
    final pillColor = pillVal == null ? p.text3 : p.changeColor(pillVal);

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? p.surface2 : null,
          border: showTopBorder
              ? Border(top: BorderSide(color: p.borderSoft))
              : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: p.text1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.symbol,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: p.mono(size: 11, color: p.text3),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          entry.badge,
                          style: p.label(size: 10, color: p.text2),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: T.s2),
            SizedBox(
              width: 78,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  entry.price > 0 ? Formats.smartNum(entry.price) : '--',
                  style: p.mono(
                    size: 13.5,
                    weight: FontWeight.w600,
                    color: p.text1,
                  ),
                ),
              ),
            ),
            const SizedBox(width: T.s2),
            InkWell(
              borderRadius: BorderRadius.circular(T.rInput),
              onTap: onPillTap,
              child: Container(
                width: 78,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: pillColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(T.rInput),
                  border: Border.all(color: pillColor.withValues(alpha: 0.35)),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    pillText,
                    style: p.mono(
                      size: 11.5,
                      weight: FontWeight.w600,
                      color: pillColor,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WatchlistQuoteRow extends StatelessWidget {
  const _WatchlistQuoteRow({
    required this.item,
    required this.quote,
    required this.pillMode,
    required this.selected,
    required this.showTopBorder,
    required this.onTap,
    required this.onPillTap,
    required this.onRemove,
  });

  final WatchlistItem item;
  final MarketQuote? quote;
  final _ChangePillMode pillMode;
  final bool selected;
  final bool showTopBorder;
  final VoidCallback onTap;
  final VoidCallback onPillTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final showAmt = pillMode == _ChangePillMode.amount;
    final pillVal = showAmt ? quote?.change : quote?.changePct;
    final pillText = pillVal == null
        ? '--'
        : showAmt
        ? '${pillVal >= 0 ? '+' : ''}${Formats.smartNum(pillVal)}'
        : '${pillVal >= 0 ? '+' : ''}${Formats.pct(pillVal)}';
    final pillColor = pillVal == null ? p.text3 : p.changeColor(pillVal);

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: T.s3, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? p.surface2 : null,
          border: showTopBorder
              ? Border(top: BorderSide(color: p.borderSoft))
              : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: p.text1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.symbol.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: p.mono(size: 11, color: p.text3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: T.s2),
            SizedBox(
              width: 72,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  quote != null && quote!.price > 0
                      ? Formats.smartNum(quote!.price)
                      : '--',
                  style: p.mono(
                    size: 13.5,
                    weight: FontWeight.w600,
                    color: p.text1,
                  ),
                ),
              ),
            ),
            const SizedBox(width: T.s2),
            InkWell(
              borderRadius: BorderRadius.circular(T.rInput),
              onTap: onPillTap,
              child: Container(
                width: 72,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: pillColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(T.rInput),
                  border: Border.all(color: pillColor.withValues(alpha: 0.35)),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    pillText,
                    style: p.mono(
                      size: 11.5,
                      weight: FontWeight.w600,
                      color: pillColor,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '移出自选',
              icon: Icon(Icons.close, size: 16, color: p.text3),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopQuoteDetailPane extends StatelessWidget {
  const _DesktopQuoteDetailPane({
    required this.target,
    required this.watchlist,
    required this.onOpenKline,
    required this.onOpenInstrument,
    required this.onToggleWatchlist,
  });

  final _SelectedMarketTarget? target;
  final List<WatchlistItem> watchlist;
  final void Function(String symbol, String? name) onOpenKline;
  final void Function(String key, String title) onOpenInstrument;
  final void Function(WatchlistItem item) onToggleWatchlist;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = target;
    if (t == null) {
      return TerminalCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: T.s5),
          child: Center(
            child: Text('点击左侧任意标的查看行情详情与 K 线', style: p.label(size: 13)),
          ),
        ),
      );
    }

    final costDist =
        (t.unitCost != null && t.unitCost! > 0 && t.price > 0)
        ? (t.price - t.unitCost!) / t.unitCost!
        : null;
    final inWatchlist =
        t.watchlistItem != null &&
        watchlist.any(
          (e) =>
              e.symbol.toLowerCase() ==
              t.watchlistItem!.symbol.toLowerCase(),
        );

    return ListView(
      children: [
        TerminalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: p.text1,
                                ),
                              ),
                            ),
                            const SizedBox(width: T.s2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: p.surface2,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                t.badge,
                                style: p.label(size: 11, color: p.text2),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          t.subtitle,
                          style: p.mono(size: 12, color: p.text3),
                        ),
                      ],
                    ),
                  ),
                  if (t.watchlistItem != null)
                    OutlinedButton.icon(
                      onPressed: () => onToggleWatchlist(t.watchlistItem!),
                      icon: Icon(
                        inWatchlist
                            ? Icons.check_circle_outline
                            : Icons.add_circle_outline,
                        size: 16,
                      ),
                      label: Text(inWatchlist ? '已关注' : '加自选'),
                    ),
                ],
              ),
              const SizedBox(height: T.s4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    t.price > 0
                        ? (t.fxSymbol != null
                              ? t.price.toStringAsFixed(4)
                              : Formats.smartNum(t.price))
                        : '--',
                    style: p.mono(
                      size: 30,
                      weight: FontWeight.w700,
                      color: p.text1,
                    ),
                  ),
                  if (t.unit != null && t.unit != 'point') ...[
                    const SizedBox(width: T.s2),
                    Text(t.unit!, style: p.label(size: 12)),
                  ],
                  if (t.currency != null && t.fxSymbol == null) ...[
                    const SizedBox(width: T.s2),
                    Text(
                      t.currency!,
                      style: p.mono(size: 12, color: p.text3),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: T.s2),
              if (t.changePct != null)
                DeltaText(
                  value: t.changePct!,
                  text:
                      '今日 ${t.changePct! >= 0 ? '+' : ''}${Formats.pct(t.changePct!)}'
                      '${t.change != null ? '  (${t.change! >= 0 ? '+' : ''}${Formats.smartNum(t.change!)})' : ''}',
                ),
              if (t.fxSymbol != null) ...[
                const SizedBox(height: T.s2),
                Text(
                  '1 ${t.fxSymbol} = ${t.price.toStringAsFixed(4)} CNY',
                  style: p.mono(size: 13, color: p.text2),
                ),
              ],
              if (t.unitCost != null && t.unitCost! > 0) ...[
                const SizedBox(height: T.s3),
                Container(
                  padding: const EdgeInsets.all(T.s3),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(T.rCard),
                    border: Border.all(color: p.borderSoft),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('持仓交易均价', style: p.label(size: 11)),
                            const SizedBox(height: 2),
                            Text(
                              Formats.smartNum(t.unitCost!),
                              style: p.mono(
                                size: 15,
                                weight: FontWeight.w600,
                                color: p.text1,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text('现价距成本', style: p.label(size: 11)),
                            const SizedBox(height: 2),
                            Text(
                              costDist == null
                                  ? '--'
                                  : '${costDist >= 0 ? '+' : ''}${Formats.pct(costDist)}',
                              style: p.mono(
                                size: 15,
                                weight: FontWeight.w700,
                                color: costDist == null
                                    ? p.text3
                                    : p.changeColor(costDist),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: T.s4),
              Wrap(
                spacing: T.s2,
                runSpacing: T.s2,
                children: [
                  if (t.klineSymbol != null)
                    FilledButton.icon(
                      onPressed: () => onOpenKline(t.klineSymbol!, t.title),
                      icon: const Icon(Icons.candlestick_chart_outlined, size: 17),
                      label: const Text('查看日 / 周 / 月 K 线'),
                    ),
                  if (t.heldInstrumentKey != null)
                    OutlinedButton.icon(
                      onPressed: () =>
                          onOpenInstrument(t.heldInstrumentKey!, t.title),
                      icon: const Icon(Icons.pie_chart_outline, size: 17),
                      label: const Text('查看跨账户持仓详情'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
