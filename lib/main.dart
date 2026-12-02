import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/ui_prefs.dart';
import 'data/asset_dao.dart';
import 'data/database.dart';
import 'services/alert_notification_service.dart';
import 'services/data_migration_service.dart';
import 'services/notification_service.dart';
import 'sync/sync_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppDatabase db;
  bool hideAmountsOnStartup;
  AppColorPreset colorPresetOnStartup;
  try {
    db = AppDatabase();
    await DataMigrationService(db).run();
    final dao = AssetDao(db);
    hideAmountsOnStartup =
        await dao.getSetting(hideAmountsOnStartupKey) == 'true';
    colorPresetOnStartup = AppColorPreset.fromStorage(
      await dao.getSetting(appColorPresetKey),
    );
  } catch (e) {
    // A corrupt or unreadable database must not leave a dead app: show a
    // recoverable error screen instead of crashing before the first frame.
    runApp(_FatalStartupErrorApp(error: e));
    return;
  }
  // The history provider watches the dirty-flag settings row, so a sync
  // that merges source rows invalidates derived snapshots this session
  // (including the startup auto-sync) without a container handle here.
  await _autoSyncIfConfigured(AssetDao(db));
  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        hideAmountsProvider.overrideWith((ref) => hideAmountsOnStartup),
      ],
      child: AssetTrackerApp(initialColorPreset: colorPresetOnStartup),
    ),
  );
  // After the first frame: evaluate alert rules and show a local
  // notification for anything newly fired (e.g. the monthly cashflow
  // reminder). Deferred so the Android permission dialog never appears
  // over the launch screen.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(_checkAlerts(AssetDao(db)));
  });
}

/// Minimal error screen shown when the database cannot be opened or
/// migrated. Keep the local database available for recovery.
class _FatalStartupErrorApp extends StatelessWidget {
  const _FatalStartupErrorApp({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SelectableText(
              '数据库初始化失败：$error\n\n'
              '请关闭其他应用窗口或标签页后重新打开。如仍无法进入，请保留本地应用数据和上方错误信息。',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}

/// Background silent sync on startup when enabled in the sync settings.
/// Runs detached so a slow server never blocks the UI. When the sync
/// merges source rows it flips the history dirty flag, which
/// [historySyncProvider] watches — derived snapshots rebuild in-session.
Future<void> _autoSyncIfConfigured(AssetDao dao) async {
  try {
    final auto = await dao.getSetting(SyncSettingsKeys.autoSync);
    if (auto != 'true') return;
    unawaited(SyncService(dao).sync());
  } catch (_) {
    // Startup must never fail because of sync configuration.
  }
}

/// Evaluates alert rules once at startup and shows a local notification for
/// each newly fired event. Runs detached: a permission prompt or a slow DB
/// must never block the UI.
Future<void> _checkAlerts(AssetDao dao) async {
  try {
    final enabled = await dao.getSetting(AlertNotificationService.enabledKey);
    if (enabled == 'false') return; // don't prompt for OS permission either
    await notificationService.init();
    await AlertNotificationService(dao, notificationService).checkAndNotify();
  } catch (_) {
    // Startup must never fail because of notifications.
  }
}
