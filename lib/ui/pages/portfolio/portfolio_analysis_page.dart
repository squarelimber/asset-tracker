import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../services/analysis_conversation_service.dart';
import 'investment_conversation.dart';

import '../../../app/providers.dart';
import '../../../core/enums.dart';
import '../../../core/formats.dart';
import '../../../domain/portfolio_analysis.dart';
import '../../../domain/investment_report.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../../../services/portfolio_analysis_service.dart';
import '../../../services/file_export.dart';
import '../../components/secondary_page_back_button.dart';
import '../settings/sync_settings_page.dart';

class PortfolioAnalysisPage extends ConsumerStatefulWidget {
  const PortfolioAnalysisPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<PortfolioAnalysisPage> createState() =>
      _PortfolioAnalysisPageState();
}

class _PortfolioAnalysisPageState extends ConsumerState<PortfolioAnalysisPage> {
  final _conversation = GlobalKey<InvestmentConversationState>();
  final _formAnchor = GlobalKey();
  String? _confirmedPlan;
  InvestmentQuery _query = (
    account: null,
    months: 3,
    purpose: 'growth',
    years: 3,
    cashNeed: 0,
    loss: 20,
  );
  bool _profileLoaded = false;
  bool _goalsConfirmed = false;
  bool _showForm = false;
  String? _stage;
  final _anchors = {for (final key in reportSections.keys) key: GlobalKey()};

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    try {
      final raw = await ref
          .read(daoProvider)
          .getSetting('local.analysis.profile');
      if (raw != null) {
        final p = jsonDecode(raw);
        final months = p['months'],
            purpose = p['purpose'],
            years = p['years'],
            cash = p['cashNeed'],
            loss = p['loss'];
        if ([1, 3, 12].contains(months) &&
            ['growth', 'income', 'reserve'].contains(purpose) &&
            [1, 3, 5, 10].contains(years) &&
            [0, 10, 20, 30, 50].contains(cash) &&
            [5, 10, 20, 30, 50].contains(loss) &&
            (p['account'] == null || p['account'] is int)) {
          _query = (
            account: p['account'],
            months: months,
            purpose: purpose,
            years: years,
            cashNeed: cash,
            loss: loss,
          );
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _profileLoaded = true);
  }

  void _change(InvestmentQuery next) => setState(() {
    _query = next;
    _goalsConfirmed = false;
    _confirmedPlan = null;
  });

  bool _busy = false;
  bool _exporting = false;
  String? _error;

  Future<void> _export(AnalysisReport report) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      await saveBytesToUser(
        context,
        Uint8List.fromList(utf8.encode(exportInvestmentReport(report))),
        fileName:
            'investment-report-${report.generated.toIso8601String().replaceAll(RegExp(r'[:.]'), '-')}.txt',
        mime: 'text/plain',
        typeGroup: const XTypeGroup(label: '投资分析报告', extensions: ['txt']),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('导出报告失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _targetPlan(AnalysisSnapshot snapshot) => jsonEncode([
    for (final r in snapshot.rows) [r['id'], r['target']],
  ]);

  Future<void> _generate(bool useTargets) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _stage = '正在准备组合快照…';
    });
    try {
      final dao = ref.read(daoProvider);
      final connection = await loadAnalysisConnection(dao);
      if (!mounted) return;
      final error = validateAnalysisConnection(connection);
      if (error != null) {
        throw const AnalysisFailure('请先在「服务器与 AI」填写有效的服务地址和访问令牌。');
      }
      final AnalysisSnapshot snapshot;
      try {
        snapshot = await ref.read(prepareInvestmentSnapshotProvider)(_query);
      } catch (_) {
        throw const AnalysisFailure('读取组合数据或计算分析指标失败，请重试。');
      }
      if (!mounted) return;
      if (!snapshot.hasAssets) {
        throw const AnalysisFailure('当前分析范围内没有可估值的资产。');
      }
      if (useTargets &&
          (snapshot.missingFx || _targetPlan(snapshot) != _confirmedPlan)) {
        setState(() => _confirmedPlan = null);
        throw const AnalysisFailure('目标配置或估值已变化，请重新确认本次目标配置。');
      }
      final endpoint = Uri.parse(connection.url.trim());
      final agree = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('生成本次分析？'),
          content: Text(
            '将向 ${endpoint.authority} 发送持仓类型及占比、区间收益贡献与风险指标、你确认的投资目标和 ${snapshot.codes.length} 个公开证券代码'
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
      await dao.setSetting(
        'local.analysis.profile',
        jsonEncode({
          'account': _query.account,
          'months': _query.months,
          'purpose': _query.purpose,
          'years': _query.years,
          'cashNeed': _query.cashNeed,
          'loss': _query.loss,
        }),
      );
      if (!mounted) return;
      setState(() => _stage = '正在匹配资讯并生成投资报告…');
      final complete = await _conversation.currentState!.start(
        snapshot,
        useTargets,
      );
      if (mounted && complete) setState(() => _showForm = false);
    } on AnalysisFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '未能完成报告，请检查网络与 AI 服务连接。');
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
    padding: const EdgeInsets.only(top: T.s3, bottom: T.s1),
    child: SectionHeader(label: title),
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

  Widget _choice<V>(
    String label,
    V value,
    List<(V, String)> values,
    ValueChanged<V> changed,
  ) {
    final palette = context.palette;
    return DropdownButtonFormField<V>(
      key: ValueKey('$label:$value'),
      initialValue: value,
      isExpanded: true,
      style: TextStyle(fontSize: 13, color: palette.text1),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: palette.label(size: 11, color: palette.text3),
        floatingLabelStyle: palette.label(size: 11, color: palette.text2),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      items: [
        for (final v in values)
          DropdownMenuItem(
            value: v.$1,
            child: Text(
              v.$2,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: palette.text1),
            ),
          ),
      ],
      onChanged: _busy
          ? null
          : (next) {
              if (next != null) changed(next);
            },
    );
  }

  Widget _form(AnalysisSnapshot? snapshot) {
    final palette = context.palette;
    final accounts = ref.watch(accountsProvider).valueOrNull ?? [];
    final validAccount =
        _query.account == null || accounts.any((a) => a.id == _query.account);
    final plan = snapshot == null ? '' : _targetPlan(snapshot);
    final useTargets =
        snapshot != null && !snapshot.missingFx && _confirmedPlan == plan;

    final fields = [
      _choice<int>(
        '分析范围',
        validAccount ? (_query.account ?? -1) : -2,
        [
          (-1, '整个组合'),
          if (!validAccount) (-2, '原账户已删除，请重新选择'),
          for (final a in accounts) (a.id, a.name),
        ],
        (v) => _change((
          account: v == -1 ? null : v,
          months: _query.months,
          purpose: _query.purpose,
          years: _query.years,
          cashNeed: _query.cashNeed,
          loss: _query.loss,
        )),
      ),
      _choice<int>(
        '分析周期',
        _query.months,
        [(1, '近一个月'), (3, '近三个月'), (12, '近一年')],
        (v) => _change((
          account: _query.account,
          months: v,
          purpose: _query.purpose,
          years: _query.years,
          cashNeed: _query.cashNeed,
          loss: _query.loss,
        )),
      ),
      _choice<String>(
        '资金用途',
        _query.purpose,
        [('growth', '长期增值'), ('income', '稳健收益'), ('reserve', '备用资金')],
        (v) => _change((
          account: _query.account,
          months: _query.months,
          purpose: v,
          years: _query.years,
          cashNeed: _query.cashNeed,
          loss: _query.loss,
        )),
      ),
      _choice<int>(
        '计划持有时间',
        _query.years,
        [(1, '一年'), (3, '三年'), (5, '五年'), (10, '十年及以上')],
        (v) => _change((
          account: _query.account,
          months: _query.months,
          purpose: _query.purpose,
          years: v,
          cashNeed: _query.cashNeed,
          loss: _query.loss,
        )),
      ),
      _choice<int>(
        '近期用钱需求占所选资产',
        _query.cashNeed,
        [
          (0, '暂无明确需求'),
          (10, '约 10%'),
          (20, '约 20%'),
          (30, '约 30%'),
          (50, '约 50%'),
        ],
        (v) => _change((
          account: _query.account,
          months: _query.months,
          purpose: _query.purpose,
          years: _query.years,
          cashNeed: v,
          loss: _query.loss,
        )),
      ),
      _choice<int>(
        '可接受的阶段亏损',
        _query.loss,
        [
          (5, '约 5%'),
          (10, '约 10%'),
          (20, '约 20%'),
          (30, '约 30%'),
          (50, '约 50%'),
        ],
        (v) => _change((
          account: _query.account,
          months: _query.months,
          purpose: _query.purpose,
          years: _query.years,
          cashNeed: _query.cashNeed,
          loss: v,
        )),
      ),
    ];

    return TerminalCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader(label: '生成报告'),
          const SizedBox(height: T.s1),
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCol = constraints.maxWidth >= 300;
              if (!twoCol) {
                return Column(
                  children: [
                    for (var i = 0; i < fields.length; i++) ...[
                      if (i > 0) const SizedBox(height: T.s2),
                      fields[i],
                    ],
                  ],
                );
              }
              return Column(
                children: [
                  for (var i = 0; i < fields.length; i += 2) ...[
                    if (i > 0) const SizedBox(height: T.s2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: fields[i]),
                        const SizedBox(width: T.s2),
                        Expanded(
                          child: i + 1 < fields.length
                              ? fields[i + 1]
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: T.s2),
          CheckboxListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _goalsConfirmed,
            title: Text(
              '已确认以上资金需求和风险偏好',
              style: TextStyle(fontSize: 13, color: palette.text1),
            ),
            onChanged: _busy
                ? null
                : (v) => setState(() => _goalsConfirmed = v == true),
          ),
          if (snapshot != null) ...[
            CheckboxListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: useTargets,
              title: Text(
                '本次采用以下目标配置',
                style: TextStyle(fontSize: 13, color: palette.text1),
              ),
              subtitle: Text(
                [
                  for (final r in snapshot.rows)
                    if (r['target'] != 0)
                      '${AssetCategory.fromStorageOrNull(r['id'])!.label} ${Formats.smartNum((r['target'] as num).toDouble())}%',
                ].join(' · '),
                style: palette.label(size: 11, color: palette.text3),
              ),
              onChanged: _busy || snapshot.missingFx
                  ? null
                  : (v) => setState(
                      () => _confirmedPlan = v == true ? plan : null,
                    ),
            ),
            for (final w in snapshot.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  w,
                  style: palette.label(size: 11, color: palette.warning),
                ),
              ),
            if (!snapshot.hasAssets)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '添加可估值的资产后即可生成报告。',
                  style: palette.label(size: 11, color: palette.text3),
                ),
              ),
          ],
          const SizedBox(height: T.s3),
          FilledButton.icon(
            onPressed:
                _busy ||
                    !_profileLoaded ||
                    !_goalsConfirmed ||
                    !validAccount ||
                    snapshot == null ||
                    !snapshot.hasAssets
                ? null
                : () => _generate(useTargets),
            icon: const Icon(Icons.auto_awesome_outlined, size: 17),
            label: Text(_busy ? '正在生成…' : '生成投资报告'),
          ),
          if (_busy) ...[
            const SizedBox(height: T.s2),
            const LinearProgressIndicator(),
            const SizedBox(height: 4),
            Text(
              _stage ?? '正在生成报告…',
              style: palette.label(size: 11, color: palette.text3),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _fullReport(
    WidgetRef ref,
    AnalysisReport report,
    AnalysisSnapshot? current,
  ) {
    if (report.json['version'] != 2) {
      return [
        const Text('上次保存的是简版分析，可以按新的分析条件重新生成完整报告。'),
        ..._report(report, current),
      ];
    }
    final contextData = report.json['context'] as AnalysisJson;
    final facts = (contextData['facts'] as List).cast<AnalysisJson>();
    final news = report.entries('news');
    final metrics = report.entries('metrics');
    final refs = <String, String>{
      for (final m in metrics) m['id']: _metric(m),
      for (final f in facts) f['id']: '${f['label']} · ${f['value']}',
      for (final n in news) n['id']: '${n['title']} · ${n['source']}',
    };
    final sections = (report.json['sections'] as List).cast<AnalysisJson>();
    final account = ref
        .watch(accountsProvider)
        .valueOrNull
        ?.where((a) => a.id == contextData['localAccountId'])
        .firstOrNull;
    final scope = contextData['scope'] == 'account'
        ? (account?.name ?? '所选账户')
        : '整个组合';
    final widgets = <Widget>[
      _section('投资分析报告'),
      Text('$scope · 近 ${contextData['periodMonths']} 个月'),
      Text('生成于 ${Formats.dateTime(report.generated)}'),
      Text(
        '报价截至 ${report.json['quoteDate'] ?? '日期待核实'} · 资讯检查于 ${Formats.dateTime(DateTime.parse(report.json['newsAt']).toLocal())}',
      ),
      const Text('以下为上次分析快照，重新生成可使用最新数据。'),
      for (final warning in report.json['warnings']) Text(warning),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('报告范围与目标'),
        children: [
          for (final f in facts.where(
            (f) => ['G1', 'D1', 'D2'].contains(f['id']),
          ))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('${f['label']} · ${f['value']}'),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final section in reportSections.entries)
            TextButton(
              onPressed: () {
                final target = _anchors[section.key]!.currentContext;
                if (target != null) {
                  Scrollable.ensureVisible(
                    target,
                    duration: const Duration(milliseconds: 250),
                    alignment: 0,
                  );
                }
              },
              child: Text(section.value),
            ),
        ],
      ),
    ];
    for (final section in sections) {
      final key = section['id'] as String;
      widgets.add(
        Container(key: _anchors[key], child: _section(reportSections[key]!)),
      );
      widgets.add(
        TerminalCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in section['items']) ...[
                Text(
                  item['text'],
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('查看依据'),
                  children: [
                    for (final ref in item['refs'])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(refs[ref] ?? ref),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      );
      if (key == 'market') {
        if (report.json['newsStatus'] != '') {
          widgets.add(Text(report.json['newsStatus']));
        }
        if (news.isEmpty) widgets.add(const Text('本次来源未返回可核实的持仓相关新闻。'));
        for (final n in news) {
          widgets.add(
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(n['title']),
              subtitle: Text(
                '${n['relation']}\n${n['source']} · ${Formats.dateTime(DateTime.parse(n['published']).toLocal())}',
              ),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => _open(n['url']),
            ),
          );
          if (n['disclosure'] is String) {
            widgets.add(
              TextButton(
                onPressed: () => _open(n['disclosure']),
                child: const Text('查看关联披露'),
              ),
            );
          }
        }
      }
      if (key == 'actions') {
        final scenarios = allocationScenarios(
          metrics,
          report.json['warnings'].isEmpty,
        );
        widgets.add(const SizedBox(height: 8));
        widgets.add(const Text('本地配置模拟'));
        if (scenarios.length == 1) {
          widgets.add(const Text('确认合计为 100% 的目标且数据完整后，可比较新增资金与再平衡方案。'));
        }
        for (final scenario in scenarios) {
          final weights = scenario['weights'] as Map;
          widgets.add(
            ExpansionTile(
              title: Text(scenario['title']),
              subtitle: Text(scenario['condition']),
              children: [
                for (final m in metrics)
                  ListTile(
                    dense: true,
                    title: Text(
                      AssetCategory.fromStorageOrNull(m['id'])!.label,
                    ),
                    subtitle: Text(
                      '当前 ${Formats.smartNum((m['weight'] as num).toDouble())}% → 模拟 ${Formats.smartNum((weights[m['id']] as num).toDouble())}%',
                    ),
                  ),
                Text(scenario['cost']),
              ],
            ),
          );
        }
      }
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(savedAnalysisProvider);
    final savedChat = ref.watch(savedConversationProvider);
    final chat = savedChat.valueOrNull;
    final report = saved.valueOrNull;
    final showForm = _showForm || (chat == null && !savedChat.isLoading);
    final snapshot = _profileLoaded && showForm
        ? ref.watch(analysisPreviewProvider(_query.account))
        : const AsyncValue<AnalysisSnapshot>.loading();
    Future<void> handleExport() async {
      if (chat == null) {
        await _export(report!);
        return;
      }
      setState(() => _exporting = true);
      try {
        await saveBytesToUser(
          context,
          Uint8List.fromList(utf8.encode(chat.exportText())),
          fileName: 'investment-conversation.txt',
          mime: 'text/plain',
          typeGroup: const XTypeGroup(
            label: '投资分析对话',
            extensions: ['txt'],
          ),
        );
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('导出对话失败，请重试。')),
          );
        }
      } finally {
        if (mounted) setState(() => _exporting = false);
      }
    }

    void openSettings() {
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.push('/analysis-settings');
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const SyncSettingsPage(focusAi: true),
        ),
      );
    }

    final scrollBody = CustomScrollView(
      slivers: [
        if (widget.embedded)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'AI 投顾与多轮对话',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: context.palette.text1,
                      ),
                    ),
                  ),
                  if (chat != null || report != null)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _exporting || _busy ? null : handleExport,
                      icon: const Icon(Icons.ios_share, size: 15),
                      label: const Text('导出'),
                    ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _busy ? null : openSettings,
                    icon: const Icon(Icons.tune, size: 15),
                    label: const Text('模型设置'),
                  ),
                ],
              ),
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        if (saved.hasError)
          const SliverToBoxAdapter(child: Text('读取本机报告失败，请稍后重试。')),
        InvestmentConversation(
          key: _conversation,
          onNew: () {
            setState(() => _showForm = true);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final anchor = _formAnchor.currentContext;
              if (anchor != null) {
                Scrollable.ensureVisible(
                  anchor,
                  duration: const Duration(milliseconds: 200),
                );
              }
            });
          },
          onBusy: (value) {
            if (mounted) setState(() => _busy = value);
          },
          onPhase: (value) {
            if (mounted) setState(() => _stage = value);
          },
        ),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (report != null)
                ExpansionTile(
                  title: const Text('查看已保存报告'),
                  children: [
                    Consumer(
                      builder: (context, ref, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _fullReport(
                          ref,
                          report,
                          snapshot.valueOrNull,
                        ),
                      ),
                    ),
                  ],
                ),
              if (showForm) ...[
                if (snapshot.isLoading) const LinearProgressIndicator(),
                if (snapshot.hasError)
                  TextButton(
                    onPressed: () => ref.invalidate(
                      analysisPreviewProvider(_query.account),
                    ),
                    child: const Text('读取组合失败，重试'),
                  ),
                Container(
                  key: _formAnchor,
                  child: _form(snapshot.valueOrNull),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!),
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ],
    );

    if (widget.embedded) return scrollBody;

    return Scaffold(
      appBar: AppBar(
        leading: const SecondaryPageBackButton(),
        title: const Text('投资分析'),
        actions: [
          if (chat != null || report != null)
            IconButton(
              tooltip: '导出报告',
              onPressed: _exporting || _busy ? null : handleExport,
              icon: const Icon(Icons.ios_share),
            ),
          IconButton(
            tooltip: '服务器与 AI 设置',
            icon: const Icon(Icons.tune),
            onPressed: _busy ? null : openSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: scrollBody,
        ),
      ),
    );
  }
}
