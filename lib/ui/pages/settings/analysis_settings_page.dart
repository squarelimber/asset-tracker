import 'package:flutter/material.dart';

import 'sync_settings_page.dart';

/// Backward-compatible alias for `/analysis-settings` and direct callers.
/// Sync and AI Advisor share the unified [SyncSettingsPage] ("服务器与 AI").
class AnalysisSettingsPage extends StatelessWidget {
  const AnalysisSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => const SyncSettingsPage(focusAi: true);
}
