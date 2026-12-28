import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/holding_kline.dart';
import '../../../domain/instrument_registry.dart';
import '../../../services/market/kline_source.dart';
import '../../components/error_state.dart';
import '../assets/instrument_detail_page.dart';
import '../markets/kline_page.dart';

/// Compatibility route wrapper for `/holdings/:id` and `/holdings/product`.
///
/// Delegates securities with K-line support to the unified [KlinePage] (which
/// automatically overlays B / S / T trade markers and holding summary) and
/// non-K-line holdings to [InstrumentDetailPage].
class HoldingKlinePage extends ConsumerWidget {
  const HoldingKlinePage({super.key, required this.holdingId, this.source})
    : _groupIds = const [];

  const HoldingKlinePage.group({super.key, required List<int> holdingIds})
    : holdingId = null,
      _groupIds = holdingIds,
      source = null;

  final int? holdingId;
  final List<int> _groupIds;
  final KlineSource? source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final holdings = ref.watch(holdingsProvider);
    return holdings.when(
      loading: () => _page(const Center(child: CircularProgressIndicator())),
      error: (_, _) => _page(
        ErrorState(
          message: '持仓加载失败，请重试',
          onRetry: () => ref.invalidate(holdingsProvider),
        ),
      ),
      data: (list) {
        final ids = {?holdingId, ..._groupIds};
        final matching = list
            .where((holding) => ids.contains(holding.id))
            .toList();
        if (matching.isEmpty) {
          return _page(const Center(child: Text('持仓不存在或已删除')));
        }
        final primary = matching.first;
        final symbol = matching
            .map(klineSymbolForHolding)
            .whereType<String>()
            .firstOrNull;
        if (symbol != null) {
          return KlinePage(
            initialSymbol: symbol,
            initialName: primary.name,
            initialHoldingId: matching.length == 1 ? primary.id : null,
            source: source,
          );
        }
        return InstrumentDetailPage(
          instrumentKey: instrumentKeyForHolding(primary),
        );
      },
    );
  }

  Widget _page(Widget body) => Scaffold(
    appBar: AppBar(title: const Text('持仓详情')),
    body: body,
  );
}
