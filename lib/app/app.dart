import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/ui_prefs.dart';
import 'providers.dart';
import 'router.dart';
import 'theme.dart';

class AssetTrackerApp extends ConsumerWidget {
  const AssetTrackerApp({
    super.key,
    this.initialColorPreset = AppColorPreset.graphite,
  });

  final AppColorPreset initialColorPreset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final preset =
        ref.watch(appColorPresetProvider).valueOrNull ?? initialColorPreset;
    return MaterialApp.router(
      title: 'Asset Tracker',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.forPreset(preset),
      themeAnimationDuration: Duration.zero,
      routerConfig: router,
      builder: kIsWeb
          ? null
          : (context, child) => CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
                    router.routerDelegate.popRoute,
                const SingleActivator(LogicalKeyboardKey.browserBack):
                    router.routerDelegate.popRoute,
              },
              child: child!,
            ),
    );
  }
}
