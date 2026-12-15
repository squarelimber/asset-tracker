import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:sqlite3/open.dart' show OperatingSystem, open;

import 'package:asset_sync_server/body_reader.dart';
import 'package:asset_sync_server/rate_limit.dart';
import 'package:asset_sync_server/portfolio_analysis.dart';
import 'package:asset_sync_server/analysis_chat.dart';
import 'package:asset_sync_server/analysis_diagnostics.dart';
import 'package:asset_sync_server/market_proxy.dart';
import 'package:asset_sync_server/sync_store.dart';

/// AssetTracker sync server.
///
/// Protocol (single-user, last-write-wins, whole-snapshot exchange):
///   GET /api/sync        -> {rev, snapshot, tombstones}
///   PUT /api/sync        -> body {snapshot, tombstones, baseRev?};
///                           returns {rev}, or 409 {rev} when baseRev
///                           does not match the current revision.
///
/// Authentication: `Authorization: Bearer <token>` against the
/// ASSET_SYNC_TOKEN environment variable. The server binds to 127.0.0.1 by
/// default (override with HOST); binding to a non-loopback address without
/// a token is refused, including inside containers.
Future<void> main(List<String> args) async {
  // Debian's libsqlite3-0 runtime package ships only the versioned
  // libsqlite3.so.0; the sqlite3 package's default 'libsqlite3.so' lookup
  // fails in a container, so load the versioned library explicitly.
  open.overrideFor(
    OperatingSystem.linux,
    () => DynamicLibrary.open('libsqlite3.so.0'),
  );

  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8787;
  final hostEnv = Platform.environment['HOST'] ?? '127.0.0.1';
  final dbPath = Platform.environment['SYNC_DB_PATH'] ?? 'sync_state.sqlite';
  final configuredToken = Platform.environment['ASSET_SYNC_TOKEN']?.trim();
  final token =
      configuredToken == null || configuredToken.isEmpty ? null : configuredToken;

  // 'localhost' is not a numeric address; InternetAddress would fail to
  // bind. Map it to the loopback literal (the bind host and the loopback
  // check below agree either way).
  final host = hostEnv == 'localhost' ? '127.0.0.1' : hostEnv;
  final loopback = host == '127.0.0.1' || host == '::1';
  if (!loopback && (token == null || token.isEmpty)) {
    stderr.writeln(
      'refusing to bind $host without a token; '
      'set ASSET_SYNC_TOKEN or use HOST=127.0.0.1',
    );
    exit(1);
  }
  if (token == null || token.isEmpty) {
    stderr.writeln(
      'WARNING: running WITHOUT a bearer token — anyone who can reach '
      'http://$host:$port can read and overwrite the whole snapshot. '
      'Set ASSET_SYNC_TOKEN to enable authentication.',
    );
  }

  final store = SyncStore(dbPath);
  final analysis = PortfolioAnalysisService(Platform.environment);
  final chat = AnalysisChatService(analysis);
  final handler = buildServerHandler(
    store: store,
    analysis: analysis,
    chat: chat,
    token: token,
    trustProxy: Platform.environment['ASSET_SYNC_TRUST_PROXY'] == 'true',
  );

  await shelf_io.serve(handler, InternetAddress(host), port);
  stdout.writeln(
      'asset-sync-server listening on http://$host:$port (db: $dbPath)');
  stdout.writeln(jsonEncode({
    'service': 'portfolio-analysis',
    'event': 'configuration',
    'modelConfigured': analysis.configuration['configured'],
    'chatVersion': 1
  }));
  void shutdown() {
    store.close();
    exit(0);
  }

  // docker stop sends SIGTERM (SIGINT only fires on interactive Ctrl+C).
  ProcessSignal.sigint.watch().listen((_) => shutdown());
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen((_) => shutdown());
  }
}

Handler buildServerHandler({
  required SyncStore store,
  required PortfolioAnalysisService analysis,
  required AnalysisChatService chat,
  required String? token,
  MarketProxyService? marketProxy,
  bool trustProxy = false,
  int rateLimitMax = 300,
}) {
  final market = marketProxy ?? MarketProxyService(store.database);
  final router = Router()
    ..post(
        '/api/portfolio-analysis/chat',
        (Request req) => token == null || token.isEmpty
            ? Response.forbidden('Configure ASSET_SYNC_TOKEN for AI analysis')
            : chat.handle(req))
    ..get(
        '/api/portfolio-analysis/status',
        (Request req) => token == null || token.isEmpty
            ? Response.forbidden('Configure ASSET_SYNC_TOKEN for AI analysis')
            : analysis.status(req))
    ..post(
        '/api/portfolio-analysis',
        (Request req) => token == null || token.isEmpty
            ? Response.forbidden('Configure ASSET_SYNC_TOKEN for AI analysis')
            : analysis.handle(req))
    ..get('/api/sync/revisions', (Request req) => _handleListRevisions(store, req))
    ..post('/api/sync/rollback', (Request req) => _handleRollback(store, req))
    ..get('/api/sync/events', (Request req) => _handleGetEvents(store, req))
    ..post('/api/sync/events', (Request req) => _handlePostEvents(store, req))
    ..get('/api/sync', (Request req) => _handleGet(store, req))
    ..put('/api/sync', (Request req) => _handlePut(store, req))
    ..get('/api/market/quotes', market.handleQuotes)
    ..get('/api/market/history', market.handleHistory)
    ..get('/api/market/calendar', market.handleCalendar)
    ..get('/api/market/search', market.handleSearch)
    ..get('/health', (Request req) => Response.ok('ok'));

  return const Pipeline()
      .addMiddleware(_cors())
      .addMiddleware(_auth(token))
      .addMiddleware(rateLimit(limit: rateLimitMax, trustProxy: trustProxy))
      .addHandler(router.call);
}

Response _handleGet(SyncStore store, Request req) {
  final state = store.read();
  if (state == null) {
    return _json({'rev': 0, 'snapshot': <String, dynamic>{}, 'tombstones': []});
  }
  return _json({
    'rev': state.rev,
    'snapshot': state.snapshot,
    'tombstones': state.tombstones
  });
}

const _maxBodyBytes = 32 * 1024 * 1024;

Future<Response> _handlePut(SyncStore store, Request req) async {
  final String raw;
  try {
    raw = await readLimitedBody(req.read(), _maxBodyBytes);
  } on BodyTooLarge {
    return Response(413, body: 'request body too large');
  } on SlowBody {
    return Response(408, body: 'request body timed out');
  } on FormatException {
    return Response.badRequest(body: 'body is not valid UTF-8');
  }
  final Object? body;
  try {
    body = jsonDecode(raw);
  } on FormatException {
    return Response.badRequest(body: 'body is not valid JSON');
  }
  if (body is! Map<String, dynamic>) {
    return Response.badRequest(body: 'expected JSON object');
  }
  final snapshot = body['snapshot'];
  final tombstones = body['tombstones'] ?? const [];
  if (snapshot is! Map<String, dynamic> || tombstones is! List) {
    return Response.badRequest(
        body: 'snapshot must be an object, tombstones a list');
  }
  final rawBaseRev = body['baseRev'];
  if (rawBaseRev != null &&
      (rawBaseRev is! num || !rawBaseRev.isFinite)) {
    return Response.badRequest(body: 'baseRev must be a finite number');
  }
  final baseRev = (rawBaseRev as num?)?.toInt();
  final deviceId = req.headers['x-device-id']?.trim();
  try {
    final result = store.write(
      snapshot,
      tombstones,
      baseRev: baseRev,
      deviceId: deviceId,
    );
    if (result.conflict) {
      return Response(
        409,
        body: jsonEncode({'rev': result.rev}),
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return _json({'rev': result.rev});
  } on JsonUnsupportedObjectError {
    return Response.badRequest(body: 'payload contains non-finite numbers');
  }
}

Response _handleListRevisions(SyncStore store, Request req) {
  final limit = int.tryParse(req.url.queryParameters['limit'] ?? '') ?? 20;
  return _json({
    'currentRev': store.read()?.rev ?? 0,
    'revisions': store.listRevisions(limit: limit),
  });
}

Future<Response> _handleRollback(SyncStore store, Request req) async {
  final String raw;
  try {
    raw = await readLimitedBody(req.read(), 64 * 1024);
  } on BodyTooLarge {
    return Response(413, body: 'request body too large');
  } on SlowBody {
    return Response(408, body: 'request body timed out');
  } on FormatException {
    return Response.badRequest(body: 'body is not valid UTF-8');
  }
  final Object? body;
  try {
    body = jsonDecode(raw);
  } on FormatException {
    return Response.badRequest(body: 'body is not valid JSON');
  }
  if (body is! Map<String, dynamic>) {
    return Response.badRequest(body: 'expected JSON object');
  }
  final rawRev = body['targetRev'];
  if (rawRev is! num || !rawRev.isFinite || rawRev.toInt() <= 0) {
    return Response.badRequest(body: 'targetRev must be a positive integer');
  }
  final restored = store.rollbackTo(
    rawRev.toInt(),
    deviceId: req.headers['x-device-id']?.trim(),
  );
  if (restored == null) {
    return Response.notFound(
      jsonEncode({'error': 'revision ${rawRev.toInt()} not found'}),
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
  }
  return _json({'rev': restored.rev, 'restoredFrom': restored.restoredFrom});
}

Response _handleGetEvents(SyncStore store, Request req) {
  final since =
      int.tryParse(
        req.url.queryParameters['since'] ??
            req.url.queryParameters['since_seq'] ??
            '',
      ) ??
      0;
  final limit = int.tryParse(req.url.queryParameters['limit'] ?? '') ?? 500;
  final result = store.readEvents(
    sinceSeq: since < 0 ? 0 : since,
    limit: limit,
  );
  return _json({
    'events': result.events,
    'lastSeq': result.lastSeq,
    'latestSeq': store.latestEventSeq(),
    'hasMore': result.hasMore,
  });
}

Future<Response> _handlePostEvents(SyncStore store, Request req) async {
  final String raw;
  try {
    raw = await readLimitedBody(req.read(), 8 * 1024 * 1024);
  } on BodyTooLarge {
    return Response(413, body: 'request body too large');
  } on SlowBody {
    return Response(408, body: 'request body timed out');
  } on FormatException {
    return Response.badRequest(body: 'body is not valid UTF-8');
  }
  final Object? body;
  try {
    body = jsonDecode(raw);
  } on FormatException {
    return Response.badRequest(body: 'body is not valid JSON');
  }
  if (body is! Map<String, dynamic> || body['events'] is! List) {
    return Response.badRequest(body: 'expected JSON object with events list');
  }
  final rawEvents = body['events'] as List;
  final events = <Map<String, dynamic>>[];
  for (final item in rawEvents) {
    if (item is! Map<String, dynamic>) {
      return Response.badRequest(body: 'each event must be a JSON object');
    }
    events.add(item);
  }
  try {
    final result = store.appendEvents(
      events,
      fallbackDeviceId: req.headers['x-device-id']?.trim(),
    );
    return _json({
      'accepted': result.accepted,
      'duplicates': result.duplicates,
      'lastSeq': result.lastSeq,
    });
  } on FormatException catch (e) {
    return Response.badRequest(body: e.message);
  }
}

Middleware _auth(String? token) {
  if (token == null || token.isEmpty) return (inner) => inner;
  final expected = 'Bearer $token';
  return (inner) {
    return (Request req) {
      if (req.method == 'GET' && req.url.path == 'health') {
        return inner(req);
      }
      final auth = req.headers['authorization'];
      if (auth == null ||
          auth.length != expected.length ||
          !_constantTimeEquals(auth, expected)) {
        if (req.url.path.startsWith('api/portfolio-analysis')) {
          final trace = AnalysisTrace()..enter('authentication');
          return Response.unauthorized(
              jsonEncode(trace.failure(const AnalysisProblem(
                  'AUTH_INVALID', '服务器访问令牌无效，请检查「服务器与 AI」设置。', status: 401))),
              headers: {
                'content-type': 'application/json; charset=utf-8',
                'x-request-id': trace.id
              });
        }
        return Response.unauthorized('unauthorized');
      }
      return inner(req);
    };
  };
}

/// Byte-wise comparison without short-circuiting on the first difference,
/// so the token cannot be probed byte by byte through response timing.
bool _constantTimeEquals(String a, String b) {
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

Middleware _cors() {
  return (inner) {
    return (Request req) async {
      if (req.method == 'OPTIONS') {
        return Response.ok('', headers: _corsHeaders);
      }
      final response = await inner(req);
      return response.change(headers: _corsHeaders);
    };
  };
}

const _corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, PUT, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Device-Id',
};

Response _json(Object body) => Response.ok(
      jsonEncode(body),
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
