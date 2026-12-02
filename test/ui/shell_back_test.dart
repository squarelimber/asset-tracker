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
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/holdings');
    expect(find.byType(NavigationBar), findsOneWidget);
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
    expect(find.byType(NavigationBar), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/portfolio');
  });

  testWidgets('phone back skips sibling tabs and preserves the detail origin', (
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
            GoRoute(path: '/portfolio', builder: (_, _) => const Scaffold()),
            GoRoute(
              path: '/holdings',
              builder: (_, _) => Scaffold(
                appBar: AppBar(title: const Text('持仓列表')),
                body: const TextField(),
              ),
            ),
            GoRoute(
              path: '/accounts',
              builder: (context, _) => Scaffold(
                appBar: AppBar(title: const Text('账户列表')),
                body: Column(
                  children: [
                    const TextField(),
                    TextButton(
                      onPressed: () => context.push('/accounts/7'),
                      child: const Text('账户七'),
                    ),
                  ],
                ),
              ),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (_, _) =>
                      Scaffold(appBar: AppBar(title: const Text('账户详情'))),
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

    await tester.tap(find.widgetWithText(NavigationDestination, '持仓'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, '账户'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '银行');
    await tester.tap(find.widgetWithText(NavigationDestination, '账户'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('账户七'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/accounts/7');

    Future<void> back() async {
      if (Theme.of(tester.element(find.byType(NavigationBar))).platform ==
          TargetPlatform.iOS) {
        await tester.dragFrom(const Offset(1, 300), const Offset(320, 0));
      } else {
        await tester.binding.handlePopRoute();
      }
      await tester.pumpAndSettle();
    }

    await back();
    expect(router.state.uri.path, '/accounts');
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      '银行',
    );
    await back();
    expect(router.state.uri.path, '/portfolio');
    expect(router.canPop(), isFalse);

    router.go('/accounts/7');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/accounts');
    await tester.tap(find.text('账户七'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, '持仓'));
    await tester.pumpAndSettle();
    await back();
    expect(router.state.uri.path, '/portfolio');
    expect(router.canPop(), isFalse);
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
