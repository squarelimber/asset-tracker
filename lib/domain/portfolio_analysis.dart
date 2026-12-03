import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../core/enums.dart';
import '../core/nav_history.dart';
import '../core/symbols.dart';
import '../data/database.dart';
import 'portfolio_calculator.dart';

typedef AnalysisJson = Map<String, dynamic>;

/// Only the allowlisted payload crosses the device boundary. The change
/// fingerprint (which also detects same-weight changes) stays on the device.
class AnalysisSnapshot {
  AnalysisSnapshot(
    this.rows,
    this.codes,
    this.warnings,
    this.quoteDate,
    this.fingerprint,
    this.hasAssets,
    this.missingFx, {
    this.reportContext = const {},
  });

  final List<AnalysisJson> rows;
  final List<String> codes;
  final List<String> warnings;
  final String? quoteDate;
  final String fingerprint;
  final bool hasAssets;
  final bool missingFx;
  final AnalysisJson reportContext;

  factory AnalysisSnapshot.fromLedger(
    List<HoldingRow> holdings,
    Map<String, double> rates,
    Map<String, PriceCacheRow> quotes,
    Map<AssetCategory, double> targets,
    DateTime now,
  ) {
    final summary = const PortfolioCalculator().compute(
      holdings,
      cnyRates: rates,
    );
    final values = {
      for (final b in summary.categoryBreakdown) b.category: b.marketValue,
    };
    final rows = [
      for (final c in AssetCategory.values)
        if ((values[c] ?? 0) != 0 || (targets[c] ?? 0) != 0)
          <String, dynamic>{
            'id': c.storageName,
            'weight': summary.totalAssets > 0
                ? double.parse(
                    ((values[c] ?? 0) / summary.totalAssets * 100)
                        .toStringAsFixed(2),
                  )
                : 0.0,
            'target': targets[c] ?? 0.0,
          },
    ];
    final valuesByCode = <String, double>{};
    final dates = <String>[];
    var unknownDate = false;
    final active = holdings.where((h) => h.quantity > 0).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    for (final h in active) {
      final t = AssetType.fromStorage(h.assetType);
      final raw = h.symbol?.toLowerCase().trim() ?? '';
      final id = RegExp(r'^(?:sh|sz|bj)?(\d{6})$').firstMatch(raw)?[1];
      if (id != null &&
          [AssetType.stock, AssetType.etf, AssetType.mutualFund].contains(t)) {
        final key = t == AssetType.stock ? 'stock:$id' : 'fund:$id';
        final value =
            h.quantity * h.latestPrice * (valueRateOfOrNull(h, rates) ?? 0);
        valuesByCode.update(
          key,
          (previous) => previous + value,
          ifAbsent: () => value,
        );
      }
      if (t.isAmountBased || t == AssetType.liability) continue;
      final navDates = decodeNavHistory(h.manualNavHistory).keys.toList()
        ..sort();
      final observed =
          cachedQuoteForHolding(quotes, h)?.quoteDate ??
          (navDates.isEmpty ? null : navDates.last);
      final observedDate = DateTime.tryParse(observed ?? '');
      if (observedDate == null ||
          observedDate.isAfter(now) ||
          h.latestPrice <= 0) {
        unknownDate = true;
      } else {
        dates.add(observed!);
      }
    }
    dates.sort();
    final oldest = dates.firstOrNull;
    final missing = summary.missingCurrencies.toList()..sort();
    final warnings = [
      if (missing.isNotEmpty) '缺少 ${missing.join('、')} 汇率，占比仅含可折算资产。',
      if (unknownDate) '部分持仓缺少可核实的价格或报价日期。',
      if (oldest != null && now.difference(DateTime.parse(oldest)).inDays > 3)
        '部分持仓使用三天以前的报价。',
    ];
    final sortedCodes = valuesByCode.keys.toList()
      ..sort((a, b) {
        final byValue = valuesByCode[b]!.compareTo(valuesByCode[a]!);
        return byValue == 0 ? a.compareTo(b) : byValue;
      });
    final fingerprint = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              for (final h in active)
                [
                  h.id,
                  h.assetType,
                  h.symbol,
                  h.quantity,
                  h.latestPrice,
                  h.currency,
                  h.categoryOverride,
                ],
              rows,
              sortedCodes,
              oldest,
              warnings,
            ]),
          ),
        )
        .toString();
    return AnalysisSnapshot(
      rows,
      sortedCodes,
      warnings,
      oldest,
      fingerprint,
      summary.totalAssets > 0,
      missing.isNotEmpty,
    );
  }

  AnalysisJson payload(bool useTargets) => {
    'metrics': [
      for (final row in rows)
        if (row['weight'] != 0 || (useTargets && !missingFx))
          {
            'id': row['id'],
            'weight': row['weight'],
            if (useTargets && !missingFx) 'target': row['target'],
          },
    ],
    'codes': codes,
    'limited': warnings.isNotEmpty,
    if (reportContext.isNotEmpty)
      'report': {
        for (final entry in reportContext.entries)
          if (!entry.key.startsWith('local')) entry.key: entry.value,
      },
  };
}

class AnalysisReport {
  AnalysisReport(this.json);
  final AnalysisJson json;
  String get fingerprint => json['fingerprint'] as String;
  DateTime get generated =>
      DateTime.parse(json['generatedAt'] as String).toLocal();
  List<AnalysisJson> entries(String key) =>
      (json[key] as List).cast<AnalysisJson>();

  static AnalysisReport? read(String? raw) {
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as AnalysisJson;
      if (![1, 2].contains(m['version']) ||
          m['fingerprint'] is! String ||
          DateTime.tryParse(m['generatedAt'] as String) == null ||
          DateTime.tryParse(m['newsAt'] as String) == null) {
        return null;
      }
      for (final key in ['metrics', 'insights', 'news']) {
        if (m[key] is! List ||
            !(m[key] as List).every((v) => v is AnalysisJson)) {
          return null;
        }
      }
      for (final r in m['metrics']) {
        if (AssetCategory.fromStorageOrNull(r['id']) == null ||
            r['weight'] is! num ||
            (r.containsKey('target') && r['target'] is! num)) {
          return null;
        }
      }
      if ((m['news'] as List).length > 3 ||
          (m['insights'] as List).isEmpty ||
          (m['insights'] as List).length > 3) {
        return null;
      }
      for (final n in m['news']) {
        if ([
              'title',
              'source',
              'published',
              'url',
              'relation',
              'id',
            ].any((k) => n[k] is! String) ||
            DateTime.tryParse(n['published']) == null ||
            Uri.tryParse(n['url'])?.scheme != 'https') {
          return null;
        }
      }
      final ids = {
        for (final r in [...m['metrics'], ...m['news']]) r['id'],
        if (m['version'] == 2)
          for (final fact in m['context']['facts']) fact['id'],
      };
      for (final i in m['insights']) {
        if (i['text'] is! String ||
            i['ref'] is! String ||
            !ids.contains(i['ref'])) {
          return null;
        }
      }
      if (m['warnings'] is! List ||
          !(m['warnings'] as List).every((v) => v is String) ||
          m['newsStatus'] is! String ||
          (m['quoteDate'] != null && m['quoteDate'] is! String)) {
        return null;
      }
      if (m['version'] == 2) {
        final sections = m['sections'];
        if (sections is! List ||
            sections.length != 6 ||
            m['context'] is! AnalysisJson) {
          return null;
        }
        const keys = [
          'summary',
          'performance',
          'holdings',
          'market',
          'actions',
          'watch',
        ];
        final refs = {
          ...ids,
          for (final f in m['context']['facts'] as List) f['id'],
        };
        for (var index = 0; index < keys.length; index++) {
          final section = sections[index];
          if (section is! Map ||
              section['id'] != keys[index] ||
              section['items'] is! List ||
              (section['items'] as List).isEmpty) {
            return null;
          }
          for (final item in section['items']) {
            if (item is! Map ||
                item['text'] is! String ||
                item['refs'] is! List ||
                (item['refs'] as List).isEmpty ||
                !(item['refs'] as List).every(refs.contains)) {
              return null;
            }
          }
        }
      }
      return AnalysisReport(m);
    } catch (_) {
      return null;
    }
  }
}
