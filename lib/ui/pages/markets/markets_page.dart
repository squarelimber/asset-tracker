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
import '../../../core/market_session.dart';
import '../../../core/responsive.dart';
import '../../../core/symbols.dart';
import '../../../data/database.dart';
import '../../../domain/holding_kline.dart';
import '../../../services/market/global_quote_source.dart';
import '../../../services/market/kline_source.dart';
import '../../../services/market/market_data_source.dart';
import '../../components/delta_text.dart';
import '../../components/error_state.dart';
import '../../components/key_shortcuts.dart';
import '../../components/overview_app_bar_actions.dart';
import '../../components/quote_table.dart';
import '../../components/terminal_card.dart';
import '../../components/terminal_choice.dart';
import '../../tokens.dart';
import '../assets/instrument_detail_page.dart';
import 'markets_widgets.dart';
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

String? _klineSymbolForHolding(HoldingRow h) => klineSymbolForHolding(h);

bool _supportsKlineCode(String code) => supportsKlineSymbol(code);

class MarketsPage extends ConsumerStatefulWidget {
  const MarketsPage({super.key});

  @override
  ConsumerState<MarketsPage> createState() => _MarketsPageState();
}

class _MarketsPageState extends ConsumerState<MarketsPage> {
  final _refreshing = ValueNotifier<bool>(false);
  _MarketsTab _activeTab = _MarketsTab.watchlist;
  String _selectedGroup = '全部';
  ChangePillMode _pillMode = ChangePillMode.pct;
  String? _selectedTargetId;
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

  List<HeldMarketEntry> _buildHeldEntries(
    Map<String, List<HoldingRow>> groups,
    Map<String, PriceCacheRow> priceCache,
    Map<int, double> tradeCosts,
  ) {
    final entries = <HeldMarketEntry>[];
    for (final entry in groups.entries) {
      final active = entry.value
          .where((h) => !h.archived && h.quantity > 0)
          .toList();
      if (active.isEmpty) continue;
      final first = active.first;
      if (!_isExchangeTradedHolding(first)) continue;
      final type = AssetType.fromStorage(first.assetType);

      final cached = cachedQuoteForHolding(priceCache, first);
      final price = cached != null && cached.price > 0
          ? cached.price
          : (first.latestPrice > 0 ? first.latestPrice : first.costPrice);
      final isTodayQuote =
          cached != null &&
          quoteObservationIsToday(
            DateTime.now(),
            fetchedAt: cached.fetchedAt,
            quoteDate: cached.quoteDate,
            source: MarketSource.fromStorage(first.marketSource),
            symbol: first.symbol ?? cached.symbol,
            currency: first.currency,
          );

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
        HeldMarketEntry(
          instrumentKey: entry.key,
          name: first.name,
          symbol: sym,
          klineSymbol: _klineSymbolForHolding(first),
          badge: type.label,
          currency: first.currency,
          price: price,
          change: isTodayQuote ? cached.change : null,
          changePct: isTodayQuote ? cached.changePct : null,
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
    final hidden = ref.watch(hideAmountsProvider);

    final selected =
        _resolveSelectedTarget(
          _selectedTargetId,
          heldEntries: heldEntries,
          watchlist: watchlist,
          watchQuotes: watchQuotes,
          globalQuotes: allGlobalQuotes,
        ) ??
        _defaultDesktopTarget(heldEntries, watchlist, watchQuotes, macroItems);

    return KeyShortcuts(
      onKeyDown: (key) {
        if (key == LogicalKeyboardKey.keyR) _refresh(showSnack: true);
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('行情'),
          actions: const [OverviewAppBarActions()],
        ),
        body: isDesktop
            ? ResponsiveShell(
                padding: const EdgeInsets.all(T.s5),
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
                      child: DesktopQuoteDetailPane(
                        target: selected,
                        watchlist: watchlist,
                        hidden: hidden,
                        onOpenKline: (symbol, name) => context.push(
                          Uri(
                            path: '/markets/kline',
                            queryParameters: name == null
                                ? {'symbol': symbol}
                                : {'symbol': symbol, 'name': name},
                          ).toString(),
                        ),
                        onOpenInstrument: (key, _) {
                          final router = GoRouter.maybeOf(context);
                          if (router != null) {
                            router.push(
                              Uri(
                                path: '/instrument',
                                queryParameters: {'key': key},
                              ).toString(),
                            );
                            return;
                          }
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  InstrumentDetailPage(instrumentKey: key),
                            ),
                          );
                        },
                        onToggleWatchlist: _toggleWatchlist,
                      ),
                    ),
                  ],
                ),
              )
            : ResponsiveShell(
                padding: EdgeInsets.all(
                  Responsive.isPhone(context) ? T.s3 : T.s5,
                ),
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

  SelectedMarketTarget? _defaultDesktopTarget(
    List<HeldMarketEntry> held,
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
    required List<HeldMarketEntry> heldEntries,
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
              ],
            ),
          ),
        ),
        const SizedBox(height: T.s3),
        if (macroItems.isNotEmpty) ...[
          MacroBarometerStrip(
            items: macroItems,
            twoByTwo: compactMacro,
            selectedId: selectedId,
            onTap: (q) => _onGlobalTap(q, isDesktop: isDesktop),
          ),
          const SizedBox(height: T.s3),
        ],
        // Unified SegmentedButton matching Assets & Review tabs
        SegmentedButton<_MarketsTab>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment<_MarketsTab>(
              value: _MarketsTab.watchlist,
              label: Text('自选与持仓'),
            ),
            ButtonSegment<_MarketsTab>(
              value: _MarketsTab.global,
              label: Text('全球大盘'),
            ),
          ],
          selected: {_activeTab},
          onSelectionChanged: (s) => setState(() => _activeTab = s.first),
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
            isDesktop: isDesktop,
          ),
        const SizedBox(height: T.s2),
        Text(
          '数据来自${kIsWeb ? '腾讯' : '新浪'}财经公开接口，仅供参考。',
          style: p.label(size: 11),
        ),
        const SizedBox(height: T.s4),
      ],
    );
  }

  List<Widget> _buildWatchlistAndHeldSection(
    BuildContext context, {
    required List<HeldMarketEntry> heldEntries,
    required List<WatchlistItem> watchlist,
    required Map<String, MarketQuote> watchQuotes,
    required String? selectedId,
    required bool isDesktop,
  }) {
    final p = context.palette;
    return [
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
                HeldQuoteRow(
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
                WatchlistQuoteRow(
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
                  final match =
                      list.where((q) => q.code == row.code).firstOrNull;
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

  SelectedMarketTarget _targetFromHeld(HeldMarketEntry e) =>
      SelectedMarketTarget(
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

  SelectedMarketTarget _targetFromWatch(
    WatchlistItem item,
    MarketQuote? quote,
  ) => SelectedMarketTarget(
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

  SelectedMarketTarget _targetFromGlobal(GlobalQuote q) =>
      SelectedMarketTarget(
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

  SelectedMarketTarget? _resolveSelectedTarget(
    String? id, {
    required List<HeldMarketEntry> heldEntries,
    required List<WatchlistItem> watchlist,
    required Map<String, MarketQuote> watchQuotes,
    required List<GlobalQuote> globalQuotes,
  }) {
    if (id == null) return null;
    if (id.startsWith('held:')) {
      final key = id.substring(5);
      for (final e in heldEntries) {
        if (e.instrumentKey == key) return _targetFromHeld(e);
      }
      return null;
    }
    if (id.startsWith('watch:')) {
      final sym = id.substring(6);
      for (final item in watchlist) {
        if (item.symbol.toLowerCase() == sym) {
          return _targetFromWatch(item, watchQuotes[sym]);
        }
      }
      return null;
    }
    if (id.startsWith('global:')) {
      final code = id.substring(7);
      for (final q in globalQuotes) {
        if (q.code == code) return _targetFromGlobal(q);
      }
      return null;
    }
    return null;
  }

  void _onHeldTap(HeldMarketEntry entry, {required bool isDesktop}) {
    if (isDesktop) {
      setState(() => _selectedTargetId = 'held:${entry.instrumentKey}');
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
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.push(
        Uri(
          path: '/instrument',
          queryParameters: {'key': entry.instrumentKey},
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
      setState(() => _selectedTargetId = 'watch:${item.symbol.toLowerCase()}');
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
      setState(() => _selectedTargetId = 'global:${q.code}');
      return;
    }
    if (_supportsKlineCode(q.code)) {
      context.push(
        Uri(
          path: '/markets/kline',
          queryParameters: {'symbol': q.code, 'name': q.name},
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
