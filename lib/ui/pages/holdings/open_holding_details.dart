import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../domain/instrument_registry.dart';
import '../assets/instrument_detail_page.dart';
import 'holding_kline_page.dart';

Future<void> openHoldingDetails(BuildContext context, int holdingId) =>
    openProductDetails(context, [holdingId]);

Future<void> openProductDetails(
  BuildContext context,
  List<int> holdingIds,
) async {
  final ids = holdingIds.toSet().toList();
  if (ids.isEmpty) return;
  final router = GoRouter.maybeOf(context);

  // Resolve the canonical instrument key so all holding detail entries land on
  // the unified InstrumentDetailPage (instead of the legacy sheet/K-line page).
  String? instrumentKey;
  if (context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
      null) {
    final container = ProviderScope.containerOf(context, listen: false);
    final holdings = container.read(holdingsProvider).valueOrNull;
    if (holdings != null) {
      for (final id in ids) {
        final match = holdings.where((h) => h.id == id).firstOrNull;
        if (match != null) {
          instrumentKey = instrumentKeyForHolding(match);
          break;
        }
      }
    }
  }

  if (instrumentKey != null) {
    final path = Uri(
      path: '/instrument',
      queryParameters: {'key': instrumentKey},
    ).toString();
    if (router != null) {
      if (router.state.uri.toString() == path) {
        if (ModalRoute.of(context) is PopupRoute) {
          await Navigator.of(context).maybePop();
        }
        return;
      }
      await router.push<void>(path);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => InstrumentDetailPage(instrumentKey: instrumentKey!),
      ),
    );
    return;
  }

  // Fallback for deep links or before holdingsProvider emits.
  if (router == null) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => HoldingKlinePage.group(holdingIds: ids),
      ),
    );
    return;
  }
  final path = ids.length == 1
      ? '/holdings/${ids.single}'
      : Uri(
          path: '/holdings/product',
          queryParameters: {'ids': ids.join(',')},
        ).toString();
  if (router.state.uri.toString() == path) {
    if (ModalRoute.of(context) is PopupRoute) {
      await Navigator.of(context).maybePop();
    }
    return;
  }
  await router.push<void>(path);
}
