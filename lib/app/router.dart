import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/enums.dart';
import '../ui/pages/accounts/account_detail_page.dart';
import '../ui/pages/alerts/alerts_page.dart';
import '../ui/pages/assets/assets_page.dart';
import '../ui/pages/assets/instrument_detail_page.dart';
import '../ui/pages/calendar/earnings_calendar_page.dart';
import '../ui/pages/calendar/product_earnings_calendar_page.dart';
import '../ui/pages/holdings/holding_kline_page.dart';
import '../ui/pages/markets/markets_page.dart';
import '../ui/pages/markets/kline_page.dart';
import '../ui/pages/markets/security_search_page.dart';
import '../ui/pages/portfolio/portfolio_page.dart';
import '../ui/pages/portfolio/portfolio_analysis_page.dart';
import '../ui/pages/review/review_page.dart';
import '../ui/pages/settings/settings_page.dart';
import '../ui/pages/settings/sync_settings_page.dart';
import '../ui/shell/shell_page.dart';
import '../ui/pages/stats/category_earnings_page.dart';
import '../ui/pages/transactions/transactions_page.dart';

final routerProvider = Provider<GoRouter>((ref) {
  // Keep web links in sync with the visible page after imperative navigation.
  if (kIsWeb) GoRouter.optionURLReflectsImperativeAPIs = true;
  return GoRouter(
    initialLocation: '/portfolio',
    routes: [
      ShellRoute(
        builder: (context, state, child) => ShellPage(child: child),
        routes: [
          GoRoute(
            path: '/portfolio',
            builder: (context, state) => const PortfolioPage(),
          ),
          GoRoute(
            path: '/portfolio-analysis',
            builder: (context, state) => const PortfolioAnalysisPage(),
          ),
          GoRoute(
            path: '/analysis-settings',
            builder: (context, state) => const SyncSettingsPage(focusAi: true),
          ),
          GoRoute(
            path: '/instrument',
            builder: (context, state) => InstrumentDetailPage(
              instrumentKey: state.uri.queryParameters['key'] ?? '',
            ),
          ),
          GoRoute(
            path: '/assets',
            builder: (context, state) => AssetsPage(
              initialTab: int.tryParse(state.uri.queryParameters['tab'] ?? ''),
            ),
          ),
          GoRoute(
            path: '/review',
            builder: (context, state) => ReviewPage(
              initialTab:
                  int.tryParse(state.uri.queryParameters['tab'] ?? '') ?? 0,
            ),
          ),
          GoRoute(
            path: '/holdings',
            builder: (context, state) => AssetsPage(
              initialTab: AssetsPage.instrumentsTab,
              initialQuery: state.extra as String?,
            ),
            routes: [
              GoRoute(
                path: 'product',
                builder: (context, state) => HoldingKlinePage.group(
                  holdingIds: (state.uri.queryParameters['ids'] ?? '')
                      .split(',')
                      .map(int.tryParse)
                      .whereType<int>()
                      .toList(),
                ),
              ),
              GoRoute(
                path: ':id',
                builder: (context, state) => HoldingKlinePage(
                  holdingId:
                      int.tryParse(state.pathParameters['id'] ?? '') ?? -1,
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/accounts',
            builder: (context, state) =>
                const AssetsPage(initialTab: AssetsPage.accountsTab),
            routes: [
              GoRoute(
                path: ':id',
                builder: (context, state) => AccountDetailPage(
                  accountId:
                      int.tryParse(state.pathParameters['id'] ?? '') ?? -1,
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/markets',
            builder: (context, state) => const MarketsPage(),
            routes: [
              GoRoute(
                path: 'search',
                builder: (context, state) => const SecuritySearchPage(),
              ),
              GoRoute(
                path: 'kline',
                builder: (context, state) => KlinePage(
                  initialSymbol:
                      state.uri.queryParameters['symbol'] ?? 'sh000001',
                  initialName: state.uri.queryParameters['name'],
                  initialHoldingId: int.tryParse(
                    state.uri.queryParameters['holdingId'] ?? '',
                  ),
                  fromInstrumentDetail:
                      state.uri.queryParameters['fromInstrument'] == '1',
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/stats',
            builder: (context, state) => const ReviewPage(),
          ),
          GoRoute(
            path: '/category-earnings',
            builder: (context, state) => CategoryEarningsPage(
              initialCategory: AssetCategory.fromStorageOrNull(
                state.uri.queryParameters['category'],
              ),
            ),
          ),
          GoRoute(
            path: '/earnings-calendar',
            builder: (context, state) => EarningsCalendarPage(
              initialDate: DateTime.tryParse(
                state.uri.queryParameters['date'] ?? '',
              ),
              initialMonth: DateTime.tryParse(
                '${state.uri.queryParameters['month'] ?? ''}-01',
              ),
            ),
          ),
          GoRoute(
            path: '/product-earnings',
            builder: (context, state) => ProductEarningsCalendarPage(
              initialMonth: DateTime.tryParse(
                '${state.uri.queryParameters['month'] ?? ''}-01',
              ),
            ),
          ),
          GoRoute(
            path: '/transactions',
            builder: (context, state) => TransactionsPage(
              initialDate: state.uri.queryParameters['date'],
              initialTransactionId: int.tryParse(
                state.uri.queryParameters['id'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: '/alerts',
            builder: (context, state) => const AlertsPage(),
          ),
          GoRoute(
            path: '/settings',
            builder: (context, state) => const SettingsPage(),
          ),
        ],
      ),
    ],
  );
});
