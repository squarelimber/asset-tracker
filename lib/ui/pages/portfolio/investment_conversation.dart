import 'dart:convert';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'report_charts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../core/analysis_keys.dart';
import '../../../core/formats.dart';
import '../../../core/enums.dart';
import '../../../core/history_sync.dart';
import '../../../domain/portfolio_analysis.dart';
import '../../../domain/investment_report.dart';
import '../../../services/analysis_conversation_service.dart';
import '../../../services/portfolio_analysis_service.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';

final conversationStreamProvider = Provider(
  (ref) => streamAnalysisConversation,
);

class InvestmentConversation extends ConsumerStatefulWidget {
  const InvestmentConversation({
    super.key,
    required this.onNew,
    required this.onBusy,
    required this.onPhase,
  });
  final VoidCallback onNew;
  final ValueChanged<bool> onBusy;
  final ValueChanged<String> onPhase;
  @override
  ConsumerState<InvestmentConversation> createState() =>
      InvestmentConversationState();
}

class InvestmentConversationState
    extends ConsumerState<InvestmentConversation> {
  AnalysisConversation? _session;
  final _question = TextEditingController();
  final _tail = GlobalKey();
  bool _scrollQueued = false;
  void _followEnd() {
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null ||
        position.maxScrollExtent - position.pixels > 160 ||
        _scrollQueued) {
      return;
    }
    _scrollQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollQueued = false;
      if (!mounted) return;
      final tail = _tail.currentContext;
      if (tail != null &&
          position.hasPixels &&
          position.maxScrollExtent - position.pixels < 600) {
        Scrollable.ensureVisible(tail);
      }
    });
  }

  http.Client? _client;
  bool _busy = false;
  int _run = 0;
  String _draft = '', _phase = '';
  String? _pending, _error, _requestId;

  Widget _message(
    String text, {
    bool user = false,
    Map<String, String> refs = const {},
  }) {
    final palette = context.palette;
    final body = TextStyle(
      fontSize: 13,
      color: palette.text1,
      height: 1.65,
    );
    if (!user) {
      final formatted = text
          .replaceAllMapped(_sectionHeading, (m) => '## ${m[0]}')
          .replaceAllMapped(_citation, (m) {
            final id = m[1]!;
            if (!refs.containsKey(id)) return m[0]!;
            final label = AssetCategory.fromStorageOrNull(id)?.label ?? id;
            return ' [$label](evidence:$id)';
          });
      return MarkdownBody(
        data: formatted,
        selectable: true,
        softLineBreak: true,
        imageBuilder: (_, title, alt) => Text(alt ?? title ?? ''),
        styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
          p: body,
          listBullet: body,
          blockSpacing: 8,
          h1: body.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
          h2: body.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
          h3: body.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
          strong: body.copyWith(fontWeight: FontWeight.w600),
          a: TextStyle(color: palette.accent, fontSize: 11),
          blockquote: body.copyWith(color: palette.text2, fontSize: 12),
          blockquoteDecoration: BoxDecoration(
            color: palette.surface2,
            border: Border(left: BorderSide(color: palette.accent, width: 2)),
          ),
        ),
        onTapLink: (_, href, _) {
          if (href == null) return;
          if (href.startsWith('evidence:')) {
            final id = href.substring(9);
            if (!refs.containsKey(id)) return;
            showDialog<void>(
              context: context,
              builder: (dialog) => AlertDialog(
                title: Text('依据 · $id'),
                content: SelectableText(refs[id]!),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            );
          } else {
            _source(href);
          }
        },
      );
    }
    return Padding(
      padding: const EdgeInsets.only(left: 36, bottom: 12),
      child: Align(
        alignment: Alignment.centerRight,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              palette.accent.withValues(alpha: 0.14),
              palette.surface,
            ),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(22),
              topRight: Radius.circular(22),
              bottomLeft: Radius.circular(22),
              bottomRight: Radius.circular(7),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: SelectableText(text, style: body),
          ),
        ),
      ),
    );
  }

  static final _citation = RegExp(r'(?<!!)\[([A-Za-z][A-Za-z0-9_]*)\](?!\()');
  static final _sectionHeading = RegExp(
    r'^(?:[一二三四五六七八九十]+、)[^\n]{1,22}$',
    multiLine: true,
  );

  Future<void> _source(String url) async {
    final uri = Uri.tryParse(url);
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

  @override
  void dispose() {
    _run++;
    _client?.close();
    _question.dispose();
    super.dispose();
  }

  Future<bool> start(AnalysisSnapshot snapshot, bool useTargets) async {
    if (_busy) return false;
    _session = AnalysisConversation({
      'version': 1,
      'fingerprint': snapshot.fingerprint,
      'snapshot': snapshot.payload(useTargets),
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'quoteDate': snapshot.quoteDate,
      'warnings': snapshot.warnings,
      'messages': <AnalysisJson>[],
      'newsContext': {
        'news': [],
        'newsAt': DateTime.now().toUtc().toIso8601String(),
        'newsStatus': '',
      },
    });
    return _send('请根据本次组合快照和我确认的投资目标，生成完整投资分析报告，解释依据、风险、调整方案及后续观察事项。');
  }

  void _cancel({bool clear = false}) {
    _run++;
    _client?.close();
    _client = null;
    setState(() {
      _busy = false;
      _error = clear ? null : '已停止生成，当前回答尚未完成，可重试本条问题。';
      if (clear) {
        _session = null;
        _draft = '';
        _pending = null;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onBusy(false);
    });
  }

  Future<bool> _send(String text) async {
    if (_busy || text.trim().isEmpty || text.length > 4000) return false;
    final stored = _session ?? ref.read(savedConversationProvider).valueOrNull;
    if (stored == null) return false;
    final session = AnalysisConversation({...stored.data});
    final runner = ref.read(conversationStreamProvider);
    final dao = ref.read(daoProvider);
    final run = ++_run;
    final client = http.Client();
    _client = client;
    setState(() {
      _session = session;
      _busy = true;
      _draft = '';
      _pending = text.trim();
      _error = null;
      _requestId = null;
      _phase = '正在连接分析服务…';
    });
    widget.onBusy(true);
    var done = false;
    try {
      final revision = await dao.getSetting(ledgerRestoreRevisionKey);
      final connection = await loadAnalysisConnection(dao);
      if (!mounted || run != _run) return false;
      await for (final event in runner(
        connection,
        session.data['snapshot'],
        session.messages,
        text.trim(),
        session.data['newsContext'],
        client: client,
      )) {
        if (!mounted || run != _run) return false;
        setState(() {
          if (event['requestId'] is String) _requestId = event['requestId'];
          switch (event['type']) {
            case 'phase':
              if (event['text'] is String) _phase = event['text'];
            case 'context':
              session.data['newsContext'] = {
                'news': event['news'] is List ? event['news'] : const [],
                'newsAt': event['newsAt'] is String ? event['newsAt'] : '',
                'newsStatus':
                    event['newsStatus'] is String ? event['newsStatus'] : '',
              };
            case 'delta':
              if (event['text'] is String) _draft += event['text'] as String;
            case 'done':
              done = true;
          }
        });
        if (event['type'] == 'phase') widget.onPhase(_phase);
        _followEnd();
      }
      if (!done || _draft.trim().isEmpty) {
        throw const AnalysisFailure('回答未完成，可以重试本条问题。');
      }
      final messages = <AnalysisJson>[
        ...session.messages,
        {'role': 'user', 'content': text.trim()},
        {'role': 'assistant', 'content': _draft},
      ];
      if (messages.length > 40) messages.removeRange(0, messages.length - 40);
      session.data['messages'] = messages;
      await dao.transaction(() async {
        if (await dao.getSetting(ledgerRestoreRevisionKey) != revision) {
          throw const AnalysisFailure('账本已恢复，请重新开始分析。');
        }
        await dao.setSetting(analysisConversationKey, jsonEncode(session.data));
      });
      if (!mounted || run != _run) return false;
      setState(() {
        _session = session;
        _draft = '';
        _pending = null;
        _question.clear();
      });
      return true;
    } on AnalysisFailure catch (e) {
      if (mounted && run == _run) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && run == _run) {
        setState(
          () => _error =
              '对话连接中断，请检查网络后重试。${_requestId == null ? '' : ' 请求编号 $_requestId'}',
        );
      }
    } finally {
      client.close();
      if (mounted && run == _run) {
        setState(() => _busy = false);
        widget.onBusy(false);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(savedConversationProvider);
    ref.listen(savedConversationProvider, (previous, next) {
      if (previous?.valueOrNull != null &&
          next.hasValue &&
          next.valueOrNull == null) {
        _cancel(clear: true);
      }
    });
    final session = _session ?? saved.valueOrNull;
    final palette = context.palette;
    if (session == null) {
      if (saved.isLoading) {
        return const SliverToBoxAdapter(child: LinearProgressIndicator());
      }
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: T.s3),
          child: TerminalCard(
            margin: EdgeInsets.zero,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 18,
                  color: palette.accent,
                ),
                const SizedBox(width: T.s2),
                Expanded(
                  child: Text(
                    '对话式投资分析。确认下方分析条件后，AI 会结合组合与资讯逐步生成回答，你可以继续追问。',
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.text2,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final news = session.data['newsContext']['news'] as List;
    final newsAt = DateTime.tryParse(
      session.data['newsContext']['newsAt'] ?? '',
    );
    final metrics = session.data['snapshot']['metrics'] as List;
    final facts = session.data['snapshot']['report']?['facts'] as List? ?? [];
    final refs = <String, String>{
      for (final m in metrics)
        m['id']:
            '${m['id']} · 占比 ${m['weight']}%${m['target'] == null ? '' : ' · 目标 ${m['target']}%'}',
      for (final f in facts) f['id']: '${f['label']} · ${f['value']}',
      for (final n in news)
        n['id']: '${n['title']} · ${n['source']} · ${n['url']}',
    };
    final messages = session.messages;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: TerminalCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '组合快照 · ${Formats.dateTime(DateTime.parse(session.data['createdAt']).toLocal())}',
                        style: palette.mono(size: 12, color: palette.text2),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _busy ? null : widget.onNew,
                      child: const Text('重新分析'),
                    ),
                  ],
                ),
                Text(
                  '追问沿用本次快照，重新分析可使用最新数据。',
                  style: palette.label(size: 11, color: palette.text3),
                ),
                for (final warning in session.data['warnings'])
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      warning,
                      style: palette.label(size: 11, color: palette.warning),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SliverList.builder(
          itemCount: messages.length,
          itemBuilder: (context, index) {
            final message = messages[index];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                if (index == 1) ReportCharts(metrics: metrics, facts: facts),
                _message(
                  message['content'],
                  user: message['role'] == 'user',
                  refs: refs,
                ),
              ],
            );
          },
        ),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_pending != null) ...[
                const SizedBox(height: 12),
                _message(_pending!, user: true),
                const SizedBox(height: 8),
                if (session.messages.isEmpty)
                  ReportCharts(metrics: metrics, facts: facts),
                if (_draft.isNotEmpty) _message(_draft, refs: refs),
              ],
              if (_busy) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
                Text(_phase),
                TextButton(
                  onPressed: () => _cancel(),
                  child: const Text('停止生成'),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                SelectableText(_error!),
                if (_draft.isNotEmpty) const Text('以上为未完成的回答，追问上下文仅包含已完成的轮次。'),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _busy ? null : () => _send(_pending!),
                      child: const Text('重试本条问题'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : widget.onNew,
                      child: const Text('调整条件重新分析'),
                    ),
                  ],
                ),
              ],
              if (session.messages.isNotEmpty && !_busy) ...[
                ExpansionTile(
                  title: const Text('本次分析依据与资讯'),
                  children: [
                    if (newsAt != null)
                      Text('资讯检查于 ${Formats.dateTime(newsAt.toLocal())}'),
                    for (final e in refs.entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: SelectableText('[${e.key}] ${e.value}'),
                        ),
                      ),
                  ],
                ),
                if (session.data['newsContext']['newsStatus'] is String &&
                    (session.data['newsContext']['newsStatus'] as String)
                        .isNotEmpty)
                  Text(session.data['newsContext']['newsStatus'] as String),
                for (final n in news)
                  TextButton.icon(
                    onPressed: () => _source(n['url']),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text('${n['id']} · ${n['title']}'),
                  ),
                ExpansionTile(
                  title: const Text('对比配置方案'),
                  children: [
                    for (final scenario in allocationScenarios(
                      metrics.cast<AnalysisJson>(),
                      session.data['warnings'].isEmpty,
                    ))
                      ExpansionTile(
                        title: Text(scenario['title']),
                        subtitle: Text(scenario['condition']),
                        children: [
                          for (final metric in metrics)
                            ListTile(
                              title: Text(
                                AssetCategory.fromStorageOrNull(
                                      metric['id'],
                                    )?.label ??
                                    metric['id'],
                              ),
                              subtitle: Text(
                                '当前 ${metric['weight']}% → 模拟 ${Formats.smartNum((scenario['weights'][metric['id']] as num).toDouble())}%',
                              ),
                            ),
                          Text(scenario['cost']),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _question,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 4000,
                  style: TextStyle(fontSize: 13, color: palette.text1),
                  decoration: InputDecoration(
                    hintText: '继续追问',
                    hintStyle: TextStyle(fontSize: 13, color: palette.text3),
                    counterText: '',
                    filled: true,
                    fillColor: palette.surface,
                    contentPadding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: palette.borderSoft),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide(color: palette.accent),
                    ),
                    suffixIcon: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _question,
                      builder: (context, value, _) => IconButton.filled(
                        tooltip: '发送',
                        onPressed: value.text.trim().isEmpty
                            ? null
                            : () => _send(value.text),
                        style: IconButton.styleFrom(
                          shape: const CircleBorder(),
                        ),
                        icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '追问会带入本次快照和近期对话。',
                  style: palette.label(size: 11, color: palette.text3),
                ),
              ],
              SizedBox(key: _tail, height: 1),
            ],
          ),
        ),
      ],
    );
  }
}
