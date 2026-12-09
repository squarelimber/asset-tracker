import 'dart:math';

/// Pure-Dart RFC 9562 UUIDv7 generator (time-ordered, monotonic within the
/// same millisecond) and Hybrid Logical Clock (HLC) for conflict-free
/// multi-device event synchronization.
class UuidV7 {
  UuidV7._();

  static final Random _rng = _createRandom();
  static int _lastMs = 0;
  static int _seq = 0;

  static Random _createRandom() {
    try {
      return Random.secure();
    } catch (_) {
      return Random();
    }
  }

  /// Generates a time-ordered UUIDv7 string (`xxxxxxxx-xxxx-7xxx-yxxx-xxxxxxxxxxxx`).
  static String generate([DateTime? now]) {
    var ms = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    if (ms <= _lastMs) {
      _seq++;
      if (_seq > 0x0fff) {
        ms = _lastMs + 1;
        _seq = 0;
      } else {
        ms = _lastMs;
      }
    } else {
      _lastMs = ms;
      _seq = _rng.nextInt(0x0400);
    }

    final bytes = List<int>.filled(16, 0);
    // 48-bit big-endian Unix timestamp in milliseconds
    bytes[0] = (ms >> 40) & 0xff;
    bytes[1] = (ms >> 32) & 0xff;
    bytes[2] = (ms >> 24) & 0xff;
    bytes[3] = (ms >> 16) & 0xff;
    bytes[4] = (ms >> 8) & 0xff;
    bytes[5] = ms & 0xff;
    // Version 7 (0111) + 12-bit monotonic sequence
    bytes[6] = 0x70 | ((_seq >> 8) & 0x0f);
    bytes[7] = _seq & 0xff;
    // Variant 10xx + 62 random bits
    bytes[8] = 0x80 | (_rng.nextInt(64) & 0x3f);
    for (var i = 9; i < 16; i++) {
      bytes[i] = _rng.nextInt(256);
    }

    String hex(int start, int end) {
      final sb = StringBuffer();
      for (var i = start; i < end; i++) {
        sb.write(bytes[i].toRadixString(16).padLeft(2, '0'));
      }
      return sb.toString();
    }

    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }
}

/// Hybrid Logical Clock formatted as `<isoUtcMillis>:<counterHex4>:<deviceId>`
/// so simple lexicographical comparison defines a deterministic total order
/// across offline devices.
class HlcClock {
  HlcClock(this.deviceId);

  final String deviceId;
  int _physicalMs = 0;
  int _counter = 0;

  /// Advances the clock for a local event.
  String tick([DateTime? now]) {
    final wall = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    if (wall > _physicalMs) {
      _physicalMs = wall;
      _counter = 0;
    } else {
      _counter++;
    }
    return _format(_physicalMs, _counter, deviceId);
  }

  /// Advances the clock upon observing a remote [remoteHlc] timestamp.
  String receive(String remoteHlc, [DateTime? now]) {
    final parsed = parse(remoteHlc);
    final wall = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    if (parsed == null) return tick(now);
    final maxMs = [wall, _physicalMs, parsed.ms].reduce(max);
    if (maxMs == _physicalMs && maxMs == parsed.ms) {
      _counter = max(_counter, parsed.counter) + 1;
    } else if (maxMs == _physicalMs) {
      _counter++;
    } else if (maxMs == parsed.ms) {
      _counter = parsed.counter + 1;
    } else {
      _counter = 0;
    }
    _physicalMs = maxMs;
    return _format(_physicalMs, _counter, deviceId);
  }

  static ({int ms, int counter, String deviceId})? parse(String raw) {
    final parts = raw.split('|');
    if (parts.length != 3) return null;
    final dt = DateTime.tryParse(parts[0]);
    final counter = int.tryParse(parts[1], radix: 16);
    if (dt == null || counter == null) return null;
    return (ms: dt.toUtc().millisecondsSinceEpoch, counter: counter, deviceId: parts[2]);
  }

  static int compare(String a, String b) => a.compareTo(b);

  static String _format(int ms, int counter, String deviceId) {
    final iso = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
    final c = counter.clamp(0, 0xffff).toRadixString(16).padLeft(4, '0');
    return '$iso|$c|$deviceId';
  }
}
