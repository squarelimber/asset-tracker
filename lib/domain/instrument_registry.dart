import '../core/enums.dart';
import '../core/symbols.dart';
import '../data/database.dart';

/// Pricing model of a canonical [InstrumentRow].
enum PricingMode {
  share('share'),
  balance('balance'),
  debt('debt');

  const PricingMode(this.storageName);
  final String storageName;

  static PricingMode ofAssetType(AssetType type) {
    if (type == AssetType.liability) return PricingMode.debt;
    if (type.isAmountBased) return PricingMode.balance;
    return PricingMode.share;
  }
}

/// Derives the canonical deduplication key for an instrument.
///
/// Market-priced and FX-linked holdings with the same source + normalized
/// symbol share ONE canonical key across all accounts (e.g. `sina:sh518880`
/// held in two brokerages maps to a single instrument), whereas manual,
/// balance-based, and debt holdings stay distinct via [fallbackUuid].
String canonicalInstrumentKey({
  required AssetType assetType,
  required MarketSource marketSource,
  required String? symbol,
  required String currency,
  required String fallbackUuid,
}) {
  final raw = (symbol != null && symbol.trim().isNotEmpty)
      ? symbol.trim()
      : assetType.defaultSymbol;
  if (assetType.isMarketLinked && raw != null && raw.isNotEmpty) {
    final norm = switch (marketSource) {
      MarketSource.sina => normalizeSinaSymbol(raw),
      MarketSource.sge || MarketSource.forex => raw.toUpperCase(),
      _ => raw,
    };
    return '${marketSource.storageName}:$norm';
  }
  if (assetType == AssetType.bankWealth &&
      marketSource == MarketSource.forex &&
      isFxCurrencyCode(raw)) {
    return 'forex:${raw!.trim().toUpperCase()}';
  }
  return 'manual:$fallbackUuid';
}

/// Resolves the canonical group key used by [groupHoldingsByInstrument] and
/// `InstrumentDetailPage` for a single [HoldingRow].
String instrumentKeyForHolding(HoldingRow h) =>
    (h.instrumentUuid != null && h.instrumentUuid!.isNotEmpty)
    ? h.instrumentUuid!
    : _fallbackGroupKey(h);

/// Groups holdings by canonical instrument identity (`instrumentUuid` when
/// linked, falling back to canonical key / holding name for unlinked legacy rows).
Map<String, List<HoldingRow>> groupHoldingsByInstrument(
  Iterable<HoldingRow> holdings,
) {
  final groups = <String, List<HoldingRow>>{};
  for (final h in holdings) {
    final key = instrumentKeyForHolding(h);
    (groups[key] ??= <HoldingRow>[]).add(h);
  }
  return groups;
}

String _fallbackGroupKey(HoldingRow h) {
  final type = AssetType.fromStorage(h.assetType);
  final source = MarketSource.fromStorage(h.marketSource);
  final raw = (h.symbol != null && h.symbol!.trim().isNotEmpty)
      ? h.symbol!.trim()
      : type.defaultSymbol;
  if (type.isMarketLinked && raw != null && raw.isNotEmpty) {
    return canonicalInstrumentKey(
      assetType: type,
      marketSource: source,
      symbol: raw,
      currency: h.currency,
      fallbackUuid: h.uuid ?? 'id:${h.id}',
    );
  }
  return 'name:${h.name}';
}
