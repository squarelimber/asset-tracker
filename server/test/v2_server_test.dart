import 'dart:convert';
import 'dart:io';

import 'package:asset_sync_server/analysis_chat.dart';
import 'package:asset_sync_server/market_proxy.dart';
import 'package:asset_sync_server/portfolio_analysis.dart';
import 'package:asset_sync_server/sync_store.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../bin/server.dart' show buildServerHandler;

void main() {
  group('v2 SyncStore revisions, rollback, backup & event log', () {
    late Directory tmpDir;
    late SyncStore store;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('asset_sync_v2_');
      store = SyncStore('${tmpDir.path}/sync.sqlite', maxRevisions: 3);
    });

    tearDown(() {
      store.close();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    test('archives revisions with cap and rolls back cleanly to a forward rev', () {
      store.write({'v': 1}, [], deviceId: 'phone-1');
      store.write({'v': 2}, [], baseRev: 1, deviceId: 'pc-1');
      store.write({'v': 3}, [], baseRev: 2, deviceId: 'phone-1');
      store.write({'v': 4}, [], baseRev: 3, deviceId: 'pc-1');

      // Cap = 3 keeps rev 4, 3, 2 and prunes rev 1.
      final revs = store.listRevisions();
      expect(revs.map((r) => r['rev']), [4, 3, 2]);
      expect(store.readRevision(1), isNull);

      final rolled = store.rollbackTo(2, deviceId: 'admin');
      expect(rolled, isNotNull);
      expect(rolled!.rev, 5);
      expect(rolled.restoredFrom, 2);
      expect(store.read()!.rev, 5);
      expect(store.read()!.snapshot, {'v': 2});
    });

    test('backupTo creates a readable point-in-time SQLite snapshot', () {
      store.write({'accounts': [{'id': 1, 'name': '主卡'}]}, []);
      final backupPath = '${tmpDir.path}/backups/snap.sqlite';
      store.backupTo(backupPath);
      expect(File(backupPath).existsSync(), isTrue);

      final restored = SyncStore(backupPath);
      addTearDown(restored.close);
      expect(restored.read()!.rev, 1);
      expect((restored.read()!.snapshot['accounts'] as List).single['name'], '主卡');
    });

    test('appendEvents is idempotent and readEvents paginates by seq', () {
      final first = store.appendEvents([
        {
          'eventId': '019b0000-0001-7000-8000-000000000001',
          'entityTable': 'accounts',
          'entityUuid': 'acc-1',
          'op': 'upsert',
          'payload': {'name': '证券'},
          'hlc': '2026-12-09T00:00:00.000Z:0:dev1',
          'deviceId': 'dev1',
        },
        {
          'eventId': '019b0000-0002-7000-8000-000000000002',
          'entityTable': 'holdings',
          'entityUuid': 'h-1',
          'op': 'upsert',
          'payload': {'name': '黄金ETF'},
          'hlc': '2026-12-09T00:00:01.000Z:0:dev1',
          'deviceId': 'dev1',
        },
      ]);
      expect(first.accepted, 2);
      expect(first.duplicates, 0);
      expect(first.lastSeq, 2);

      // Re-sending event 1 + adding event 3 deduplicates event 1.
      final second = store.appendEvents([
        {
          'eventId': '019b0000-0001-7000-8000-000000000001',
          'entityTable': 'accounts',
          'entityUuid': 'acc-1',
          'op': 'upsert',
          'payload': {'name': '证券'},
          'hlc': '2026-12-09T00:00:00.000Z:0:dev1',
          'deviceId': 'dev1',
        },
        {
          'eventId': '019b0000-0003-7000-8000-000000000003',
          'entityTable': 'holdings',
          'entityUuid': 'h-1',
          'op': 'delete',
          'payload': {},
          'hlc': '2026-12-09T00:00:02.000Z:0:dev2',
          'deviceId': 'dev2',
        },
      ]);
      expect(second.accepted, 1);
      expect(second.duplicates, 1);
      expect(second.lastSeq, greaterThan(first.lastSeq));

      final page1 = store.readEvents(sinceSeq: 0, limit: 2);
      expect(page1.events.length, 2);
      expect(page1.hasMore, isTrue);
      expect(page1.lastSeq, 2);

      final page2 = store.readEvents(sinceSeq: page1.lastSeq, limit: 2);
      expect(page2.events.length, 1);
      expect(page2.hasMore, isFalse);
      expect(page2.lastSeq, second.lastSeq);
      expect(page2.events.single['op'], 'delete');
    });
  });

  group('v2 Server HTTP endpoints (revisions, events, market proxy)', () {
    late Directory tmpDir;
    late SyncStore store;
    late Handler handler;
    var upstreamCalls = 0;

    setUp(() {
      upstreamCalls = 0;
      tmpDir = Directory.systemTemp.createTempSync('asset_http_v2_');
      store = SyncStore('${tmpDir.path}/sync.sqlite');
      final proxy = MarketProxyService(
        store.database,
        clock: () => DateTime.utc(2026, 12, 9, 6, 0),
        httpGet: (uri, {headers}) async {
          upstreamCalls++;
          final url = uri.toString();
          if (url.contains('whUSDCNY')) {
            final fxFields = List.filled(16, '0');
            fxFields[1] = '美元人民币';
            fxFields[3] = '7.21';
            fxFields[6] = '7.20';
            fxFields[12] = '0.01';
            fxFields[13] = '0.14';
            return (
              statusCode: 200,
              bodyBytes: utf8.encode('v_whUSDCNY="${fxFields.join('~')}";'),
            );
          }
          if (url.contains('qt.gtimg.cn')) {
            final f = List.filled(34, '0');
            f[3] = '6.185';
            f[4] = '6.112';
            f[30] = '20261209143500';
            f[31] = '0.073';
            f[32] = '1.19';
            final body = 'v_sh518880="${f.join('~')}";';
            return (statusCode: 200, bodyBytes: latin1.encode(body));
          }
          if (url.contains('newfqkline')) {
            final body = jsonEncode({
              'code': 0,
              'data': {
                'sh518880': {
                  'qfqday': [
                    ['2026-12-01', '6.00', '6.05', '6.08', '5.98', '1000'],
                    ['2026-12-02', '6.05', '6.12', '6.15', '6.03', '1200'],
                  ],
                },
              },
            });
            return (statusCode: 200, bodyBytes: utf8.encode(body));
          }
          if (url.contains('push2his.eastmoney.com')) {
            final body = jsonEncode({
              'data': {
                'klines': ['2026-01-05,3400', '2026-01-06,3420'],
              },
            });
            return (statusCode: 200, bodyBytes: utf8.encode(body));
          }
          if (url.contains('smartbox')) {
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({'code': 0, 'data': {'stock': []}})),
            );
          }
          if (url.contains('FundMNFInfo')) {
            final body = jsonEncode({
              'Datas': [
                {
                  'FCODE': '630002',
                  'SHORTNAME': '华商盛世成长混合',
                  'NAV': '4.812',
                  'NAVCHGRT': '1.25',
                  'PDATE': '2026-12-08',
                },
              ],
            });
            return (statusCode: 200, bodyBytes: utf8.encode(body));
          }
          return (statusCode: 404, bodyBytes: <int>[]);
        },
      );
      final analysis = PortfolioAnalysisService(const {});
      handler = buildServerHandler(
        store: store,
        analysis: analysis,
        chat: AnalysisChatService(analysis),
        marketProxy: proxy,
        token: 'secret-token',
      );
    });

    tearDown(() {
      store.close();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    Map<String, String> authHeaders([String deviceId = 'dev-a']) => {
      'authorization': 'Bearer secret-token',
      'content-type': 'application/json',
      'x-device-id': deviceId,
    };

    test('PUT /api/sync -> GET /api/sync/revisions -> POST /api/sync/rollback', () async {
      await handler(Request(
        'PUT',
        Uri.parse('http://localhost/api/sync'),
        headers: authHeaders('phone'),
        body: jsonEncode({'snapshot': {'tag': 'first'}, 'tombstones': []}),
      ));
      await handler(Request(
        'PUT',
        Uri.parse('http://localhost/api/sync'),
        headers: authHeaders('desktop'),
        body: jsonEncode({'snapshot': {'tag': 'bad'}, 'tombstones': [], 'baseRev': 1}),
      ));

      final listRes = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/sync/revisions'),
        headers: authHeaders(),
      ));
      expect(listRes.statusCode, 200);
      final listBody = jsonDecode(await listRes.readAsString()) as Map<String, dynamic>;
      expect(listBody['currentRev'], 2);
      expect((listBody['revisions'] as List).length, 2);
      expect((listBody['revisions'] as List).first['deviceId'], 'desktop');

      final rbRes = await handler(Request(
        'POST',
        Uri.parse('http://localhost/api/sync/rollback'),
        headers: authHeaders('phone'),
        body: jsonEncode({'targetRev': 1}),
      ));
      expect(rbRes.statusCode, 200);
      final rbBody = jsonDecode(await rbRes.readAsString()) as Map<String, dynamic>;
      expect(rbBody['rev'], 3);
      expect(rbBody['restoredFrom'], 1);

      final getRes = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/sync'),
        headers: authHeaders(),
      ));
      final getBody = jsonDecode(await getRes.readAsString()) as Map<String, dynamic>;
      expect(getBody['snapshot'], {'tag': 'first'});
    });

    test('rollbackTo re-stamps restored rows and synthesizes rowKey tombstones for newer rows', () async {
      final oldTs = '2026-12-01T00:00:00.000Z';
      final newTs = '2026-12-10T00:00:00.000Z';
      await handler(Request(
        'PUT',
        Uri.parse('http://localhost/api/sync'),
        headers: authHeaders('phone'),
        body: jsonEncode({
          'snapshot': {
            'accounts': [
              {'id': 1, 'name': 'A', 'updatedAt': oldTs},
            ],
            'holdings': [
              {'id': 10, 'name': 'OldCash', 'updatedAt': oldTs},
            ],
          },
          'tombstones': [],
        }),
      ));
      await handler(Request(
        'PUT',
        Uri.parse('http://localhost/api/sync'),
        headers: authHeaders('desktop'),
        body: jsonEncode({
          'baseRev': 1,
          'snapshot': {
            'accounts': [
              {'id': 1, 'name': 'A', 'updatedAt': oldTs},
            ],
            'holdings': [
              {'id': 10, 'name': 'OldCash', 'updatedAt': newTs},
              {'id': 20, 'name': 'NewBadHolding', 'updatedAt': newTs},
            ],
          },
          'tombstones': [],
        }),
      ));

      final rbRes = await handler(Request(
        'POST',
        Uri.parse('http://localhost/api/sync/rollback'),
        headers: authHeaders('phone'),
        body: jsonEncode({'targetRev': 1}),
      ));
      expect(rbRes.statusCode, 200);

      final head = store.read()!;
      final restoredHoldings = head.snapshot['holdings'] as List;
      expect(restoredHoldings, hasLength(1));
      final restoredUpdatedAt =
          (restoredHoldings.single as Map)['updatedAt'] as String;
      expect(restoredUpdatedAt.compareTo(newTs) > 0, isTrue);

      final tomb = head.tombstones
          .cast<Map<String, dynamic>>()
          .firstWhere((t) => t['table'] == 'holdings' && t['rowKey'] == '20');
      expect((tomb['deletedAt'] as String).compareTo(newTs) > 0, isTrue);
    });

    test('market proxy resolves lowercase forex symbols on first cache miss', () async {
      final res = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/quotes?source=forex&symbols=usd'),
        headers: authHeaders(),
      ));
      expect(res.statusCode, 200);
      final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
      final quote = (body['quotes'] as List).single as Map<String, dynamic>;
      expect(quote['ok'], isTrue);
      expect(quote['price'], closeTo(7.21, 1e-6));
    });

    test('POST and GET /api/sync/events round-trip incremental events', () async {
      final postRes = await handler(Request(
        'POST',
        Uri.parse('http://localhost/api/sync/events'),
        headers: authHeaders('dev-a'),
        body: jsonEncode({
          'events': [
            {
              'eventId': '019b0000-0010-7000-8000-000000000010',
              'entityTable': 'transactions',
              'entityUuid': 'tx-1',
              'op': 'upsert',
              'payload': {'amount': 1000},
              'hlc': '2026-12-09T01:00:00.000Z:0:dev-a',
            },
          ],
        }),
      ));
      expect(postRes.statusCode, 200);
      final postBody = jsonDecode(await postRes.readAsString()) as Map<String, dynamic>;
      expect(postBody['accepted'], 1);
      expect(postBody['lastSeq'], 1);

      final getRes = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/sync/events?since=0'),
        headers: authHeaders('dev-b'),
      ));
      expect(getRes.statusCode, 200);
      final getBody = jsonDecode(await getRes.readAsString()) as Map<String, dynamic>;
      expect((getBody['events'] as List).length, 1);
      expect((getBody['events'] as List).single['entityUuid'], 'tx-1');
    });

    test('market proxy caches quotes, history, calendar, and falls back to Eastmoney on search', () async {
      // 1. Quotes + 30s cache hit
      final q1 = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/quotes?source=sina&symbols=sh518880'),
        headers: authHeaders(),
      ));
      expect(q1.statusCode, 200);
      final q1Body = jsonDecode(await q1.readAsString()) as Map<String, dynamic>;
      expect((q1Body['quotes'] as List).single['price'], 6.185);
      expect(upstreamCalls, 1);

      final q2 = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/quotes?source=sina&symbols=sh518880'),
        headers: authHeaders(),
      ));
      expect(q2.statusCode, 200);
      expect(upstreamCalls, 1); // served from cache!

      // 2. History + persistent SQLite coverage hit
      final h1 = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/history?source=sina&symbol=sh518880&from=2026-12-01&to=2026-12-02'),
        headers: authHeaders(),
      ));
      expect(h1.statusCode, 200);
      final h1Body = jsonDecode(await h1.readAsString()) as Map<String, dynamic>;
      expect(h1Body['prices'], {'2026-12-01': 6.05, '2026-12-02': 6.12});
      expect(upstreamCalls, 2);

      final h2 = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/history?source=sina&symbol=sh518880&from=2026-12-01&to=2026-12-02'),
        headers: authHeaders(),
      ));
      expect(h2.statusCode, 200);
      expect(upstreamCalls, 2); // served from SQLite history cache!

      // 2b. Disjoint history ranges must NOT falsely merge into one continuous
      // coverage span over the unfetched middle gap.
      final hOld = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/history?source=sina&symbol=sh518880&from=2025-01-01&to=2025-01-10'),
        headers: authHeaders(),
      ));
      expect(hOld.statusCode, 200);
      expect(upstreamCalls, 3);

      final hMidGap = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/history?source=sina&symbol=sh518880&from=2025-06-01&to=2025-06-10'),
        headers: authHeaders(),
      ));
      expect(hMidGap.statusCode, 200);
      expect(upstreamCalls, 4); // middle gap must hit upstream, not fake cache!

      // 2c. Recent coverage (2026-12-01..2026-12-02) must still be served from
      // cache even after querying an older disjoint range (2025-01-01..2025-01-10).
      final hRecentAgain = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/history?source=sina&symbol=sh518880&from=2026-12-01&to=2026-12-02'),
        headers: authHeaders(),
      ));
      expect(hRecentAgain.statusCode, 200);
      expect(upstreamCalls, 4);

      // 3. Calendar + cache hit
      final c1 = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/calendar?year=2026'),
        headers: authHeaders(),
      ));
      expect(c1.statusCode, 200);
      expect(jsonDecode(await c1.readAsString())['days'], ['2026-01-05', '2026-01-06']);
      expect(upstreamCalls, 5);

      // 4. Search with Eastmoney fund fallback
      final s1 = await handler(Request(
        'GET',
        Uri.parse('http://localhost/api/market/search?q=630002&includeFunds=true'),
        headers: authHeaders(),
      ));
      expect(s1.statusCode, 200);
      final s1Body = jsonDecode(await s1.readAsString()) as Map<String, dynamic>;
      expect((s1Body['results'] as List).single['name'], '华商盛世成长混合');
    });

    test('market proxy infers HKD/USD currencies, handles mixed-case CoinGecko IDs, and fetches gold/US history', () async {
      final seenUrls = <String>[];
      final customProxy = MarketProxyService(
        store.database,
        httpGet: (uri, {headers}) async {
          final url = Uri.decodeFull(uri.toString());
          seenUrls.add(url);
          if (url.contains('qt.gtimg.cn/q=hk00700')) {
            final f = List.filled(34, '0');
            f[3] = '400.0';
            f[4] = '395.0';
            f[30] = '2026-12-15 16:00:00';
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(
                'v_hk00700="${f.join('~')}";v_usAAPL="${f.join('~')}";',
              ),
            );
          }
          if (url.contains('qt.gtimg.cn/q=usAAPL')) {
            final f = List.filled(34, '0');
            f[2] = 'AAPL.OQ';
            f[3] = '230.0';
            return (statusCode: 200, bodyBytes: utf8.encode('v_usAAPL="${f.join('~')}";'));
          }
          if (url.contains('coingecko.com')) {
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({'bitcoin': {'cny': 700000.0, 'cny_24h_change': 2.0}})),
            );
          }
          if (url.contains('secid=122.XAU')) {
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({
                'data': {
                  'klines': ['2026-12-10,2650.00'],
                },
              })),
            );
          }
          if (url.contains('whUSDCNY,day') && url.contains(',bfq')) {
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({
                'data': {
                  'whUSDCNY': {
                    'day': [['2026-12-10', '7.20', '7.22', '7.25', '7.18', '0']],
                  },
                },
              })),
            );
          }
          if (url.contains('usAAPL.OQ,day')) {
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({
                'data': {
                  'usAAPL.OQ': {
                    'qfqday': [['2026-12-10', '228.0', '231.5', '232.0', '227.0', '100']],
                  },
                },
              })),
            );
          }
          return (statusCode: 404, bodyBytes: <int>[]);
        },
      );

      final quotes = await customProxy.fetchQuotes('sina', ['hk00700', 'usAAPL.OQ']);
      expect(quotes[0]['currency'], 'HKD');
      expect(quotes[1]['currency'], 'USD');
      expect(quotes[1]['symbol'], 'usAAPL.OQ');

      final cg = await customProxy.fetchQuotes('coingecko', ['Bitcoin']);
      expect(cg.single['ok'], isTrue);
      expect(cg.single['price'], closeTo(700000.0, 1e-6));

      final goldHist = await customProxy.fetchHistory('sge', 'AU99.99', '2026-12-10', '2026-12-10');
      expect(goldHist['2026-12-10'], closeTo(2650.0 * 7.22 / 31.1034768, 1e-4));

      final usHist = await customProxy.fetchHistory('sina', 'usAAPL', '2026-12-10', '2026-12-10');
      expect(usHist['2026-12-10'], closeTo(231.5, 1e-6));
    });

    test('market proxy parses single-field calendar dates, preserves 0.00% flat-day fund quotes, and avoids caching unsettled today', () async {
      var now = DateTime.utc(2026, 12, 10, 6, 0); // 14:00 Beijing time on 2026-12-10
      var historyCalls = 0;
      final customProxy = MarketProxyService(
        store.database,
        clock: () => now,
        httpGet: (uri, {headers}) async {
          final url = Uri.decodeFull(uri.toString());
          if (url.contains('push2his.eastmoney.com') && url.contains('fields2=f51')) {
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({
                'data': {
                  'klines': ['2027-01-04', '2027-01-05'],
                },
              })),
            );
          }
          if (url.contains('fundmobapi.eastmoney.com')) {
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({
                'Datas': [
                  {
                    'FCODE': '000001',
                    'SHORTNAME': '稳健债基',
                    'PDATE': '2026-12-10',
                    'NAV': '1.5000',
                    'NAVCHGRT': '0.00',
                  },
                ],
              })),
            );
          }
          if (url.contains('newfqkline')) {
            historyCalls++;
            final rows = <List<String>>[
              ['2026-12-09', '6.00', '6.05', '6.10', '5.98', '100'],
              if (now.day >= 11)
                ['2026-12-10', '6.05', '6.18', '6.20', '6.02', '100'],
            ];
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({
                'data': {
                  'sh518880': {'qfqday': rows},
                },
              })),
            );
          }
          return (statusCode: 404, bodyBytes: <int>[]);
        },
      );

      // 1. Single-field f51 calendar payload (no commas) must parse all dates.
      final cal = await customProxy.fetchCalendar(2027);
      expect(cal, ['2027-01-04', '2027-01-05']);

      // 2. Flat 0.00% Eastmoney fund quote must still expose prevClose & change = 0.0.
      final quotes = await customProxy.fetchQuotes('eastmoney', ['000001']);
      expect(quotes.single['ok'], isTrue);
      expect(quotes.single['prevClose'], closeTo(1.5, 1e-6));
      expect(quotes.single['change'], closeTo(0.0, 1e-6));

      // 3. Unsettled today (2026-12-10) must NOT be permanently cached as empty
      // once the clock rolls past midnight to 2026-12-11.
      final day1 = await customProxy.fetchHistory(
        'sina',
        'sh518880',
        '2026-12-09',
        '2026-12-10',
      );
      expect(day1, {'2026-12-09': 6.05});
      expect(historyCalls, 1);

      now = DateTime.utc(2026, 12, 11, 2, 0);
      final day2 = await customProxy.fetchHistory(
        'sina',
        'sh518880',
        '2026-12-09',
        '2026-12-10',
      );
      expect(day2, {'2026-12-09': 6.05, '2026-12-10': 6.18});
      expect(historyCalls, 2);
    });

    test('rollbackTo strictly advances whole-second timestamp past a same-second HEAD write', () async {
      final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final sameSecFuture = DateTime.fromMillisecondsSinceEpoch(
        (nowSec + 2) * 1000,
        isUtc: true,
      ).toIso8601String();
      store.write(
        {
          'holdings': [
            {'id': 1, 'name': 'V1', 'updatedAt': '2026-12-01T00:00:00.000Z'},
          ],
        },
        [],
        deviceId: 'phone',
      );
      store.write(
        {
          'holdings': [
            {'id': 1, 'name': 'V2', 'updatedAt': sameSecFuture},
          ],
        },
        [],
        baseRev: 1,
        deviceId: 'desktop',
      );

      final rolled = store.rollbackTo(1, deviceId: 'phone');
      expect(rolled, isNotNull);
      final restoredTs =
          ((store.read()!.snapshot['holdings'] as List).single as Map)['updatedAt']
              as String;
      expect(restoredTs.endsWith('.000Z'), isTrue);
      expect(restoredTs.compareTo(sameSecFuture) > 0, isTrue);
    });

    test('market proxy does not prematurely mark delayed Eastmoney yesterday NAV as covered', () async {
      var published10 = false;
      var fundCalls = 0;
      final customProxy = MarketProxyService(
        store.database,
        clock: () => DateTime.utc(2026, 12, 11, 2, 0), // 10:00 CST on 12-11
        httpGet: (uri, {headers}) async {
          final url = uri.toString();
          if (url.contains('api.fund.eastmoney.com/f10/lsjz')) {
            fundCalls++;
            final items = <Map<String, dynamic>>[
              {'FSRQ': '2026-12-09', 'DWJZ': '1.00'},
              if (published10) {'FSRQ': '2026-12-10', 'DWJZ': '1.04'},
            ];
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(
                jsonEncode({
                  'Data': {'LSJZList': items},
                }),
              ),
            );
          }
          return (statusCode: 404, bodyBytes: <int>[]);
        },
      );

      final first = await customProxy.fetchHistory(
        'eastmoney',
        '000001',
        '2026-12-09',
        '2026-12-10',
      );
      expect(first, {'2026-12-09': 1.00});
      expect(fundCalls, 1);

      published10 = true;
      final second = await customProxy.fetchHistory(
        'eastmoney',
        '000001',
        '2026-12-09',
        '2026-12-10',
      );
      expect(second, {'2026-12-09': 1.00, '2026-12-10': 1.04});
      expect(fundCalls, 2);
    });

    test('market proxy parses HK slash quoteDate and does not poison history coverage on partial pagination failure', () async {
      var failPage2 = true;
      var page2Calls = 0;
      final customProxy = MarketProxyService(
        store.database,
        clock: () => DateTime.utc(2026, 12, 15, 2, 0),
        httpGet: (uri, {headers}) async {
          final url = uri.toString();
          if (url.contains('qt.gtimg.cn/q=hk00700')) {
            final f = List.filled(34, '0');
            f[3] = '410.0';
            f[4] = '405.0';
            f[30] = '2026/10/13 16:08:06';
            return (statusCode: 200, bodyBytes: utf8.encode('v_hk00700="${f.join('~')}";'));
          }
          if (url.contains('api.fund.eastmoney.com/f10/lsjz')) {
            final page = int.tryParse(uri.queryParameters['pageIndex'] ?? '1') ?? 1;
            if (page == 1) {
              // Return a full 50-row page so proxy requests page 2.
              final rows = [
                for (var i = 0; i < 50; i++)
                  {
                    'FSRQ': DateTime.utc(2026, 12, 10)
                        .subtract(Duration(days: i))
                        .toIso8601String()
                        .substring(0, 10),
                    'DWJZ': '1.20',
                  },
              ];
              return (
                statusCode: 200,
                bodyBytes: utf8.encode(jsonEncode({'Data': {'LSJZList': rows}})),
              );
            }
            page2Calls++;
            if (failPage2) return (statusCode: 502, bodyBytes: <int>[]);
            return (
              statusCode: 200,
              bodyBytes: utf8.encode(jsonEncode({
                'Data': {
                  'LSJZList': [
                    {'FSRQ': '2026-09-01', 'DWJZ': '1.05'},
                  ],
                },
              })),
            );
          }
          return (statusCode: 404, bodyBytes: <int>[]);
        },
      );

      // 1. HK slash quoteDate parses cleanly to yyyy-MM-dd.
      final hk = (await customProxy.fetchQuotes('sina', ['hk00700'])).single;
      expect(hk['quoteDate'], '2026-10-13');

      // 2. Partial page-2 failure must NOT poison coverage over 2026-09-01..2026-12-10.
      final partial = await customProxy.fetchHistory(
        'eastmoney',
        '000999',
        '2026-09-01',
        '2026-12-10',
      );
      expect(partial.containsKey('2026-12-10'), isTrue);
      expect(partial.containsKey('2026-09-01'), isFalse);
      expect(page2Calls, 1);

      failPage2 = false;
      final complete = await customProxy.fetchHistory(
        'eastmoney',
        '000999',
        '2026-09-01',
        '2026-12-10',
      );
      expect(complete['2026-09-01'], closeTo(1.05, 1e-6));
      expect(page2Calls, 2);
    });
  });
}
