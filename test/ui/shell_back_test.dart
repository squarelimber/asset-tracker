import 'package:asset_tracker/ui/shell/shell_page.dart';
import 'package:asset_tracker/ui/components/secondary_page_back_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  Widget app(GoRouter router) => MaterialApp.router(routerConfig: router);

  GoRouter buildRouter() {
    return GoRouter(
      initialLocation: '/portfolio',
      routes: [
        ShellRoute(
          builder: (context, state, child) => ShellPage(child: child),
          routes: [
            GoRoute(
              path: '/portfolio',
              builder: (_, _) => const SizedBox(),
            ),
            GoRoute(
              path: '/transactions',
              builder: (_, _) => const SizedBox(),
            ),
          ],
        ),
      ],
    );
  }

  bool shellCanPop(WidgetTester tester) => tester
      .widget<PopScope>(find.descendant(
        of: find.byType(ShellPage),
        matching: find.byType(PopScope),
      ))
      .canPop;

  testWidgets('root page may pop (back gesture exits the app)',
      (tester) async {
    await tester.pumpWidget(app(buildRouter()));
    await tester.pumpAndSettle();

    // On 总览 the back gesture should be allowed to pop (system exits app).
    expect(shellCanPop(tester), isTrue);
  });

  testWidgets('shell-level pages block pop so back returns to overview',
      (tester) async {
    final router = buildRouter();
    await tester.pumpWidget(app(router));
    await tester.pumpAndSettle();

    router.go('/transactions');
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/transactions');

    // Simulate the Android system back gesture: on a shell-level page with
    // no back stack the PopScope must intercept it (canPop false) and the
    // onPopInvoked handler redirects to 总览.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/portfolio');
  });

  testWidgets('root page back gesture is not redirected', (tester) async {
    final router = buildRouter();
    await tester.pumpWidget(app(router));
    await tester.pumpAndSettle();

    // A back gesture on 总览 must not be intercepted-and-redirected; it is
    // left to the system (exits the app). Nothing to assert on the no-op
    // SystemNavigator in tests, but the route must stay /portfolio and no
    // redirect (which would also land on /portfolio) can be distinguished —
    // so assert the PopScope widget flag directly instead.
    final pops = find.descendant(
      of: find.byType(ShellPage),
      matching: find.byType(PopScope),
    );
    expect(tester.widget<PopScope>(pops).canPop, isTrue);
  });

  testWidgets('phone secondary page returns to originating tab', (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/holdings',
      routes: [ShellRoute(
        builder: (context, state, child) => ShellPage(child: child),
        routes: [
          GoRoute(path: '/portfolio', builder: (_, _) => const Scaffold(body: Text('overview'))),
          GoRoute(path: '/holdings', builder: (context, _) => Scaffold(
            body: TextButton(onPressed: () => context.push('/settings'), child: const Text('open settings')),
          )),
          GoRoute(path: '/settings', builder: (_, _) => const Scaffold(
            appBar: _SecondaryAppBar(),
          )),
        ],
      )],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(app(router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open settings'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/settings');
    expect(find.byTooltip('记一笔'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/holdings');
    expect(find.byTooltip('记一笔'), findsOneWidget);
    await tester.tap(find.text('open settings'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/holdings');
  });

  testWidgets('direct secondary link has a fallback back action', (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(initialLocation: '/settings', routes: [ShellRoute(
      builder: (context, state, child) => ShellPage(child: child),
      routes: [
        GoRoute(path: '/portfolio', builder: (_, _) => const Scaffold(body: Text('overview'))),
        GoRoute(path: '/settings', builder: (_, _) => const Scaffold(appBar: _SecondaryAppBar())),
      ],
    )]);
    addTearDown(router.dispose);
    await tester.pumpWidget(app(router));
    await tester.pumpAndSettle();
    expect(find.byTooltip('记一笔'), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/portfolio');
  });

  testWidgets('all 4 primary tabs are peer roots with no back arrow and exit directly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/portfolio',
      routes: [
        ShellRoute(
          builder: (context, state, child) => ShellPage(child: child),
          routes: [
            GoRoute(
              path: '/portfolio',
              builder: (_, _) => Scaffold(
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  title: const Text('总览'),
                ),
              ),
            ),
            GoRoute(
              path: '/markets',
              builder: (_, _) => Scaffold(
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  title: const Text('行情列表'),
                ),
                body: const TextField(),
              ),
            ),
            GoRoute(
              path: '/review',
              builder: (_, _) => Scaffold(
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  title: const Text('复盘'),
                ),
              ),
            ),
            GoRoute(
              path: '/assets',
              builder: (context, _) => Scaffold(
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  title: const Text('资产列表'),
                ),
                body: Column(
                  children: [
                    const TextField(),
                    TextButton(
                      onPressed: () => context.push('/assets/7'),
                      child: const Text('资产七'),
                    ),
                  ],
                ),
              ),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (_, _) =>
                      Scaffold(appBar: AppBar(title: const Text('资产详情'))),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(app(router));
    await tester.pumpAndSettle();

    // Switching between any of the 4 peer tabs must not push history or show a back arrow.
    for (final (label, expectedPath) in [
      ('行情', '/markets'),
      ('复盘', '/review'),
      ('资产', '/assets'),
    ]) {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, expectedPath);
      expect(router.canPop(), isFalse);
      expect(shellCanPop(tester), isTrue);
      expect(find.byType(BackButton), findsNothing);
    }

    // Detail page pushed from /assets still pops back to /assets with state preserved.
    await tester.enterText(find.byType(TextField), '银行');
    await tester.tap(find.text('资产七'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/assets/7');
    expect(router.canPop(), isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/assets');
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      '银行',
    );
    // Once back on /assets, it is a peer root again (back exits to home screen).
    expect(router.canPop(), isFalse);
    expect(shellCanPop(tester), isTrue);

    // Secondary detail pages hide the phone bottom nav; navigating to another
    // primary tab resets to that peer root and restores the bottom nav.
    await tester.tap(find.text('资产七'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('记一笔'), findsNothing);
    router.go('/markets');
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/markets');
    expect(router.canPop(), isFalse);
    expect(shellCanPop(tester), isTrue);
    expect(find.byTooltip('记一笔'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
}

class _SecondaryAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _SecondaryAppBar();

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    leading: const SecondaryPageBackButton(),
    title: const Text('Settings'),
  );
}
