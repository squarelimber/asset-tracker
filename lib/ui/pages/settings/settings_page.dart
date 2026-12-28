import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/analysis_keys.dart';
import '../../../core/formats.dart';
import '../../../core/history_sync.dart';
import '../../../core/responsive.dart';
import '../../../core/ui_prefs.dart';
import '../../../domain/portfolio_calculator.dart';
import '../../../domain/target_allocation.dart';
import '../../../services/alert_notification_service.dart';
import '../../../services/backup_service.dart';
import '../../../services/csv_export.dart';
import '../../../services/file_export.dart';
import '../../../sync/sync_service.dart';
import '../../components/modern_dialog.dart';
import '../../components/performance_settings_dialog.dart';
import '../../components/rebuild_history_dialog.dart';
import '../../components/secondary_page_back_button.dart';
import '../../components/section_header.dart';
import '../../components/terminal_card.dart';
import '../../tokens.dart';
import '../alerts/alerts_page.dart';
import '../portfolio/portfolio_page.dart' show summaryProvider;
import '../portfolio/target_allocation_dialog.dart';
import 'sync_settings_page.dart';

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(ref.watch(daoProvider)),
);

final _syncServerUrlProvider = StreamProvider<String?>(
  (ref) => ref.watch(daoProvider).watchSetting(SyncSettingsKeys.serverUrl),
);
final _syncLastSyncAtProvider = StreamProvider<String?>(
  (ref) => ref.watch(daoProvider).watchSetting(SyncSettingsKeys.lastSyncAt),
);
final _syncLastRevProvider = StreamProvider<String?>(
  (ref) => ref.watch(daoProvider).watchSetting(SyncSettingsKeys.lastRev),
);
final _aiServerUrlProvider = StreamProvider<String?>(
  (ref) => ref.watch(daoProvider).watchSetting(analysisServerUrlKey),
);
final _targetAllocationRawProvider = StreamProvider<String?>(
  (ref) => ref.watch(daoProvider).watchSetting(targetAllocationKey),
);

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final pad = Responsive.isPhone(context) ? T.s3 : T.s5;
    final historyPending =
        !kIsWeb &&
        (ref.watch(historyDirtyFlagProvider).valueOrNull == historyDirtySet ||
            ref.watch(historyFullRebuildFlagProvider).valueOrNull == '1');

    return Scaffold(
      appBar: AppBar(
        leading: const SecondaryPageBackButton(),
        title: const Text('设置'),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, pad, pad, pad + T.s4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── 1. Appearance & Preferences ──────────────────────────────
                const SectionHeader(label: '外观与偏好'),
                _SettingsGroupCard(
                  children: [
                    const _ColorPresetTile(),
                    const _AmountVisibilityTile(),
                    const _SpotlightHoldTile(),
                    if (!kIsWeb) const _NotificationsTile(),
                  ],
                ),
                const SizedBox(height: T.s4),

                // ── 2. Unified Self-Hosted Server & AI ───────────────────────
                const SectionHeader(label: '服务器与 AI'),
                const _SettingsGroupCard(children: [_ServerAndAiTile()]),
                const SizedBox(height: T.s4),

                // ── 3. Investment & Review Shortcuts ─────────────────────────
                const SectionHeader(label: '投资与复盘'),
                const _SettingsGroupCard(
                  children: [
                    _TargetAllocationShortcutTile(),
                    _PerformanceSettingsShortcutTile(),
                    _AlertRulesShortcutTile(),
                  ],
                ),
                const SizedBox(height: T.s4),

                // ── 4. Data Management ───────────────────────────────────────
                const SectionHeader(label: '数据管理'),
                _SettingsGroupCard(
                  children: [
                    if (!kIsWeb)
                      _SettingsTile(
                        icon: Icons.restart_alt,
                        iconColor: historyPending ? p.warning : p.accent,
                        title: '重建历史快照',
                        subtitle: '修改旧流水或跨多日未同步时，用历史收盘价重算历史快照',
                        trailing: historyPending
                            ? _StatusPill(label: '建议重建', color: p.warning)
                            : null,
                        showChevron: true,
                        onTap: () => showRebuildHistoryDialog(context, ref),
                      ),
                    _SettingsTile(
                      icon: Icons.upload_file_outlined,
                      iconColor: p.accent,
                      title: '导出备份 (JSON)',
                      subtitle: '将全部账本数据保存为 JSON 文件，便于迁移与恢复',
                      showChevron: true,
                      onTap: () => _export(context, ref),
                    ),
                    _SettingsTile(
                      icon: Icons.download_outlined,
                      iconColor: p.warning,
                      title: '导入备份 (JSON)',
                      subtitle: '从 JSON 文件恢复（将覆盖本机数据）',
                      showChevron: true,
                      onTap: () => _import(context, ref),
                    ),
                    _SettingsTile(
                      icon: Icons.table_chart_outlined,
                      iconColor: p.text2,
                      title: '导出持仓 CSV',
                      subtitle: '账户、持仓明细、市值与收益（Excel 兼容 UTF-8）',
                      showChevron: true,
                      onTap: () =>
                          _exportCsv(context, ref, holdings: true),
                    ),
                    _SettingsTile(
                      icon: Icons.receipt_long_outlined,
                      iconColor: p.text2,
                      title: '导出流水 CSV',
                      subtitle: '全部交易记录（Excel 兼容 UTF-8）',
                      showChevron: true,
                      onTap: () =>
                          _exportCsv(context, ref, holdings: false),
                    ),
                  ],
                ),
                const SizedBox(height: T.s4),

                // ── 5. About ─────────────────────────────────────────────────
                const SectionHeader(label: '关于'),
                const _AboutCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref, {
    String? fileName,
  }) async {
    final json = await ref.read(backupServiceProvider).exportJson();
    if (!context.mounted) return;
    await _exportFile(
      context,
      Uint8List.fromList(utf8.encode(json)),
      fileName: fileName ?? backupFileName(),
      mime: 'application/json',
      typeGroup: const XTypeGroup(label: 'JSON', extensions: ['json']),
    );
  }

  /// Exports [bytes] as [fileName]: the native save dialog on desktop/web,
  /// or the system share sheet on Android/iOS (which have no save dialog).
  Future<void> _exportFile(
    BuildContext context,
    Uint8List bytes, {
    required String fileName,
    required String mime,
    required XTypeGroup typeGroup,
  }) {
    return saveBytesToUser(
      context,
      bytes,
      fileName: fileName,
      mime: mime,
      typeGroup: typeGroup,
    );
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    const typeGroup = XTypeGroup(label: 'JSON', extensions: ['json']);
    final XFile? file;
    try {
      file = await openFile(acceptedTypeGroups: [typeGroup]);
    } catch (_) {
      if (context.mounted) _showImportMessage(context, '无法打开文件选择器', ok: false);
      return;
    }
    final backupFile = file;
    if (backupFile == null) return;
    if (!context.mounted) return;
    final service = ref.read(backupServiceProvider);
    final String json;
    final BackupPreview preview;
    try {
      json = utf8.decode(await backupFile.readAsBytes());
      preview = service.previewJson(json);
    } on FormatException catch (error) {
      if (context.mounted) {
        _showImportMessage(context, error.message, ok: false);
      }
      return;
    } catch (_) {
      if (context.mounted) _showImportMessage(context, '无法读取备份文件', ok: false);
      return;
    }
    if (!context.mounted) return;

    final result = await showDialog<ImportResult>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        var busy = false;
        String? error;
        return StatefulBuilder(
          builder: (dialogContext, setState) {
            final p = dialogContext.palette;
            return PopScope(
              canPop: !busy,
              child: ModernDialog(
                icon: Icons.restore_page_outlined,
                iconColor: p.warning,
                title: '核对备份',
                subtitle: backupFile.name,
                closeDisabled: busy,
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DialogSectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            preview.exportedAt != null
                                ? '备份时间 · ${Formats.dateTime(preview.exportedAt!.toLocal())}'
                                : '文件未记录备份时间',
                            style: p.label(size: 12, color: p.text2),
                          ),
                          const SizedBox(height: T.s2),
                          Wrap(
                            spacing: T.s2,
                            runSpacing: T.s2,
                            children: [
                              _BackupStatPill(
                                label: '账户',
                                value: '${preview.accounts}',
                              ),
                              _BackupStatPill(
                                label: '持仓',
                                value: '${preview.holdings}',
                              ),
                              _BackupStatPill(
                                label: '流水',
                                value: '${preview.transactions}',
                              ),
                              _BackupStatPill(
                                label: '快照',
                                value: '${preview.snapshots}',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: T.s3),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: p.warning.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: p.warning.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Text(
                        '恢复会覆盖当前账本。再次同步时，服务器上保留的记录可能重新合入。',
                        style: p.label(size: 12, color: p.text2),
                      ),
                    ),
                    const SizedBox(height: T.s2),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                setState(() {
                                  busy = true;
                                  error = null;
                                });
                                try {
                                  final timestamp = DateTime.now()
                                      .toIso8601String()
                                      .split('.')
                                      .first
                                      .replaceAll(':', '');
                                  await _export(
                                    dialogContext,
                                    ref,
                                    fileName:
                                        '恢复前_asset_tracker_$timestamp.json',
                                  );
                                } catch (_) {
                                  if (dialogContext.mounted) {
                                    error = '当前账本导出失败，请重试';
                                  }
                                } finally {
                                  if (dialogContext.mounted) {
                                    setState(() => busy = false);
                                  }
                                }
                              },
                        icon: const Icon(Icons.save_alt, size: 17),
                        label: const Text('先导出当前账本'),
                      ),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: T.s1),
                        child: Text(
                          error!,
                          style: p.label(size: 12, color: p.up),
                        ),
                      ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(dialogContext),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: p.up),
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() {
                              busy = true;
                              error = null;
                            });
                            final res = await service.importJson(json);
                            if (!dialogContext.mounted) return;
                            if (res.ok) {
                              Navigator.pop(dialogContext, res);
                            } else {
                              setState(() {
                                busy = false;
                                error = res.message;
                              });
                            }
                          },
                    child: Text(busy ? '导入中…' : '覆盖导入'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (result != null && context.mounted) {
      _showImportMessage(context, result.message, ok: true);
    }
  }

  void _showImportMessage(
    BuildContext context,
    String message, {
    required bool ok,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: ok ? null : context.palette.errorFill,
      ),
    );
  }

  Future<void> _exportCsv(
    BuildContext context,
    WidgetRef ref, {
    required bool holdings,
  }) async {
    final dao = ref.read(daoProvider);
    final accounts = await dao.getAccounts();
    final accountName = {for (final a in accounts) a.id: a.name};
    final allHoldings = await dao.getHoldings();
    final holdingName = {for (final h in allHoldings) h.id: h.name};
    final cnyRates = await ref
        .read(cnyRatesProvider.future)
        .catchError((_) => const <String, double>{});

    final csvExport = const CsvExport();
    final content = holdings
        ? csvExport.holdings(allHoldings, accountName, cnyRates: cnyRates)
        : csvExport.transactions(await dao.getTransactions(), holdingName);

    final fileName = holdings ? '持仓_${todayKey()}.csv' : '流水_${todayKey()}.csv';
    if (!context.mounted) return;
    await _exportFile(
      context,
      Uint8List.fromList(utf8.encode(content)),
      fileName: fileName,
      mime: 'text/csv',
      typeGroup: const XTypeGroup(label: 'CSV', extensions: ['csv']),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared grouped card & tile primitives
// ---------------------------------------------------------------------------

class _SettingsGroupCard extends StatelessWidget {
  const _SettingsGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return TerminalCard(
      padding: EdgeInsets.zero,
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 56, color: p.borderSoft),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    this.showChevron = false,
    this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: p.text1,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: p.label(size: 11.5, color: p.text3),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
          if (showChevron) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 18, color: p.text3),
          ],
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _BackupStatPill extends StatelessWidget {
  const _BackupStatPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.borderSoft),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: p.label(size: 11.5, color: p.text3)),
          const SizedBox(width: 5),
          Text(value, style: p.mono(size: 12.5, weight: FontWeight.w600)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 1. Appearance & Preferences tiles
// ---------------------------------------------------------------------------

class _ColorPresetTile extends ConsumerWidget {
  const _ColorPresetTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final preference = ref.watch(appColorPresetProvider);
    final current = preference.valueOrNull;
    final currentPalette = current == null
        ? null
        : AppPalette.forPreset(current);

    return _SettingsTile(
      icon: Icons.palette_outlined,
      iconColor: p.accent,
      title: '配色方案',
      subtitle: '全局明暗主题与金属总览卡配色',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (currentPalette != null) ...[
            for (final c in [
              currentPalette.bg,
              currentPalette.surface,
              currentPalette.accent,
            ])
              Container(
                width: 11,
                height: 11,
                margin: const EdgeInsets.only(right: 3),
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.border),
                ),
              ),
            const SizedBox(width: 4),
          ],
          Text(
            current?.label ?? (preference.hasError ? '读取失败' : '读取中…'),
            style: p.label(size: 12.5, color: p.text2),
          ),
        ],
      ),
      showChevron: true,
      onTap: current == null ? null : () => _pick(context, ref, current),
    );
  }

  Future<void> _pick(
    BuildContext context,
    WidgetRef ref,
    AppColorPreset current,
  ) async {
    final picked = await showModalBottomSheet<AppColorPreset>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final p = sheetContext.palette;
        return SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Material(
                color: p.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(T.rCard + 8),
                  ),
                  side: BorderSide(color: p.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: p.border,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '选择配色方案',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: p.text1,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '点击即可切换全局主题配色',
                        style: p.label(size: 12, color: p.text3),
                      ),
                      const SizedBox(height: 14),
                      for (final preset in AppColorPreset.values) ...[
                        _PresetOptionCard(
                          preset: preset,
                          selected: preset == current,
                          onTap: () => Navigator.pop(sheetContext, preset),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (picked == null || picked == current || !context.mounted) return;
    try {
      await ref
          .read(daoProvider)
          .setSetting(appColorPresetKey, picked.storageKey);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('保存配色失败，请重试')),
        );
      }
    }
  }
}

class _PresetOptionCard extends StatelessWidget {
  const _PresetOptionCard({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final AppColorPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final target = AppPalette.forPreset(preset);
    return Material(
      color: selected
          ? p.accent.withValues(alpha: 0.08)
          : p.surface2.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(T.rCard),
        side: BorderSide(
          color: selected ? p.accent : p.borderSoft,
          width: selected ? 1.4 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              // Mini theme card swatch
              Container(
                width: 44,
                height: 30,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: target.bg,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: target.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      height: 8,
                      decoration: BoxDecoration(
                        color: target.accent,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 6,
                            decoration: BoxDecoration(
                              color: target.surface,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(width: 3),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: target.up,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  preset.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: p.text1,
                  ),
                ),
              ),
              if (selected)
                Icon(Icons.check_circle, size: 19, color: p.accent)
              else
                Icon(Icons.circle_outlined, size: 19, color: p.border),
            ],
          ),
        ),
      ),
    );
  }
}

class _AmountVisibilityTile extends ConsumerWidget {
  const _AmountVisibilityTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final preference = ref.watch(hideAmountsOnStartupProvider);
    return _SettingsTile(
      icon: Icons.visibility_outlined,
      iconColor: p.accent,
      title: '启动时隐藏金额',
      subtitle: '关闭时打开应用默认显示金额，总览页小眼睛可临时切换',
      trailing: Switch(
        value: preference.valueOrNull ?? false,
        onChanged: preference.hasValue
            ? (hide) async {
                try {
                  await ref
                      .read(daoProvider)
                      .setSetting(hideAmountsOnStartupKey, '$hide');
                  if (!context.mounted) return;
                  ref.read(hideAmountsProvider.notifier).state = hide;
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('保存设置失败，请重试')),
                    );
                  }
                }
              }
            : null,
      ),
    );
  }
}

class _SpotlightHoldTile extends ConsumerWidget {
  const _SpotlightHoldTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final ms =
        ref.watch(spotlightHoldMsProvider).valueOrNull ??
        defaultSpotlightHoldMs;
    return _SettingsTile(
      icon: Icons.slow_motion_video_outlined,
      iconColor: p.text2,
      title: '滚动卡停留时间',
      subtitle: '移动端总览焦点滚动卡的每项停留时长',
      trailing: Text(
        spotlightHoldLabel(ms),
        style: p.mono(size: 12.5, color: p.text2),
      ),
      showChevron: true,
      onTap: () => _pick(context, ref, ms),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref, int current) async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final p = sheetContext.palette;
        return SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Material(
                color: p.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(T.rCard + 8),
                  ),
                  side: BorderSide(color: p.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: p.border,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '滚动卡停留时间',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: p.text1,
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (final ms in spotlightHoldChoicesMs)
                        ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          title: Text(
                            spotlightHoldLabel(ms),
                            style: p.mono(
                              size: 13.5,
                              weight: ms == current
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: p.text1,
                            ),
                          ),
                          trailing: ms == current
                              ? Icon(Icons.check_circle,
                                  size: 18, color: p.accent)
                              : null,
                          onTap: () => Navigator.pop(sheetContext, ms),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (picked == null) return;
    await ref.read(daoProvider).setSetting(spotlightHoldMsKey, '$picked');
  }
}

class _NotificationsTile extends ConsumerStatefulWidget {
  const _NotificationsTile();

  @override
  ConsumerState<_NotificationsTile> createState() => _NotificationsTileState();
}

class _NotificationsTileState extends ConsumerState<_NotificationsTile> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await ref
        .read(daoProvider)
        .getSetting(AlertNotificationService.enabledKey);
    if (!mounted) return;
    setState(() => _enabled = value != 'false');
  }

  Future<void> _onChanged(bool value) async {
    setState(() => _enabled = value);
    await ref
        .read(daoProvider)
        .setSetting(
          AlertNotificationService.enabledKey,
          value ? 'true' : 'false',
        );
    if (!value) return;
    final notifications = ref.read(notificationServiceProvider);
    await notifications.init();
    final granted = await notifications.refreshPermission();
    if (!granted && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('未获得系统通知权限，请在系统设置中允许 Asset Tracker 发送通知'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _SettingsTile(
      icon: Icons.notifications_outlined,
      iconColor: p.accent,
      title: '本地通知',
      subtitle: '规则触发时推送提醒（每条规则每天最多一次）',
      trailing: Switch(
        value: _enabled ?? true,
        onChanged: _enabled == null ? null : _onChanged,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Unified Self-Hosted Server & AI tile
// ---------------------------------------------------------------------------

class _ServerAndAiTile extends ConsumerWidget {
  const _ServerAndAiTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final syncUrl = (ref.watch(_syncServerUrlProvider).valueOrNull ?? '').trim();
    final aiUrl = (ref.watch(_aiServerUrlProvider).valueOrNull ?? '').trim();
    final lastSyncAt = ref.watch(_syncLastSyncAtProvider).valueOrNull;
    final lastRev = ref.watch(_syncLastRevProvider).valueOrNull;

    final configured = syncUrl.isNotEmpty || aiUrl.isNotEmpty;
    final String subtitle;
    if (!configured) {
      subtitle = '统一配置多端数据同步、行情代理与 AI 投顾服务';
    } else if (syncUrl.isEmpty) {
      final host = Uri.tryParse(aiUrl)?.host;
      subtitle = host != null && host.isNotEmpty
          ? '仅配置独立 AI · $host'
          : '仅配置独立 AI 服务';
    } else if (lastSyncAt != null && lastSyncAt.isNotEmpty) {
      final parsed = DateTime.tryParse(lastSyncAt)?.toLocal();
      final timeStr = parsed != null
          ? '${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')} '
                '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}'
          : lastSyncAt;
      final parts = <String>['上次同步 $timeStr'];
      if (lastRev != null && lastRev.isNotEmpty) parts.add('rev #$lastRev');
      subtitle = parts.join(' · ');
    } else {
      final host = Uri.tryParse(syncUrl.isNotEmpty ? syncUrl : aiUrl)?.host;
      subtitle = host != null && host.isNotEmpty
          ? '$host · 尚未同步'
          : '已配置服务器 · 尚未同步';
    }

    return _SettingsTile(
      icon: Icons.dns_outlined,
      iconColor: configured ? p.down : p.accent,
      title: '自托管服务器与 AI',
      subtitle: subtitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: configured ? p.down : p.text3,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            configured ? '已配置' : '未配置',
            style: p.label(
              size: 12,
              color: configured ? p.down : p.text3,
            ),
          ),
        ],
      ),
      showChevron: true,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SyncSettingsPage()),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 3. Investment & Review shortcuts
// ---------------------------------------------------------------------------

class _TargetAllocationShortcutTile extends ConsumerWidget {
  const _TargetAllocationShortcutTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final raw = ref.watch(_targetAllocationRawProvider).valueOrNull;
    final customized = raw != null && raw.trim().isNotEmpty;
    return _SettingsTile(
      icon: Icons.pie_chart_outline,
      iconColor: p.accent,
      title: '资产品类目标占比',
      subtitle: '设定权益、固收、现金与商品的目标配比，用于偏离度体检',
      trailing: Text(
        customized ? '已自定义' : '默认配比',
        style: p.label(size: 12, color: p.text2),
      ),
      showChevron: true,
      onTap: () async {
        final PortfolioSummary summary =
            ref.read(summaryProvider).valueOrNull ??
            await ref.read(summaryProvider.future);
        if (!context.mounted) return;
        await showDialog<void>(
          context: context,
          builder: (_) => TargetAllocationDialog(summary: summary),
        );
      },
    );
  }
}

class _PerformanceSettingsShortcutTile extends ConsumerWidget {
  const _PerformanceSettingsShortcutTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final startDate = ref.watch(performanceStartDateProvider).valueOrNull;
    final rfRate =
        ref.watch(riskFreeRateProvider).valueOrNull ?? defaultRiskFreeRate;
    final rfStr = '${Formats.plainNum(rfRate * 100, decimals: 2)}%';
    final badge = startDate != null ? '$startDate · $rfStr' : '全部 · $rfStr';

    return _SettingsTile(
      icon: Icons.tune,
      iconColor: p.accent,
      title: '复盘口径设置',
      subtitle: '净值趋势与组合绩效的有效起始日、夏普无风险利率',
      trailing: Text(
        badge,
        style: p.mono(size: 11.5, color: p.text2),
      ),
      showChevron: true,
      onTap: () => showPerformanceSettingsDialog(
        context,
        currentStartDate: startDate,
        currentRiskFreeRate: rfRate,
      ),
    );
  }
}

class _AlertRulesShortcutTile extends ConsumerWidget {
  const _AlertRulesShortcutTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final rules = ref.watch(alertRulesProvider).valueOrNull;
    final enabledCount = rules?.where((r) => r.enabled).length ?? 0;
    return _SettingsTile(
      icon: Icons.notifications_active_outlined,
      iconColor: p.warning,
      title: '预警规则管理',
      subtitle: '查看与编辑价格异动、配置偏离与现金流提醒规则',
      trailing: Text(
        rules == null ? '' : '$enabledCount 条启用',
        style: p.label(size: 12, color: p.text2),
      ),
      showChevron: true,
      onTap: () {
        final router = GoRouter.maybeOf(context);
        if (router != null) {
          router.push('/alerts');
        } else {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const AlertsPage()),
          );
        }
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 5. About card
// ---------------------------------------------------------------------------

class _AboutCard extends ConsumerWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final version = ref.watch(appVersionProvider).valueOrNull;

    return TerminalCard(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: p.accent.withValues(alpha: 0.25)),
                ),
                child: Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 20,
                  color: p.accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Asset Tracker',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: p.text1,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '本地优先的开源资产追踪工具',
                      style: p.label(size: 11.5, color: p.text3),
                    ),
                  ],
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: version == null
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: version));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('已复制版本号 $version')),
                        );
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: p.borderSoft),
                  ),
                  child: Text(
                    version != null ? 'v$version' : '读取中…',
                    style: p.mono(
                      size: 11.5,
                      weight: FontWeight.w600,
                      color: p.text2,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: p.borderSoft),
          const SizedBox(height: 10),
          Text(
            'MIT License · github.com/squarelimber/asset-tracker\n'
            '数据默认保存在本机，本应用仅供参考，不构成投资建议。',
            style: p.label(size: 11.5, color: p.text3),
          ),
        ],
      ),
    );
  }
}
