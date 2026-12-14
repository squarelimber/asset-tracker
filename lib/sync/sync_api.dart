import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Server response of GET /api/sync.
class RemoteState {
  const RemoteState({required this.rev, required this.snapshot, required this.tombstones});

  final int rev;
  final Map<String, dynamic> snapshot;
  final List<dynamic> tombstones;
}

/// Outcome of a push: [ok] when the server accepted it, otherwise the
/// server's current revision (HTTP 409 conflict) for a re-merge retry.
class PushResult {
  const PushResult({required this.ok, required this.rev});

  final bool ok;
  final int rev;
}

/// Metadata for an archived server revision (`GET /api/sync/revisions`).
class ServerRevisionMeta {
  const ServerRevisionMeta({
    required this.rev,
    required this.createdAt,
    required this.deviceId,
    required this.bytes,
  });

  final int rev;
  final DateTime? createdAt;
  final String? deviceId;
  final int bytes;
}

/// One remote incremental ledger event from `GET /api/sync/events`.
class RemoteLedgerEvent {
  const RemoteLedgerEvent({
    required this.seq,
    required this.eventId,
    required this.hlc,
    required this.deviceId,
    required this.entityType,
    required this.entityUuid,
    required this.op,
    required this.payload,
  });

  final int seq;
  final String eventId;
  final String hlc;
  final String deviceId;
  final String entityType;
  final String entityUuid;
  final String op;
  final Map<String, dynamic> payload;
}

/// Page response from `GET /api/sync/events`.
class RemoteEventsPage {
  const RemoteEventsPage({
    required this.events,
    required this.lastSeq,
    required this.hasMore,
  });

  final List<RemoteLedgerEvent> events;
  final int lastSeq;
  final bool hasMore;
}

/// Response from `POST /api/sync/events`.
class EventPushResult {
  const EventPushResult({required this.accepted, required this.lastSeq});

  final int accepted;
  final int lastSeq;
}

/// Thin HTTP client for the asset-sync-server protocol (v1 snapshot + v2 events/revisions).
class SyncApi {
  SyncApi(
    this._baseUrl, {
    String? token,
    String? deviceId,
    http.Client? client,
  })  : _token = token, // ignore: prefer_initializing_formals
        _deviceId = deviceId, // ignore: prefer_initializing_formals
        _client = client ?? http.Client();

  final String _baseUrl;
  final String? _token;
  final String? _deviceId;
  final http.Client _client;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = _baseUrl.endsWith('/') ? _baseUrl.substring(0, _baseUrl.length - 1) : _baseUrl;
    return Uri.parse('$base$path').replace(queryParameters: query);
  }

  Map<String, String> get _headers {
    final trimmed = _token?.trim();
    final dev = _deviceId?.trim();
    return {
      'Content-Type': 'application/json',
      if (trimmed != null && trimmed.isNotEmpty)
        'Authorization': 'Bearer $trimmed',
      if (dev != null && dev.isNotEmpty) 'X-Device-Id': dev,
    };
  }

  /// Fetches the latest state. Returns null when the server has no data yet.
  Future<RemoteState> fetch() async {
    final res = await _client
        .get(_uri('/api/sync'), headers: _headers)
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw SyncException('获取失败 (HTTP ${res.statusCode})');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return RemoteState(
      rev: (body['rev'] as num?)?.toInt() ?? 0,
      snapshot: (body['snapshot'] as Map<String, dynamic>?) ?? const {},
      tombstones: (body['tombstones'] as List?) ?? const [],
    );
  }

  /// Pushes the full snapshot. When [baseRev] is given, the server rejects
  /// the push with a conflict ([PushResult.ok] == false) if its revision has
  /// moved on since the fetch, so concurrent writes are never clobbered.
  Future<PushResult> push(
    Map<String, dynamic> snapshot,
    List<dynamic> tombstones, {
    int? baseRev,
  }) async {
    final payload = <String, dynamic>{
      'snapshot': snapshot,
      'tombstones': tombstones,
    };
    if (baseRev != null) {
      payload['baseRev'] = baseRev;
    }
    final res = await _client
        .put(
          _uri('/api/sync'),
          headers: _headers,
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode == 409) {
      // The server answers {"rev": N}; a proxy in the middle may answer
      // with its own HTML error page instead — fall back to rev 0 so the
      // caller treats this as a conflict-and-retry rather than a crash.
      final body = _tryDecodeObject(res.body);
      return PushResult(
        ok: false,
        rev: (body?['rev'] as num?)?.toInt() ?? 0,
      );
    }
    if (res.statusCode != 200) {
      throw SyncException('上传失败 (HTTP ${res.statusCode})');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return PushResult(ok: true, rev: (body['rev'] as num?)?.toInt() ?? 0);
  }

  /// Lists archived server snapshot revisions (v2 server). Returns `null` when
  /// connected to an older v1 server that returns HTTP 404.
  Future<List<ServerRevisionMeta>?> listRevisions({int limit = 20}) async {
    final res = await _client
        .get(_uri('/api/sync/revisions', {'limit': '$limit'}), headers: _headers)
        .timeout(const Duration(seconds: 30));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw SyncException('获取历史版本失败 (HTTP ${res.statusCode})');
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final raw = (body['revisions'] as List?) ?? const [];
    return [
      for (final item in raw)
        if (item is Map<String, dynamic>)
          ServerRevisionMeta(
            rev: (item['rev'] as num?)?.toInt() ?? 0,
            createdAt: DateTime.tryParse(item['createdAt']?.toString() ?? ''),
            deviceId: item['deviceId']?.toString(),
            bytes: ((item['sizeBytes'] ?? item['bytes']) as num?)?.toInt() ?? 0,
          ),
    ];
  }

  /// Rolls the server snapshot back to [targetRev], creating a new forward
  /// revision. Returns the new revision number.
  Future<int> rollback(int targetRev) async {
    final res = await _client
        .post(
          _uri('/api/sync/rollback'),
          headers: _headers,
          body: jsonEncode({'targetRev': targetRev}),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw SyncException('版本回滚失败 (HTTP ${res.statusCode})');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (body['rev'] as num?)?.toInt() ?? 0;
  }

  /// Pulls incremental ledger events after [sinceSeq]. Returns `null` when the
  /// server is running legacy v1 (HTTP 404) so the client can fall back.
  Future<RemoteEventsPage?> fetchEvents({
    int sinceSeq = 0,
    int limit = 500,
  }) async {
    final res = await _client
        .get(
          _uri('/api/sync/events', {
            'since': '$sinceSeq',
            'limit': '$limit',
          }),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw SyncException('拉取增量事件失败 (HTTP ${res.statusCode})');
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final raw = (body['events'] as List?) ?? const [];
    final events = <RemoteLedgerEvent>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final payload = item['payload'];
      events.add(
        RemoteLedgerEvent(
          seq: (item['seq'] as num?)?.toInt() ?? 0,
          eventId: item['eventId']?.toString() ?? '',
          hlc: item['hlc']?.toString() ?? '',
          deviceId: item['deviceId']?.toString() ?? '',
          entityType:
              (item['entityTable'] ?? item['entityType'])?.toString() ?? '',
          entityUuid: item['entityUuid']?.toString() ?? '',
          op: item['op']?.toString() ?? '',
          payload: payload is Map<String, dynamic>
              ? payload
              : const <String, dynamic>{},
        ),
      );
    }
    return RemoteEventsPage(
      events: events,
      lastSeq: (body['lastSeq'] as num?)?.toInt() ?? sinceSeq,
      hasMore: body['hasMore'] == true,
    );
  }

  /// Appends a batch of local ledger events to the v2 server. Returns `null`
  /// when the server is running legacy v1 (HTTP 404).
  Future<EventPushResult?> pushEvents(
    List<Map<String, dynamic>> events,
  ) async {
    final res = await _client
        .post(
          _uri('/api/sync/events'),
          headers: _headers,
          body: jsonEncode({'events': events}),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) {
      throw SyncException('推送增量事件失败 (HTTP ${res.statusCode})');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return EventPushResult(
      accepted: (body['accepted'] as num?)?.toInt() ?? 0,
      lastSeq: (body['lastSeq'] as num?)?.toInt() ?? 0,
    );
  }

  /// jsonDecode to a map, or null for any non-JSON/other shape (e.g. a
  /// proxy's HTML error page returned in place of the server's answer).
  static Map<String, dynamic>? _tryDecodeObject(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}

class SyncException implements Exception {
  SyncException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Validates and normalizes a server URL entered by the user.
String? validateServerUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
    return '地址需以 http:// 或 https:// 开头';
  }
  if (uri.host.isEmpty) return '地址缺少主机名';
  return null;
}

/// True when [error] is a network-level failure (server unreachable or
/// unresponsive), which the UI may present differently from an HTTP error.
bool isNetworkError(Object error) =>
    error is SocketException ||
    error is http.ClientException ||
    error is TimeoutException;
