import 'package:flutter/material.dart' hide DataRow;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../sync/sync_api.dart';
import '../../../sync/sync_service.dart';
import '../../components/data_row.dart';
import '../../components/form_fields.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';

/// Provider that builds the sync service on demand (configuration is read
/// from the local settings inside `sync()`).
final syncServiceProvider = Provider<SyncService>(
  (ref) => SyncService(ref.watch(daoProvider)),
);

class SyncSettingsPage extends ConsumerStatefulWidget {
  const SyncSettingsPage({super.key});

  @override
  ConsumerState<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends ConsumerState<SyncSettingsPage> {
  final _urlController = TextEditingController();
  final _tokenController = TextEditingController();
  bool _autoSync = false;
  bool _loaded = false;
  ({String url, String token, bool autoSync})? _saved;
  String? _lastServerUrl;

  ({String url, String token, bool autoSync}) get _config => (
    url: _urlController.text.trim(),
    token: _urlController.text.trim().isEmpty
        ? ''
        : _tokenController.text.trim(),
    autoSync: _autoSync,
  );

  bool get _dirty => _config != _saved;
  bool get _busy => !_loaded || _saving || _syncing;
  bool _saving = false;
  bool _syncing = false;
  String? _localMergeStatus;
  String? _uploadStatus;
  String? _lastSyncAt;
  int? _lastRev;
  String? _error;
  String? _result;
  List<ServerRevisionMeta>? _revisions;
  bool _loadingRevisions = false;
  bool _rollingBack = false;
  String? _revisionsMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final dao = ref.read(daoProvider);
      final url = await dao.getSetting(SyncSettingsKeys.serverUrl);
      final token = await dao.getSetting(SyncSettingsKeys.token);
      final auto = await dao.getSetting(SyncSettingsKeys.autoSync);
      final lastSyncAt = await dao.getSetting(SyncSettingsKeys.lastSyncAt);
      final lastRev = await dao.getSetting(SyncSettingsKeys.lastRev);
      final lastServerUrl = await dao.getSetting(SyncSettingsKeys.lastServerUrl);
      if (!mounted) return;
      setState(() {
        _urlController.text = url ?? '';
        _tokenController.text = token ?? '';
        _autoSync = auto == 'true';
        _lastSyncAt = lastSyncAt;
        _lastRev = lastRev == null ? null : int.tryParse(lastRev);
        _lastServerUrl = lastServerUrl;
        _saved = _config;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _error = '读取同步设置失败，请重试';
      });
    }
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
        });
        if (url.isEmpty) _tokenController.clear();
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
        setState(
          () => _result = url.isEmpty ? '已清除同步配置' : '已保存 ${_serverLabel(url)}',
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = '保存同步设置失败，请重试');
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _syncing = false;
        });
      }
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认回滚云端版本'),
        content: Text(
          '将把云端快照回滚至版本 #$targetRev（生成新的前进版本号），'
          '不会丢失操作历史。确认继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认回滚'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _rollingBack = true;
      _revisionsMessage = null;
    });
    final api = SyncApi(_config.url, token: _config.token);
    try {
      final newRev = await api.rollback(targetRev);
      // Immediately replace local state with the rolled-back cloud snapshot so
      // newer local LWW timestamps cannot overwrite the rollback on next sync.
      final pull = await ref.read(syncServiceProvider).forcePullFromRemote();
      if (!mounted) return;
      if (pull.ok) {
        ref.invalidate(historySyncProvider);
      }
      setState(() {
        _lastRev = pull.ok ? pull.rev : newRev;
        _result = pull.ok
            ? '已将云端回滚至 #$targetRev（新版本 #${pull.rev}）并覆盖同步到本机'
            : '已将云端回滚至 #$targetRev（新版本 #$newRev），但覆盖本机失败：${pull.message ?? '请重试'}';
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
    return Scaffold(
      appBar: AppBar(title: const Text('数据同步')),
      body: ListView(
        padding: const EdgeInsets.all(T.s4),
        children: [
          const SectionHeader(label: '同步服务器'),
          Text(
            '配置服务器后，可在多台设备间同步账户、持仓和交易流水。'
            '「立即同步」会合并本机与服务器数据，自动同步可按需开启。',
            style: context.palette.label(),
          ),
          const SizedBox(height: T.s3),
          TerminalCard(
            child: Column(
              children: [
                TerminalTextField(
                  controller: _urlController,
                  enabled: !_busy,
                  onChanged: (_) => setState(() {}),
                  label: '服务器地址',
                  hint: 'http://192.168.1.100:8787',
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: T.s3),
                TerminalTextField(
                  controller: _tokenController,
                  enabled: !_busy,
                  onChanged: (_) => setState(() {}),
                  label: '访问令牌（可选）',
                  hint: '与服务器 ASSET_SYNC_TOKEN 一致',
                  obscureText: true,
                ),
                const SizedBox(height: T.s2),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启动时自动同步'),
                  subtitle: const Text('打开应用时后台静默同步一次'),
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
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('保存设置'),
                ),
              ),
              const SizedBox(width: T.s3),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _save(sync: true),
                  icon: _syncing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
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
          if (_error != null) ...[
            const SizedBox(height: T.s3),
            Text(_error!, style: context.palette.label(color: context.palette.up)),
          ],
          if (_result != null) ...[
            const SizedBox(height: T.s3),
            Text(_result!, style: context.palette.label()),
          ],
          if (_localMergeStatus case final status?)
            Text(status, style: context.palette.label()),
          if (_uploadStatus case final status?)
            Text(status, style: context.palette.label()),
          const SizedBox(height: T.s4),
          const SectionHeader(label: '同步状态'),
          TerminalCard(
            child: DataRow(
              leading: const Icon(Icons.schedule),
              title: '上次同步',
              subtitle: Text(
                _lastSyncAt == null
                    ? '尚未同步过'
                    : [
                        _formatTime(_lastSyncAt!),
                        if (_lastServerUrl case final server?)
                          _serverLabel(server),
                        if (_lastRev case final rev?) '服务器版本 $rev',
                      ].join(' · '),
              ),
              trailing: const SizedBox.shrink(),
            ),
          ),
          const SizedBox(height: T.s4),
          Row(
            children: [
              const Expanded(child: SectionHeader(label: '云端历史版本（防误操作回滚）')),
              TextButton.icon(
                onPressed: _busy || _loadingRevisions || _config.url.isEmpty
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_revisionsMessage != null)
                  Text(
                    _revisionsMessage!,
                    style: context.palette.label(color: context.palette.text3),
                  )
                else if (_revisions == null)
                  Text(
                    'v2 同步服务端自动归档最近 50 个版本，点击「加载版本」可随时回滚。',
                    style: context.palette.label(color: context.palette.text3),
                  )
                else
                  for (var i = 0; i < _revisions!.length; i++) ...[
                    if (i > 0)
                      Divider(height: 1, color: context.palette.borderSoft),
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
                                  style: context.palette.mono(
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
                                        _revisions![i].deviceId!.isNotEmpty)
                                      _revisions![i].deviceId!,
                                    '${(_revisions![i].bytes / 1024).toStringAsFixed(1)} KB',
                                  ].join(' · '),
                                  style: context.palette.label(
                                    size: 11,
                                    color: context.palette.text3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_revisions![i].rev != _lastRev)
                            OutlinedButton(
                              onPressed: _rollingBack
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
            style: context.palette.label(color: context.palette.text3),
          ),
        ],
      ),
    );
  }

  static String _serverLabel(String url) {
    final uri = Uri.parse(url);
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.port,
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
