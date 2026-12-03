import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../core/analysis_keys.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../core/history_sync.dart';
import '../../../domain/portfolio_analysis.dart';
import '../../../services/portfolio_analysis_service.dart';
import '../../../sync/sync_service.dart';
import '../../components/secondary_page_back_button.dart';
import '../settings/sync_settings_page.dart';

class PortfolioAnalysisEntry extends ConsumerWidget {
  const PortfolioAnalysisEntry({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(savedAnalysisProvider).valueOrNull;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.insights_outlined),
      title: const Text('AI 组合分析'),
      subtitle: Text(
        report == null
            ? '生成分析'
            : '查看上次分析 · ${Formats.dateTime(report.generated)}',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/portfolio-analysis'),
    );
  }
}

class PortfolioAnalysisPage extends ConsumerStatefulWidget {
  const PortfolioAnalysisPage({super.key});
  @override
  ConsumerState<PortfolioAnalysisPage> createState() =>
      _PortfolioAnalysisPageState();
}

class _PortfolioAnalysisPageState extends ConsumerState<PortfolioAnalysisPage> {
  String? _confirmedPlan;
  bool _busy = false;
  String? _error;

  Future<void> _generate(AnalysisSnapshot snapshot, bool useTargets) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final dao = ref.read(daoProvider);
      final (url, token, revision) = await dao.transaction(
        () async => (
          await dao.getSetting(SyncSettingsKeys.serverUrl),
          await dao.getSetting(SyncSettingsKeys.token),
          await dao.getSetting(ledgerRestoreRevisionKey),
        ),
      );
      if (!mounted) return;
      final endpoint = Uri.tryParse((url ?? '').trim());
      if (endpoint == null ||
          !['http', 'https'].contains(endpoint.scheme) ||
          endpoint.host.isEmpty ||
          endpoint.userInfo.isNotEmpty ||
          endpoint.hasQuery ||
          endpoint.hasFragment ||
          token == null ||
          token.trim().isEmpty) {
        throw const AnalysisFailure('请先在「服务连接」填写自托管服务地址和访问令牌。只保存连接即可使用分析。');
      }
      final agree = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('生成本次分析？'),
          content: Text(
            '将向 ${endpoint.authority} 发送资产类别占比、数据完整性标记和 ${snapshot.codes.length} 个公开证券代码'
            "${useTargets ? '，以及已确认的目标比例' : ''}。服务器使用代码匹配资讯，并将指标和相关标题交给配置的模型。金额、账户名称、备注和流水留在本机。",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('生成报告'),
            ),
          ],
        ),
      );
      if (agree != true || !mounted) return;
      final api = endpoint.replace(
        path:
            '${endpoint.path.replaceFirst(RegExp(r'/$'), '')}/api/portfolio-analysis',
      );
      final report = await requestAnalysis(api, token, snapshot, useTargets);
      if (!mounted) return;
      await dao.transaction(() async {
        if (await dao.getSetting(ledgerRestoreRevisionKey) != revision) {
          throw const AnalysisFailure('账本已恢复，请按当前数据重新生成。');
        }
        await dao.setSetting(analysisReportKey, jsonEncode(report.json));
      });
    } on AnalysisFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '未能完成报告，请检查网络与服务连接。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String raw) async {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开来源链接')));
    }
  }

  String _metric(AnalysisJson r) {
    final label = AssetCategory.fromStorageOrNull(r['id'])!.label;
    final weight = (r['weight'] as num).toDouble();
    final actual = '$label ${Formats.smartNum(weight)}%';
    final target = r['target'] as num?;
    if (target == null) return actual;
    final delta = weight - target;
    return '$actual · 目标 ${Formats.smartNum(target.toDouble())}% · 偏离 ${delta > 0 ? '+' : ''}${delta.toStringAsFixed(2)} 个百分点';
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  List<Widget> _report(AnalysisReport report, AnalysisSnapshot? current) {
    final metrics = report.entries('metrics');
    final news = report.entries('news');
    final refs = {
      for (final m in metrics) m['id']: _metric(m),
      for (final n in news) n['id']: '${n['id']} · ${n['title']}',
    };
    return [
      _section('上次生成的报告'),
      Text(
        '生成于 ${Formats.dateTime(report.generated)} · 资讯检查于 ${Formats.dateTime(DateTime.parse(report.json['newsAt']).toLocal())}',
      ),
      Text("最早可核实报价日 · ${report.json['quoteDate'] ?? '无可核实日期'}"),
      if (current != null && current.fingerprint != report.fingerprint)
        const Text('持仓、估值或目标已变化，以下为上次快照。'),
      for (final warning in report.json['warnings']) Text(warning),
      for (final i in report.entries('insights'))
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(i['text']),
          subtitle: Text('依据 · ${refs[i['ref']]}'),
        ),
      _section('相关资讯 · 近七天'),
      if (report.json['newsStatus'] != '') Text(report.json['newsStatus']),
      if (news.isEmpty) const Text('已检查的来源未返回可核实的持仓相关新闻。'),
      for (final n in news) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text("${n['id']} · ${n['title']}"),
          subtitle: Text(
            "${n['relation']}\n${n['source']} · ${Formats.dateTime(DateTime.parse(n['published']).toLocal())}",
          ),
          trailing: const Icon(Icons.open_in_new, size: 18),
          onTap: () => _open(n['url']),
        ),
        if (n['disclosure'] is String)
          TextButton(
            onPressed: () => _open(n['disclosure']),
            child: const Text('查看关联披露'),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(analysisSnapshotProvider);
    final saved = ref.watch(savedAnalysisProvider);
    return Scaffold(
      appBar: AppBar(
        leading: const SecondaryPageBackButton(),
        title: const Text('AI 组合分析'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (saved.hasError) const Text('读取本机报告失败。'),
            if (saved.valueOrNull case final report?)
              ..._report(report, snapshot.valueOrNull),
            ...snapshot.when(
              loading: () => <Widget>[const LinearProgressIndicator()],
              error: (_, _) => <Widget>[
                TextButton(
                  onPressed: () => ref.invalidate(analysisSnapshotProvider),
                  child: const Text('读取组合失败，重试'),
                ),
              ],
              data: (data) {
                if (!data.hasAssets) {
                  return <Widget>[
                    const Text('添加可估值的资产后即可生成报告。'),
                    for (final warning in data.warnings) Text(warning),
                  ];
                }
                final plan = jsonEncode([
                  for (final r in data.rows) [r['id'], r['target']],
                ]);
                final useTargets = !data.missingFx && _confirmedPlan == plan;
                return <Widget>[
                  _section('当前配置'),
                  for (final r in data.rows)
                    if (r['weight'] != 0 || useTargets)
                      Text(
                        _metric(
                          useTargets
                              ? r
                              : {'id': r['id'], 'weight': r['weight']},
                        ),
                      ),
                  for (final w in data.warnings) Text(w),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: useTargets,
                    title: const Text('本次采用以下目标配置'),
                    subtitle: Text(
                      [
                        for (final r in data.rows)
                          if (r['target'] != 0)
                            "${AssetCategory.fromStorageOrNull(r['id'])!.label} ${Formats.smartNum((r['target'] as num).toDouble())}%",
                      ].join(' · '),
                    ),
                    onChanged: _busy || data.missingFx
                        ? null
                        : (v) => setState(
                            () => _confirmedPlan = v == true ? plan : null,
                          ),
                  ),
                  FilledButton.icon(
                    icon: const Icon(Icons.insights_outlined),
                    onPressed: _busy ? null : () => _generate(data, useTargets),
                    label: Text(_busy ? '正在准备报告…' : '生成分析'),
                  ),
                ];
              },
            ),
            if (_error != null) Text(_error!),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _busy
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SyncSettingsPage(),
                        ),
                      ),
                child: const Text('服务连接'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
