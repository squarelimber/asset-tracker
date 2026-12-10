import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/responsive.dart';

/// Phone top-right action on Overview: settings only.
/// Transactions live directly in the Assets page's `流水` tab.
class OverviewAppBarActions extends ConsumerWidget {
  const OverviewAppBarActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Desktop secondary destinations already live in the persistent sidebar.
    if (Responsive.isDesktop(context)) return const SizedBox.shrink();
    return IconButton(
      tooltip: '设置',
      icon: const Icon(Icons.settings_outlined),
      onPressed: () => context.push('/settings'),
    );
  }
}
