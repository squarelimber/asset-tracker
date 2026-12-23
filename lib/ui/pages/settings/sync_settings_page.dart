import 'package:flutter/material.dart' hide DataRow;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/analysis_keys.dart';
import '../../../core/formats.dart';
import '../../../core/responsive.dart';
import '../../../domain/portfolio_analysis.dart';
import '../../../services/portfolio_analysis_service.dart';
import '../../../sync/sync_api.dart';
import '../../../sync/sync_service.dart';
import '../../components/form_fields.dart';
import '../../components/modern_dialog.dart';
import '../../components/secondary_page_back_button.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';

/// Provider that builds the sync service on demand (configuration is read
/// from the local settings inside `sync()`).
final syncServiceProvider = Provider<SyncService>(
  (ref) => SyncService(ref.watch(daoProvider)),
);

typedef _ServerConfigSnapshot = ({
  String url,
  String token,
  bool autoSync,
  bool useSeparateAi,
  String aiUrl,
  String aiToken,
});

/// Unified self-hosted server configuration page driving:
/// - Multi-device sync (`/api/sync`)
/// - Market data cache proxy (`/api/market`)
/// - AI portfolio advisor (`/api/portfolio-analysis`)
///
/// By default all three share a single server URL + access token. Advanced
/// users running AI on a separate host can toggle "为 AI 单独指定服务器".
class SyncSettingsPage extends ConsumerStatefulWidget {
  const SyncSettingsPage({super.key, this.focusAi = false});

  /// Scrolls the AI advisor card into view on first load (e.g. when opened
  /// from Review -> AI Advisor).
  final bool focusAi;

  @override
  ConsumerState<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends ConsumerState<SyncSettingsPage> {
  final _urlController = TextEditingController();
  final _tokenController = TextEditingController();
  final _aiUrlController = TextEditingController();
  final _aiTokenController = TextEditingController();
  final _aiSectionKey = GlobalKey();

  bool _autoSync = false;
  bool _useSeparateAi = false;
  bool _showToken = false;
  bool _showAiToken = false;
  bool _showEnvHelp = false;

  bool _loaded = false;
  _ServerConfigSnapshot? _saved;
  String? _lastServerUrl;

  bool _saving = false;
  bool _syncing = false;
  String? _localMergeStatus;
  String? _uploadStatus;
  String? _lastSyncAt;
  int? _lastRev;
  String? _error;
  String? _result;

  bool _checkingAi = false;
  AnalysisJson? _aiStatus;
  DateTime? _aiCheckedAt;
  String? _aiMessage;
  bool _aiMessageIsError = false;

  List<ServerRevisionMeta>? _revisions;
  bool _loadingRevisions = false;
  bool _rollingBack = false;
  String? _revisionsMessage;

  _ServerConfigSnapshot get _config {
    final url = _urlController.text.trim();
    final token = url.isEmpty ? '' : _tokenController.text.trim();
    final aiUrl = _useSeparateAi ? _aiUrlController.text.trim() : url;
    final aiToken = _useSeparateAi
        ? (aiUrl.isEmpty ? '' : _aiTokenController.text.trim())
        : token;
    return (
      url: url,
      token: token,
      autoSync: _autoSync,
      useSeparateAi: _useSeparateAi,
      aiUrl: aiUrl,
      aiToken: aiToken,
    );
  }

  AnalysisConnection get _effectiveAiConnection =>
      (url: _config.aiUrl, token: _config.aiToken);

  bool get _dirty => _config != _saved;
  bool get _busy => !_loaded || _saving || _syncing || _rollingBack;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    _aiUrlController.dispose();
    _aiTokenController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final dao = ref.read(daoProvider);
      final url = (await dao.getSetting(SyncSettingsKeys.serverUrl) ?? '')
          .trim();
      final token = (await dao.getSetting(SyncSettingsKeys.token) ?? '').trim();
      final auto = await dao.getSetting(SyncSettingsKeys.autoSync);
      final lastSyncAt = await dao.getSetting(SyncSettingsKeys.lastSyncAt);
      final lastRev = await dao.getSetting(SyncSettingsKeys.lastRev);
      final lastServerUrl = await dao.getSetting(
        SyncSettingsKeys.lastServerUrl,
      );
      final rawAiUrl = await dao.getSetting(analysisServerUrlKey);
      final rawAiToken = await dao.getSetting(analysisServerTokenKey);
      final aiUrl = (rawAiUrl ?? '').trim();
      final aiToken = (rawAiToken ?? '').trim();
      final hasDistinctAi =
          aiUrl.isNotEmpty && (aiUrl != url || aiToken != token);

      if (!mounted) return;
      setState(() {
        _urlController.text = url;
        _tokenController.text = token;
        _autoSync = auto == 'true';
        _useSeparateAi = hasDistinctAi;
        _aiUrlController.text = hasDistinctAi ? aiUrl : url;
        _aiTokenController.text = hasDistinctAi ? aiToken : token;
        _lastSyncAt = lastSyncAt;
        _lastRev = lastRev == null ? null : int.tryParse(lastRev);
        _lastServerUrl = lastServerUrl;
        _saved = _config;
        _loaded = true;
      });
      if (widget.focusAi) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = _aiSectionKey.currentContext;
          if (ctx != null && mounted) {
            Scrollable.ensureVisible(
              ctx,
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              alignment: 0.08,
            );
          }
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _error = '读取服务器设置失败，请重试';
      });
    }
  }

  void _onMainServerChanged() {
    setState(() {
      if (!_useSeparateAi) {
        _aiStatus = null;
        _aiCheckedAt = null;
        _aiMessage = null;
        _aiMessageIsError = false;
      }
    });
  }

  void _onAiServerChanged() {
    setState(() {
      _aiStatus = null;
      _aiCheckedAt = null;
      _aiMessage = null;
      _aiMessageIsError = false;
    });
  }

  Future<void> _save({bool sync = false}) async {
    if (_busy) return;
    final config = _config;
    final url = config.url;
    final error = url.isEmpty
        ? (sync ? '请先填写服务器地址' : null)
        : validateServerUrl(url);
    if (error != null) {
      setState(() {
        _error = error;
        _result = null;
      });
      return;
    }
    if (config.useSeparateAi && config.aiUrl.isNotEmpty) {
      final aiError = validateServerUrl(config.aiUrl);
      if (aiError != null) {
        setState(() {
          _aiMessage = aiError;
          _aiMessageIsError = true;
        });
        return;
      }
    }
    setState(() {
      _saving = !sync;
      _syncing = sync;
      _error = null;
      _result = null;
      _localMergeStatus = null;
      _uploadStatus = null;
    });
    final dao = ref.read(daoProvider);
    try {
      if (_dirty) {
        await dao.transaction(() async {
          await dao.setSetting(SyncSettingsKeys.serverUrl, url);
          await dao.setSetting(SyncSettingsKeys.token, config.token);
          await dao.setSetting(
            SyncSettingsKeys.autoSync,
            config.autoSync.toString(),
          );
          await dao.setSetting(analysisServerUrlKey, config.aiUrl);
          await dao.setSetting(analysisServerTokenKey, config.aiToken);
        });
        if (url.isEmpty) _tokenController.clear();
        if (!config.useSeparateAi) {
          _aiUrlController.text = config.url;
          _aiTokenController.text = config.token;
        } else if (config.aiUrl.isEmpty) {
          _aiTokenController.clear();
        }
        _saved = config;
      }
      if (!mounted) return;
      if (sync) {
        final result = await ref
            .read(syncServiceProvider)
            .sync(target: (url: url, token: config.token));
        if (!mounted) return;
        if (result.dataChanged) {
          ref.invalidate(historySyncProvider);
        }
        setState(() {
          _localMergeStatus = result.localMerged
              ? (result.changed > 0
                    ? '本机已合并 ${result.changed} 条变更'
                    : result.dataChanged
                    ? '本机数据已更新'
                    : '本机合并完成 · 无变更')
              : '本机合并未完成';
          _uploadStatus = result.uploaded
              ? '服务器已接收 · 版本 ${result.rev}'
              : result.ok
              ? '已是最新 · 无需上传 · 版本 ${result.rev}'
              : result.localMerged
              ? '服务器上传未完成'
              : '服务器上传未开始';
          if (result.ok) {
            _lastSyncAt = DateTime.now().toIso8601String();
            _lastRev = result.rev;
            _lastServerUrl = url;
            _result = '已与 ${_serverLabel(url)} 同步 · 冲突 ${result.conflicts} 处';
          } else {
            _error = '${_serverLabel(url)} 同步失败：${result.message ?? '请重试'}';
          }
        });
      } else {
        setState(() {
          if (url.isEmpty && (!config.useSeparateAi || config.aiUrl.isEmpty)) {
            _result = '已清除服务器配置';
          } else if (url.isEmpty && config.useSeparateAi) {
            _result = '已清除同步服务器，保留独立 AI 服务 ${_serverLabel(config.aiUrl)}';
          } else if (config.useSeparateAi) {
            _result = '已保存同步服务器 ${_serverLabel(url)}（AI 使用独立地址）';
          } else {
            _result = '已保存 ${_serverLabel(url)}（同步与 AI 共用）';
          }
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '保存服务器设置失败，请重试');
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _syncing = false;
        });
      }
    }
  }

  Future<void> _saveAndCheckAi() async {
    if (_busy || _checkingAi) return;
    final conn = _effectiveAiConnection;
    final validation = validateAnalysisConnection(conn);
    if (validation != null) {
      setState(() {
        _aiMessage = validation;
        _aiMessageIsError = true;
        _aiStatus = null;
        _aiCheckedAt = null;
      });
      return;
    }
    setState(() {
      _checkingAi = true;
      _aiMessage = null;
      _aiMessageIsError = false;
      _aiStatus = null;
      _aiCheckedAt = null;
    });
    try {
      final dao = ref.read(daoProvider);
      final config = _config;
      if (_dirty) {
        await dao.transaction(() async {
          if (!config.useSeparateAi) {
            await dao.setSetting(SyncSettingsKeys.serverUrl, config.url);
            await dao.setSetting(SyncSettingsKeys.token, config.token);
            await dao.setSetting(
              SyncSettingsKeys.autoSync,
              config.autoSync.toString(),
            );
          }
          await dao.setSetting(analysisServerUrlKey, conn.url);
          await dao.setSetting(analysisServerTokenKey, conn.token);
        });
        if (!mounted) return;
        setState(() {
          _saved = config.useSeparateAi
              ? (
                  url: _saved?.url ?? config.url,
                  token: _saved?.token ?? config.token,
                  autoSync: _saved?.autoSync ?? config.autoSync,
                  useSeparateAi: true,
                  aiUrl: conn.url,
                  aiToken: conn.token,
                )
              : config;
        });
      }
      final checker = ref.read(analysisConnectionCheckProvider);
      final status = await checker(conn);
      if (!mounted) return;
      setState(() {
        _aiStatus = status;
        _aiCheckedAt = DateTime.now();
        _aiMessage = null;
        _aiMessageIsError = false;
      });
    } on AnalysisFailure catch (e) {
      if (mounted) {
        setState(() {
          _aiMessage = e.message;
          _aiMessageIsError = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _aiMessage = '检查失败，请核对网络、服务器地址与访问令牌后重试。';
          _aiMessageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _checkingAi = false);
    }
  }

  Future<void> _loadRevisions() async {
    final url = _config.url;
    if (url.isEmpty || validateServerUrl(url) != null || _loadingRevisions) {
      return;
    }
    setState(() {
      _loadingRevisions = true;
      _revisionsMessage = null;
    });
    final api = SyncApi(url, token: _config.token);
    try {
      final list = await api.listRevisions(limit: 20);
      if (!mounted) return;
      setState(() {
        _revisions = list;
        if (list == null) {
          _revisionsMessage = '当前服务端为 v1 版本，升级服务端后可启用历史版本回滚';
        } else if (list.isEmpty) {
          _revisionsMessage = '云端暂无已归档的历史版本';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _revisionsMessage = '拉取云端版本失败：$e');
    } finally {
      api.close();
      if (mounted) setState(() => _loadingRevisions = false);
    }
  }

  Future<void> _rollbackTo(int targetRev) async {
    final p = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => ModernDialog(
        icon: Icons.history,
        iconColor: p.warning,
        title: '确认回滚云端版本',
        subtitle: '将把云端快照回滚至 rev #$targetRev',
        body: Text(
          '回滚会生成一个新的前进版本号并立即覆盖本机数据，不会丢失云端操作历史。确认继续吗？',
          style: TextStyle(fontSize: 13.5, height: 1.5, color: p.text2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.warning),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认回滚'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _rollingBack = true;
      _error = null;
      _revisionsMessage = null;
    });
    final api = SyncApi(_config.url, token: _config.token);
    try {
      final newRev = await api.rollback(targetRev);
      final pull = await ref
          .read(syncServiceProvider)
          .forcePullFromRemote(
            target: (url: _config.url, token: _config.token),
          );
      if (!mounted) return;
      final syncedAt = pull.ok
          ? await ref.read(daoProvider).getSetting(SyncSettingsKeys.lastSyncAt)
          : null;
      if (!mounted) return;
      if (pull.ok) {
        ref.invalidate(historySyncProvider);
      }
      setState(() {
        _lastRev = pull.ok ? pull.rev : newRev;
        if (pull.ok) {
          _error = null;
          _lastSyncAt = syncedAt ?? _lastSyncAt;
          _result = '已将云端回滚至 #$targetRev（新版本 #${pull.rev}）并覆盖同步到本机';
        } else {
          _result = null;
          _error =
              '已将云端回滚至 #$targetRev（新版本 #$newRev），但覆盖本机失败：${pull.message ?? '请重试'}';
        }
      });
      await _loadRevisions();
    } catch (e) {
      if (!mounted) return;
      setState(() => _revisionsMessage = '回滚失败：$e');
    } finally {
      api.close();
      if (mounted) setState(() => _rollingBack = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;
    final hasServer = _config.url.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        leading: const SecondaryPageBackButton(),
        title: const Text('服务器与 AI'),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.fromLTRB(pad, pad, pad, pad + T.s4),
            children: [
              // ── 1. Unified Self-Hosted Server Connection ────────────────
              const SectionHeader(label: '自托管服务器'),
              Text(
                '一份配置同时用于多端数据同步、行情缓存代理与 AI 投顾服务。',
                style: p.label(size: 12, color: p.text3),
              ),
              const SizedBox(height: T.s2),
              TerminalCard(
                margin: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_loaded)
                      const Padding(
                        padding: EdgeInsets.only(bottom: T.s2),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                    TerminalTextField(
                      controller: _urlController,
                      enabled: !_busy,
                      onChanged: (_) => _onMainServerChanged(),
                      label: '服务器地址',
                      hint: 'http://192.168.1.100:8787',
                      keyboardType: TextInputType.url,
                    ),
                    const SizedBox(height: T.s3),
                    TerminalTextField(
                      controller: _tokenController,
                      enabled: !_busy,
                      onChanged: (_) => _onMainServerChanged(),
                      label: '访问令牌（ASSET_SYNC_TOKEN）',
                      hint: '与服务端环境变量一致',
                      obscureText: !_showToken,
                      suffixIcon: IconButton(
                        tooltip: _showToken ? '隐藏令牌' : '显示令牌',
                        icon: Icon(
                          _showToken
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 18,
                          color: p.text3,
                        ),
                        onPressed: () =>
                            setState(() => _showToken = !_showToken),
                      ),
                    ),
                    const SizedBox(height: T.s2),
                    Divider(height: 1, color: p.borderSoft),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '启动时自动同步',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: p.text1,
                        ),
                      ),
                      subtitle: Text(
                        '打开应用时后台静默与服务器合并一次',
                        style: p.label(size: 11.5, color: p.text3),
                      ),
                      value: _autoSync,
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _autoSync = v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: T.s3),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy || !_dirty ? null : () => _save(),
                      icon: const Icon(Icons.save_outlined, size: 17),
                      label: const Text('保存设置'),
                    ),
                  ),
                  const SizedBox(width: T.s3),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _busy ? null : () => _save(sync: true),
                      icon: _syncing
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync, size: 17),
                      label: Text(
                        _syncing
                            ? '同步中…'
                            : _dirty
                            ? '保存并同步'
                            : '立即同步',
                      ),
                    ),
                  ),
                ],
              ),
              if (_error != null ||
                  _result != null ||
                  _localMergeStatus != null ||
                  _uploadStatus != null) ...[
                const SizedBox(height: T.s3),
                _StatusFeedbackBanner(
                  isError: _error != null,
                  headline: _error ?? _result ?? '',
                  details: [
                    ?_localMergeStatus,
                    ?_uploadStatus,
                  ],
                ),
              ],

              // ── 2. AI Advisor Service Section ───────────────────────────
              const SizedBox(height: T.s5),
              KeyedSubtree(
                key: _aiSectionKey,
                child: Row(
                  children: [
                    const Expanded(child: SectionHeader(label: 'AI 投顾服务')),
                    TextButton.icon(
                      onPressed: _busy || _checkingAi ? null : _saveAndCheckAi,
                      icon: _checkingAi
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check, size: 16),
                      label: Text(
                        _checkingAi
                            ? '检查中…'
                            : _dirty
                            ? '保存并检查'
                            : '检查连接',
                      ),
                    ),
                  ],
                ),
              ),
              TerminalCard(
                margin: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _AiStatusOverview(
                      status: _aiStatus,
                      checkedAt: _aiCheckedAt,
                      message: _aiMessage,
                      messageIsError: _aiMessageIsError,
                      hasConnection: _effectiveAiConnection.url.isNotEmpty,
                      usingSeparateServer: _useSeparateAi,
                    ),
                    const SizedBox(height: T.s2),
                    Divider(height: 1, color: p.borderSoft),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '为 AI 单独指定服务器',
                        style: TextStyle(fontSize: 13, color: p.text2),
                      ),
                      subtitle: Text(
                        _useSeparateAi
                            ? '当前独立配置 AI 地址与令牌'
                            : '默认与上方同步服务器共用同一地址和令牌',
                        style: p.label(size: 11, color: p.text3),
                      ),
                      value: _useSeparateAi,
                      onChanged: _busy
                          ? null
                          : (separate) {
                              setState(() {
                                _useSeparateAi = separate;
                                if (separate &&
                                    _aiUrlController.text.trim().isEmpty) {
                                  _aiUrlController.text = _urlController.text
                                      .trim();
                                  _aiTokenController.text = _tokenController
                                      .text
                                      .trim();
                                }
                                _aiStatus = null;
                                _aiCheckedAt = null;
                                _aiMessage = null;
                                _aiMessageIsError = false;
                              });
                            },
                    ),
                    if (_useSeparateAi) ...[
                      const SizedBox(height: T.s2),
                      TerminalTextField(
                        controller: _aiUrlController,
                        enabled: !_busy && !_checkingAi,
                        onChanged: (_) => _onAiServerChanged(),
                        label: 'AI 服务器地址',
                        hint: 'http://192.168.1.100:8787',
                        keyboardType: TextInputType.url,
                      ),
                      const SizedBox(height: T.s2),
                      TerminalTextField(
                        controller: _aiTokenController,
                        enabled: !_busy && !_checkingAi,
                        onChanged: (_) => _onAiServerChanged(),
                        label: 'AI 服务器访问令牌',
                        hint: '填写服务器 ASSET_SYNC_TOKEN',
                        obscureText: !_showAiToken,
                        suffixIcon: IconButton(
                          tooltip: _showAiToken ? '隐藏令牌' : '显示令牌',
                          icon: Icon(
                            _showAiToken
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 18,
                            color: p.text3,
                          ),
                          onPressed: () =>
                              setState(() => _showAiToken = !_showAiToken),
                        ),
                      ),
                      const SizedBox(height: T.s2),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          onPressed: _busy || _checkingAi
                              ? null
                              : _saveAndCheckAi,
                          icon: const Icon(Icons.check_circle_outline, size: 16),
                          label: const Text('保存并检查 AI'),
                        ),
                      ),
                    ],
                    const SizedBox(height: T.s1),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => setState(() => _showEnvHelp = !_showEnvHelp),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Icon(
                              Icons.help_outline,
                              size: 14,
                              color: p.text3,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '服务端模型配置说明',
                                style: p.label(size: 11.5, color: p.text3),
                              ),
                            ),
                            Icon(
                              _showEnvHelp
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              size: 16,
                              color: p.text3,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_showEnvHelp)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.surface2.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.borderSoft),
                          ),
                          child: Text(
                            '模型接口与 API Key 均配置在自托管服务器的 .env 文件中：\n'
                            'ASSET_AI_ENDPOINT、ASSET_AI_MODEL、ASSET_AI_KEY。\n'
                            '修改后重建容器生效，客户端不保存模型 Key。',
                            style: p.label(size: 11.5, color: p.text2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // ── 3. Sync Status & Cloud Revisions ────────────────────────
              const SizedBox(height: T.s5),
              const SectionHeader(label: '同步状态'),
              TerminalCard(
                margin: EdgeInsets.zero,
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: (_lastSyncAt != null ? p.down : p.text3)
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(
                        _lastSyncAt != null
                            ? Icons.cloud_done_outlined
                            : Icons.cloud_off_outlined,
                        size: 18,
                        color: _lastSyncAt != null ? p.down : p.text3,
                      ),
                    ),
                    const SizedBox(width: T.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _lastSyncAt == null ? '尚未同步过' : '最近一次同步',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: p.text1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _lastSyncAt == null
                                ? (hasServer
                                      ? '点击上方「立即同步」开始首次合并'
                                      : '填写服务器地址后可开启多端同步')
                                : [
                                    _formatTime(_lastSyncAt!),
                                    if (_lastServerUrl case final server?)
                                      _serverLabel(server),
                                    if (_lastRev case final rev?)
                                      '服务器版本 $rev',
                                  ].join(' · '),
                            style: p.label(size: 12, color: p.text3),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: T.s4),
              Row(
                children: [
                  const Expanded(child: SectionHeader(label: '云端历史版本（防误操作回滚）')),
                  TextButton.icon(
                    onPressed: _busy || _loadingRevisions || !hasServer
                        ? null
                        : _loadRevisions,
                    icon: _loadingRevisions
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.history, size: 16),
                    label: Text(_revisions == null ? '加载版本' : '刷新'),
                  ),
                ],
              ),
              TerminalCard(
                margin: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_revisionsMessage != null)
                      Text(
                        _revisionsMessage!,
                        style: p.label(size: 12, color: p.text3),
                      )
                    else if (_revisions == null)
                      Text(
                        'v2 同步服务端自动归档最近 50 个版本，点击「加载版本」可随时回滚。',
                        style: p.label(size: 12, color: p.text3),
                      )
                    else
                      for (var i = 0; i < _revisions!.length; i++) ...[
                        if (i > 0) Divider(height: 1, color: p.borderSoft),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'rev #${_revisions![i].rev}'
                                      '${_revisions![i].rev == _lastRev ? ' · 当前' : ''}',
                                      style: p.mono(
                                        size: 13,
                                        weight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      [
                                        if (_revisions![i].createdAt != null)
                                          _formatTime(
                                            _revisions![i].createdAt!
                                                .toIso8601String(),
                                          ),
                                        if (_revisions![i].deviceId != null &&
                                            _revisions![i]
                                                .deviceId!
                                                .isNotEmpty)
                                          _revisions![i].deviceId!,
                                        '${(_revisions![i].bytes / 1024).toStringAsFixed(1)} KB',
                                      ].join(' · '),
                                      style: p.label(
                                        size: 11,
                                        color: p.text3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_revisions![i].rev != _lastRev)
                                OutlinedButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _rollbackTo(_revisions![i].rev),
                                  child: const Text('回滚'),
                                ),
                            ],
                          ),
                        ),
                      ],
                  ],
                ),
              ),
              const SizedBox(height: T.s3),
              Text(
                '冲突处理：同一行在两台设备上都被修改时，自动采用修改时间较新的一版；'
                '删除在一台设备上生效后，其他设备不会复活该记录。',
                style: p.label(size: 11.5, color: p.text3),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _serverLabel(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
    ).toString();
  }

  static String _formatTime(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return iso;
    final local = t.toLocal();
    String pad(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${pad(local.month)}-${pad(local.day)} '
        '${pad(local.hour)}:${pad(local.minute)}';
  }
}

class _StatusFeedbackBanner extends StatelessWidget {
  const _StatusFeedbackBanner({
    required this.isError,
    required this.headline,
    required this.details,
  });

  final bool isError;
  final String headline;
  final List<String> details;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = isError ? p.up : p.down;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              size: 16,
              color: color,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (headline.isNotEmpty)
                  Text(
                    headline,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: isError ? p.up : p.text1,
                    ),
                  ),
                for (final line in details) ...[
                  const SizedBox(height: 2),
                  Text(line, style: p.label(size: 11.5, color: p.text2)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AiStatusOverview extends StatelessWidget {
  const _AiStatusOverview({
    required this.status,
    required this.checkedAt,
    required this.message,
    required this.messageIsError,
    required this.hasConnection,
    required this.usingSeparateServer,
  });

  final AnalysisJson? status;
  final DateTime? checkedAt;
  final String? message;
  final bool messageIsError;
  final bool hasConnection;
  final bool usingSeparateServer;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final configured = status?['configured'] == true;
    final dotColor = messageIsError
        ? p.up
        : status == null
        ? p.text3
        : configured
        ? p.down
        : p.warning;

    final title = status != null
        ? '服务器已连接，访问令牌有效'
        : hasConnection
        ? '尚未检查当前连接'
        : '尚未配置服务器地址';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: p.text1,
                ),
              ),
            ),
            if (checkedAt != null)
              Text(
                '检查于 ${Formats.dateTime(checkedAt!)}',
                style: p.label(size: 11, color: p.text3),
              ),
          ],
        ),
        if (message != null) ...[
          const SizedBox(height: 6),
          Text(
            message!,
            style: p.label(
              size: 12,
              color: messageIsError ? p.up : p.text2,
            ),
          ),
        ],
        if (status != null) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _StatusChip(
                label: (status!['model']?.toString().isNotEmpty ?? false)
                    ? '模型 · ${status!['model']}'
                    : '模型名称待配置',
                ok: status!['model']?.toString().isNotEmpty ?? false,
              ),
              _StatusChip(
                label: status!['endpointConfigured'] == true
                    ? '模型接口已配置'
                    : '模型接口待配置',
                ok: status!['endpointConfigured'] == true,
              ),
              _StatusChip(
                label: status!['reportVersion'] == 2
                    ? '支持完整投资报告'
                    : '完整报告需升级服务端',
                ok: status!['reportVersion'] == 2,
              ),
              _StatusChip(
                label: status!['chatVersion'] == 1
                    ? '支持流式对话与追问'
                    : '流式对话需升级服务端',
                ok: status!['chatVersion'] == 1,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            configured && status!['chatVersion'] == 1
                ? '一切就绪，可前往「复盘 → AI 投顾」生成组合报告或发起对话。'
                : configured
                ? '模型已配置，建议升级服务端以获得完整报告与流式追问能力。'
                : '请在服务器 .env 中补齐模型配置并重建容器。',
            style: p.label(size: 11.5, color: p.text3),
          ),
        ] else if (message == null) ...[
          const SizedBox(height: 4),
          Text(
            usingSeparateServer
                ? '点击右上角「检查连接」读取独立 AI 服务端的模型配置状态。'
                : '点击右上角「检查连接」读取服务端 AI 配置状态（不会消耗模型调用额度）。',
            style: p.label(size: 11.5, color: p.text3),
          ),
        ],
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = ok ? p.down : p.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    );
  }
}
