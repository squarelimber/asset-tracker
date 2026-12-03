import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/analysis_keys.dart';
import '../../../core/formats.dart';
import '../../../domain/portfolio_analysis.dart';
import '../../../services/portfolio_analysis_service.dart';
import '../../../sync/sync_service.dart';
import '../../components/form_fields.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';

class AnalysisSettingsPage extends ConsumerStatefulWidget {
  const AnalysisSettingsPage({super.key});
  @override
  ConsumerState<AnalysisSettingsPage> createState() =>
      _AnalysisSettingsPageState();
}

class _AnalysisSettingsPageState extends ConsumerState<AnalysisSettingsPage> {
  final _url = TextEditingController();
  final _token = TextEditingController();
  AnalysisConnection? _saved;
  AnalysisJson? _status;
  DateTime? _checkedAt;
  bool _loading = true;
  bool _busy = false;
  String? _message;
  AnalysisConnection get _connection =>
      (url: _url.text.trim(), token: _token.text.trim());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final config = await loadAnalysisConnection(ref.read(daoProvider));
      if (!mounted) return;
      setState(() {
        _url.text = config.url;
        _token.text = config.token;
        _saved = config;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _message = '读取连接失败，请重试。';
        });
      }
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  void _changed() => setState(() {
    _status = null;
    _checkedAt = null;
    _message = null;
  });

  Future<void> _copySync() async {
    if (_busy || _loading) return;
    setState(() => _busy = true);
    try {
      final dao = ref.read(daoProvider);
      final connection = await dao.transaction(
        () async => (
          url: await dao.getSetting(SyncSettingsKeys.serverUrl) ?? '',
          token: await dao.getSetting(SyncSettingsKeys.token) ?? '',
        ),
      );
      if (!mounted) return;
      setState(() {
        _url.text = connection.url;
        _token.text = connection.token;
        _status = null;
        _checkedAt = null;
        _message = connection.url.isEmpty ? '请先填写 AI 服务地址。' : '已带入同步服务器连接，请保存。';
      });
    } catch (_) {
      if (mounted) setState(() => _message = '读取同步连接失败，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save({bool check = false}) async {
    if (_busy || _loading) return;
    final connection = _connection;
    final error = validateAnalysisConnection(connection);
    if (error != null) {
      setState(() => _message = error);
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
      _status = null;
      _checkedAt = null;
    });
    try {
      final checker = ref.read(analysisConnectionCheckProvider);
      final dao = ref.read(daoProvider);
      await dao.transaction(() async {
        await dao.setSetting(analysisServerUrlKey, connection.url);
        await dao.setSetting(analysisServerTokenKey, connection.token);
      });
      if (!mounted) return;
      setState(() {
        _saved = connection;
        _message = 'AI 连接已保存';
      });
      if (check) {
        final status = await checker(connection);
        if (!mounted) return;
        setState(() {
          _status = status;
          _checkedAt = DateTime.now();
        });
      }
    } on AnalysisFailure catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) setState(() => _message = '操作失败，请检查网络与服务地址后重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _loading || _busy;
    return Scaffold(
      appBar: AppBar(title: const Text('AI 分析设置')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '连接自托管 AI 分析服务。服务器负责检索资讯，并调用已配置的模型生成报告。',
              style: context.palette.label(size: 13),
            ),
            const SizedBox(height: 16),
            if (_loading) const LinearProgressIndicator(),
            TerminalCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TerminalTextField(
                    controller: _url,
                    label: 'AI 服务器地址',
                    hint: 'http://192.168.1.100:8787',
                    keyboardType: TextInputType.url,
                    enabled: !disabled,
                    onChanged: (_) => _changed(),
                  ),
                  const SizedBox(height: 16),
                  TerminalTextField(
                    controller: _token,
                    label: '服务器访问令牌',
                    hint: '填写服务器 ASSET_SYNC_TOKEN',
                    obscureText: true,
                    enabled: !disabled,
                    onChanged: (_) => _changed(),
                  ),
                  TextButton(
                    onPressed: disabled ? null : _copySync,
                    child: const Text('带入同步服务器连接'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: disabled || _saved == _connection
                      ? null
                      : () => _save(),
                  child: const Text('保存连接'),
                ),
                OutlinedButton.icon(
                  onPressed: disabled ? null : () => _save(check: true),
                  icon: const Icon(Icons.network_check),
                  label: Text(_busy ? '处理中…' : '保存并检查'),
                ),
              ],
            ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_message!),
              ),
            if (!_loading && _saved == null)
              TextButton(
                onPressed: disabled ? null : _load,
                child: const Text('重新读取连接'),
              ),
            const SizedBox(height: 20),
            Text('服务状态', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            TerminalCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_status == null ? '尚未检查当前连接' : '服务器已连接，访问令牌有效'),
                  if (_status != null) ...[
                    Text(
                      _status!['reportVersion'] == 2
                          ? '支持完整投资报告'
                          : '完整报告需要升级服务端',
                    ),
                    Text(
                      _status!['chatVersion'] == 1
                          ? '支持流式对话与追问'
                          : '流式对话需要升级服务端',
                    ),
                    Text(
                      _status!['endpointConfigured'] == true
                          ? '模型接口已配置'
                          : '模型接口待配置',
                    ),
                    Text(
                      _status!['model'] == ''
                          ? '模型名称待配置'
                          : "模型 · ${_status!['model']}",
                    ),
                    Text(
                      _status!['configured'] == true &&
                              _status!['chatVersion'] == 1
                          ? '可以尝试生成分析报告'
                          : _status!['configured'] == true
                          ? '请更新服务端以生成完整报告'
                          : '请在服务器 .env 中补齐模型配置并重新创建容器',
                    ),
                    Text('检查于 ${Formats.dateTime(_checkedAt!)}'),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '检查连接会读取服务端配置状态。模型请求与资讯检索将在手动生成报告时执行。',
              style: context.palette.label(size: 13),
            ),
            const SizedBox(height: 20),
            Text('模型配置', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              '在服务器 .env 文件中设置 ASSET_AI_ENDPOINT、ASSET_AI_MODEL 和所需的 ASSET_AI_KEY，然后重新创建容器。模型供应商的 API Key 填写在服务器上。',
            ),
          ],
        ),
      ),
    );
  }
}
