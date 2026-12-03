import 'dart:convert';
import 'package:crypto/crypto.dart';

import '../core/enums.dart';
import '../core/formats.dart';
import '../core/symbols.dart';
import '../data/database.dart';
import 'daily_earnings.dart';
import 'earnings_breakdown.dart';
import 'holding_category.dart';
import 'holding_valuation.dart';
import 'portfolio_analysis.dart';
import 'portfolio_calculator.dart';
import 'range_stats.dart';
import 'risk_metrics.dart';

typedef InvestmentQuery = ({
  int? account,
  int months,
  String purpose,
  int years,
  int cashNeed,
  int loss,
});

const reportSections = <String, String>{
  'summary': '核心判断',
  'performance': '表现与归因',
  'holdings': '持仓与配置',
  'market': '市场与新闻',
  'actions': '调整方案',
  'watch': '后续观察',
};

String _number(double value) => value.toStringAsFixed(2);

String exportInvestmentReport(AnalysisReport report) {
  final data = report.json;
  final metrics = report.entries('metrics');
  final news = report.entries('news');
  final facts = data['version'] == 2
      ? (data['context']['facts'] as List).cast<AnalysisJson>()
      : <AnalysisJson>[];
  final refs = <String, String>{
    for (final m in metrics)
      m['id']:
          '${AssetCategory.fromStorageOrNull(m['id'])!.label} ${(m['weight'] as num).toStringAsFixed(2)}%'
          "${m['target'] is num ? '；目标 ${(m['target'] as num).toStringAsFixed(2)}%' : ''}",
    for (final f in facts) f['id']: '${f['label']} · ${f['value']}',
    for (final n in news)
      n['id']: '${n['title']} · ${n['source']} · ${n['url']}',
  };
  final lines = <String>[
    '投资分析报告',
    '生成时间 · ${data['generatedAt']}',
    "可核实报价日 · ${data['quoteDate'] ?? '待核实'}",
    '资讯检查时间 · ${data['newsAt']}',
    for (final warning in data['warnings']) '数据提示 · $warning',
    '',
  ];
  if (data['version'] == 2) {
    for (final f in facts.where((f) => ['G1', 'D1', 'D2'].contains(f['id']))) {
      lines.add('${f['label']} · ${f['value']}');
    }
    for (final section in data['sections']) {
      lines.addAll(['', '【${reportSections[section['id']]}】']);
      for (final item in section['items']) {
        lines.add(item['text']);
        for (final id in item['refs']) {
          lines.add('依据 · ${refs[id]}');
        }
      }
    }
    lines.addAll(['', '【本地配置模拟】']);
    for (final s in allocationScenarios(
      metrics,
      (data['warnings'] as List).isEmpty,
    )) {
      lines.addAll([s['title'], s['condition']]);
      final weights = s['weights'] as Map;
      for (final m in metrics) {
        lines.add(
          '${AssetCategory.fromStorageOrNull(m['id'])!.label}：${(m['weight'] as num).toStringAsFixed(2)}% → ${(weights[m['id']] as num).toStringAsFixed(2)}%',
        );
      }
      lines.add(s['cost']);
    }
  } else {
    for (final i in report.entries('insights')) {
      lines.addAll([i['text'], '依据 · ${refs[i['ref']]}']);
    }
  }
  lines.addAll(['', '【资讯来源】', data['newsStatus']]);
  if (news.isEmpty) lines.add('已检查来源未返回可核实的持仓相关新闻。');
  for (final n in news) {
    lines.addAll([
      n['title'],
      '${n['source']} · ${n['published']}',
      n['relation'],
      n['url'],
      if (n['disclosure'] is String) '关联披露 · ${n['disclosure']}',
      '',
    ]);
  }
  return lines.join('\n');
}

AnalysisSnapshot investmentSnapshot({
  required List<HoldingRow> holdings,
  required Map<String, double> rates,
  required Map<String, PriceCacheRow> quotes,
  required Map<AssetCategory, double> targets,
  required List<SnapshotRow> history,
  required List<TransactionRow> transactions,
  required InvestmentQuery query,
  required bool historyPending,
  required double riskFree,
  required DateTime now,
}) {
  final selected = holdings
      .where((h) => query.account == null || h.accountId == query.account)
      .toList();
  final base = AnalysisSnapshot.fromLedger(
    selected,
    rates,
    quotes,
    targets,
    now,
  );
  final summary = const PortfolioCalculator().compute(
    selected,
    cnyRates: rates,
  );
  final warnings = [...base.warnings];
  final range = query.months == 1
      ? RangeOption.month1
      : query.months == 3
      ? RangeOption.month3
      : RangeOption.year1;
  final from = todayKey(range.startDate(now)!);
  final to = todayKey(now);
  final ordered =
      history
          .where((s) => s.currency == 'CNY' && s.date.compareTo(to) <= 0)
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
  final window = ordered.where((s) => s.date.compareTo(from) >= 0).toList();
  final ids = {
    for (final h in selected) h.id,
    if (query.account != null)
      for (final t in transactions)
        if (t.accountId == query.account && t.holdingId != null) t.holdingId!,
  };
  final selectedById = {for (final h in selected) h.id: h};
  final facts = <AnalysisJson>[];
  void fact(String id, String label, String value) =>
      facts.add({'id': id, 'label': label, 'value': value});
  const purposes = {'growth': '长期增值', 'income': '稳健收益', 'reserve': '备用资金'};
  fact(
    'G1',
    '投资目标',
    '${purposes[query.purpose]}；计划持有 ${query.years} 年；近期用钱需求占资产 ${query.cashNeed}%；可接受阶段亏损 ${query.loss}%',
  );
  fact(
    'D1',
    '数据范围',
    '${query.account == null ? '整个组合' : '所选账户'}；近 ${query.months} 个月；请求区间 $from 至 $to',
  );
  fact('D2', '分析边界', '基金穿透与重叠持仓数据待核实；新闻为近七天已收录的报道，宏观及行业覆盖有限。');
  if (summary.totalAssets > 0) {
    fact(
      'B1',
      '负债占资产比例',
      '${_number(summary.totalLiabilities / summary.totalAssets * 100)}%',
    );
    final cash = summary.categoryBreakdown
        .where((b) => b.category == AssetCategory.cash)
        .firstOrNull;
    fact(
      'C1',
      '现金类占比与用钱需求',
      '现金类 ${_number((cash?.marketValue ?? 0) / summary.totalAssets * 100)}%；近期用钱需求 ${query.cashNeed}%',
    );
    final positions = selected
        .where(
          (h) =>
              h.quantity > 0 &&
              AssetType.fromStorage(h.assetType) != AssetType.liability,
        )
        .toList();
    double value(HoldingRow h) {
      final type = AssetType.fromStorage(h.assetType);
      return h.quantity *
          (type.isAmountBased ? 1 : h.latestPrice) *
          (valueRateOfOrNull(h, rates) ?? 0);
    }

    positions.sort((a, b) => value(b).compareTo(value(a)));
    final grouped = <String, double>{};
    for (final h in positions) {
      final key = holdingQuoteCacheKey(h) ?? 'manual:${h.id}';
      grouped.update(key, (v) => v + value(h), ifAbsent: () => value(h));
    }
    final concentration = grouped.values.toList()
      ..sort((a, b) => b.compareTo(a));
    fact(
      'H0',
      '产品集中度',
      '最大产品 ${_number((concentration.firstOrNull ?? 0) / summary.totalAssets * 100)}%；前五个产品 ${_number(concentration.take(5).fold(0.0, (a, b) => a + b) / summary.totalAssets * 100)}%',
    );
    for (final h in positions.take(20)) {
      final type = AssetType.fromStorage(h.assetType);
      final symbol = h.symbol?.trim() ?? '';
      fact(
        'H${h.id}',
        '${type.label}${symbol.isEmpty ? '' : ' · $symbol'}',
        '占所选资产 ${_number(value(h) / summary.totalAssets * 100)}%；配置类别 ${effectiveCategoryOf(h).label}；币种 ${h.currency}',
      );
    }
    if (positions.length > 20) warnings.add('逐只持仓详情展示市值最高的二十项，其余仍计入组合占比。');
  }
  final contributions = <int, double>{};
  var verified = window.length >= 2 && !historyPending;
  for (var i = 1; i < window.length && verified; i++) {
    final breakdown = earningsBreakdownOf(
      ordered,
      window[i].date,
      transactions: transactions,
    );
    if (!breakdown.verified || breakdown.baselineDate != window[i - 1].date) {
      verified = false;
      break;
    }
    for (final row in breakdown.rows) {
      if (query.account == null || ids.contains(row.holdingId)) {
        contributions.update(
          row.holdingId,
          (v) => v + row.profit,
          ifAbsent: () => row.profit,
        );
      }
    }
  }
  if (verified) {
    final baseline = snapshotHoldingValues(window.first);
    final opening = query.account == null
        ? window.first.totalValue + window.first.liabilities
        : baseline
              ?.where((v) => ids.contains(v.holdingId) && !v.liability)
              .fold<double>(0, (a, b) => a + b.value);
    if (opening == null || opening <= 0) {
      verified = false;
    } else {
      final profit = contributions.values.fold(0.0, (a, b) => a + b);
      fact(
        'P1',
        '区间收益与归因口径',
        '实际覆盖 ${window.first.date} 至 ${window.last.date}；收益相对期初资产 ${_number(profit / opening * 100)}%；已剔除本金进出，属于期初资产口径的收益估算。',
      );
      final sorted = contributions.entries.toList()
        ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
      for (final e in sorted.take(10)) {
        final h = selectedById[e.key];
        final name = h == null
            ? '历史产品'
            : '${AssetType.fromStorage(h.assetType).label} ${h.symbol ?? ''}';
        final points = e.value / opening * 100;
        facts.add({
          'id': 'P${e.key + 10}',
          'label': name,
          'value': '对区间收益贡献 ${_number(points)} 个百分点',
          'contributionPercentagePoints': points,
        });
      }
    }
  }
  if (!verified) {
    fact(
      'P1',
      '区间收益待核对',
      historyPending ? '历史重建尚未完成，本次不提供收益归因。' : '历史快照或产品归因不足，当前无法核实完整区间收益。',
    );
  }
  if (query.account == null && verified) {
    final estimate = estimateRiskMetrics(
      window,
      transactions,
      annualRiskFreeRate: riskFree,
      now: now,
    );
    fact(
      'R1',
      '风险估算',
      '有效连续日收益样本 ${estimate.sampleCount}；覆盖 ${estimate.startDate ?? '未知'} 至 ${estimate.endDate ?? '未知'}；'
          '年化波动 ${estimate.annualizedVolatility == null ? '待核实' : '${_number(estimate.annualizedVolatility! * 100)}%'}；'
          '夏普 ${estimate.sharpe == null ? '待核实' : _number(estimate.sharpe!)}；'
          '年化无风险利率 ${_number(riskFree * 100)}%；${estimate.unavailableReason ?? estimate.interruptionReason ?? '历史平滑及资金流估算会影响结果。'}',
    );
    final drawdown = estimatedDrawdown(
      window,
      estimate.startDate,
      estimate.endDate,
    );
    fact(
      'R2',
      '资金流调整后的回撤估算',
      drawdown == null
          ? '有效风险序列不足，最大回撤待核实。'
          : '有效连续风险区间内最大回撤约 ${_number(drawdown * 100)}%；按日末资金流假设估算，历史平滑可能低估波动。',
    );
  } else {
    fact(
      'R1',
      '风险指标待核实',
      query.account == null ? '需先核对历史快照。' : '所选账户缺少独立、连续且可核验的风险序列。',
    );
    fact('R2', '最大回撤待核实', '需要独立、连续且可核验的风险序列。');
  }
  fact('R3', '汇率归因待核实', '历史汇率拆分数据不足，汇率收益贡献待核实。');
  final context = <String, dynamic>{
    'localAccountId': query.account,
    'periodMonths': query.months,
    'scope': query.account == null ? 'portfolio' : 'account',
    'goal': {
      'purpose': query.purpose,
      'years': query.years,
      'cashNeed': query.cashNeed,
      'loss': query.loss,
    },
    'facts': facts,
  };
  final fingerprint = sha256
      .convert(
        utf8.encode(
          jsonEncode([base.fingerprint, query.toString(), context, warnings]),
        ),
      )
      .toString();
  return AnalysisSnapshot(
    base.rows,
    base.codes,
    warnings,
    base.quoteDate,
    fingerprint,
    base.hasAssets,
    base.missingFx,
    reportContext: context,
  );
}

/// Match the validated uninterrupted interval returned by the risk estimator.
double? estimatedDrawdown(List<SnapshotRow> history, String? from, String? to) {
  if (from == null || to == null) return null;
  final window =
      history
          .where(
            (s) => s.date.compareTo(from) >= 0 && s.date.compareTo(to) <= 0,
          )
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));
  if (window.length < 2) return null;
  var index = 1.0, peak = 1.0, largest = 0.0;
  for (var i = 1; i < window.length; i++) {
    final assets = window[i - 1].totalValue + window[i - 1].liabilities;
    if (assets <= 0 || nextSnapshotDate(window[i - 1].date) != window[i].date) {
      return null;
    }
    final rate =
        (snapshotAssetProfit(window[i]) - snapshotAssetProfit(window[i - 1])) /
        assets;
    if (!rate.isFinite || rate < -1) return null;
    index *= 1 + rate;
    if (index > peak) peak = index;
    final drawdown = 1 - index / peak;
    if (drawdown > largest) largest = drawdown;
  }
  return largest;
}

List<AnalysisJson> allocationScenarios(
  List<AnalysisJson> metrics,
  bool allowed,
) {
  final current = {
    for (final m in metrics) m['id'] as String: (m['weight'] as num).toDouble(),
  };
  final result = <AnalysisJson>[
    {
      'id': 'hold',
      'title': '维持当前配置',
      'weights': current,
      'condition': '当前配置符合资金安排，或仍需补齐数据时可继续观察。',
      'cost': '保留当前风险暴露。',
    },
  ];
  if (!allowed ||
      metrics.any((m) => m['target'] is! num) ||
      ((current.values.fold(0.0, (a, b) => a + b)) - 100).abs() > 0.2) {
    return result;
  }
  final total = metrics.fold<double>(
    0,
    (a, m) => a + (m['target'] as num).toDouble(),
  );
  if ((total - 100).abs() > 0.01) return result;
  final gaps = {
    for (final m in metrics)
      m['id'] as String:
          ((m['target'] as num).toDouble() - (m['weight'] as num).toDouble())
              .clamp(0.0, 100.0),
  };
  final gapTotal = gaps.values.fold(0.0, (a, b) => a + b);
  if (gapTotal > 0.01) {
    result.add({
      'id': 'new_cash',
      'title': '新增相当于当前资产 10% 的资金',
      'weights': {
        for (final id in current.keys)
          id: (current[id]! + 10 * gaps[id]! / gapTotal) / 1.1,
      },
      'condition': '未来有可投资资金时，按当前低配缺口比例投入。',
      'cost': '新增资金也会承担市场波动；未计申购费。',
    });
  }
  result.add({
    'id': 'rebalance',
    'title': '按目标主动再平衡',
    'weights': {for (final m in metrics) m['id']: m['target']},
    'condition': '已确认目标且资金可调配时，比较各类别调整幅度。',
    'cost': '需核实交易费、税费、赎回限制及买卖价格。',
  });
  return result;
}
