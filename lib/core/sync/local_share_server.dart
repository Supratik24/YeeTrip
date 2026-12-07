import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'remote_sync_repository.dart';
import 'sync_models.dart';

typedef LiveSnapshotLoader = Future<RemoteTripSnapshot?> Function(String tripId);
typedef LivePushReceiver = Future<SyncReport> Function(
  String tripId,
  List<SyncQueueItem> items,
);

/// On-device HTTP server enabling same-Wi-Fi/Hotspot trip joining AND live
/// bidirectional expense/traveler synchronization between devices without internet.
class LocalShareServer {
  static const int preferredPort = 48273;

  HttpServer? _server;
  RemoteTripSnapshot? _activeSnapshot;
  LiveSnapshotLoader? _onSnapshotRequested;
  LivePushReceiver? _onPushItems;
  String? _localIp;

  bool get isRunning => _server != null && _activeSnapshot != null;
  String? get activeTripId => _activeSnapshot?.trip.tripId;
  String? get activeInviteCode => _activeSnapshot?.inviteCode;
  int? get port => _server?.port;
  String? get hostAddress =>
      (_localIp != null && _server != null) ? '$_localIp:${_server!.port}' : null;

  /// Short clickable URL (~28-35 characters) for friends on the same Wi-Fi/Hotspot.
  String? get clickableJoinUrl =>
      hostAddress != null ? 'http://$hostAddress/join' : null;

  /// Starts or updates the active shared server on a stable preferred port
  /// (falling back to an OS ephemeral port if occupied).
  Future<String?> start(
    RemoteTripSnapshot snapshot, {
    LiveSnapshotLoader? onSnapshotRequested,
    LivePushReceiver? onPushItems,
  }) async {
    _activeSnapshot = snapshot;
    if (onSnapshotRequested != null) {
      _onSnapshotRequested = onSnapshotRequested;
    }
    if (onPushItems != null) {
      _onPushItems = onPushItems;
    }

    _localIp = await findLocalIpv4Address() ?? _localIp;
    if (_localIp == null) {
      return null;
    }

    if (_server == null) {
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
      } catch (_) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      unawaited(_serveRequests(_server!));
    }
    return clickableJoinUrl;
  }

  void updateLiveSnapshot(RemoteTripSnapshot snapshot) {
    if (_activeSnapshot?.trip.tripId == snapshot.trip.tripId) {
      _activeSnapshot = snapshot;
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _activeSnapshot = null;
    _onSnapshotRequested = null;
    _onPushItems = null;
    if (s != null) {
      await s.close(force: true);
    }
  }

  Future<RemoteTripSnapshot?> _resolveLiveSnapshot() async {
    final snap = _activeSnapshot;
    if (snap == null) return null;
    final loader = _onSnapshotRequested;
    if (loader != null) {
      try {
        final fresh = await loader(snap.trip.tripId);
        if (fresh != null) {
          _activeSnapshot = fresh;
          return fresh;
        }
      } catch (_) {}
    }
    return snap;
  }

  Future<void> _serveRequests(HttpServer server) async {
    await for (final request in server) {
      try {
        final snap = await _resolveLiveSnapshot();
        if (snap == null) {
          request.response
            ..statusCode = HttpStatus.notFound
            ..write('No trip is currently being shared.');
          await request.response.close();
          continue;
        }

        final path = request.uri.path;
        if (path == '/sync/push' && request.method.toUpperCase() == 'POST') {
          final bodyStr = await utf8.decodeStream(request);
          final decoded = jsonDecode(bodyStr);
          if (decoded is! Map) {
            request.response
              ..statusCode = HttpStatus.badRequest
              ..write('Invalid sync payload');
            await request.response.close();
            continue;
          }
          final tripId = (decoded['tripId'] as String?) ?? snap.trip.tripId;
          final rawItems = decoded['items'] as List? ?? const [];
          final items = rawItems
              .whereType<Map>()
              .map((m) => SyncQueueItem.fromJson(Map<String, dynamic>.from(m)))
              .toList();

          SyncReport report;
          final pushFn = _onPushItems;
          if (pushFn != null) {
            report = await pushFn(tripId, items);
          } else {
            report = SyncReport(
              success: false,
              message: 'Host sync receiver unavailable',
              timestamp: DateTime.now().toUtc(),
            );
          }
          final latest = await _resolveLiveSnapshot() ?? snap;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'success': report.success,
                'message': report.message,
                'itemsPushed': report.itemsPushed,
                'conflictsResolved': report.conflictsResolved,
                'snapshot': _snapshotToJson(latest),
              }),
            );
          await request.response.close();
        } else if (path == '/trip' ||
            path == '/trip.json' ||
            path == '/sync/pull') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(_snapshotToJson(snap)));
          await request.response.close();
        } else {
          final host = hostAddress ?? '';
          final tripName = _escapeHtml(
            snap.trip.data['name']?.toString() ?? 'YeeTrip',
          );
          final code = _escapeHtml(snap.inviteCode);
          final deepLink = Uri(
            scheme: 'yeetrip',
            host: 'join',
            queryParameters: {
              'code': snap.inviteCode,
              if (host.isNotEmpty) 'host': host,
            },
          ).toString();

          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.html
            ..write('''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Join $tripName on YeeTrip</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; background: #0f172a; color: #f8fafc; margin: 0; padding: 24px; display: flex; align-items: center; justify-content: center; min-height: 100vh; }
    .card { background: #1e293b; border-radius: 20px; padding: 28px 22px; max-width: 380px; width: 100%; box-sizing: border-box; text-align: center; box-shadow: 0 20px 50px rgba(0,0,0,0.4); }
    .badge { display: inline-block; background: #0d9488; color: #fff; font-weight: 700; font-size: 13px; padding: 4px 12px; border-radius: 999px; letter-spacing: 1px; margin-bottom: 12px; }
    h1 { font-size: 22px; margin: 8px 0; }
    p { color: #cbd5e1; font-size: 14px; line-height: 1.5; }
    .btn { display: block; background: #14b8a6; color: #042f2e; text-decoration: none; font-weight: 700; padding: 14px 18px; border-radius: 14px; margin-top: 20px; font-size: 16px; }
    .code { font-family: monospace; font-size: 18px; background: #0f172a; padding: 8px 12px; border-radius: 10px; display: inline-block; margin-top: 8px; }
  </style>
</head>
<body>
  <div class="card">
    <div class="badge">YEETRIP LIVE SYNC</div>
    <h1>$tripName</h1>
    <p>${snap.travelers.length} travelers • ${snap.expenses.length} expenses synced</p>
    <div class="code">$code</div>
    <a class="btn" href="$deepLink">Open in YeeTrip App</a>
    <p style="margin-top:16px;font-size:12px;color:#94a3b8;">Or paste <code>http://$host/join</code> in YeeTrip → Join Trip.</p>
  </div>
</body>
</html>
''');
          await request.response.close();
        }
      } catch (_) {
        try {
          await request.response.close();
        } catch (_) {}
      }
    }
  }

  static Map<String, dynamic> _snapshotToJson(RemoteTripSnapshot snap) => {
        'inviteCode': snap.inviteCode,
        'trip': snap.trip.toJson(),
        'travelers': snap.travelers.map((t) => t.toJson()).toList(),
        'expenses': snap.expenses.map((e) => e.toJson()).toList(),
      };

  static RemoteTripSnapshot _snapshotFromJson(Map<String, dynamic> map) {
    return RemoteTripSnapshot(
      inviteCode: (map['inviteCode'] as String).toUpperCase(),
      trip: SyncEntityRecord.fromJson(
        Map<String, dynamic>.from(map['trip'] as Map),
      ),
      travelers: (map['travelers'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SyncEntityRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      expenses: (map['expenses'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SyncEntityRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  static String _normalizeHostPort(String hostPort) {
    return hostPort
        .trim()
        .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
        .split('/')
        .first;
  }

  /// Fetches a [RemoteTripSnapshot] from another YeeTrip device on the same Wi-Fi/Hotspot.
  static Future<RemoteTripSnapshot> fetchFromHost(String hostPort) async {
    final cleaned = _normalizeHostPort(hostPort);
    final uri = Uri.parse('http://$cleaned/trip');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Wi-Fi host returned HTTP ${res.statusCode}');
      }
      final raw = await utf8.decodeStream(res);
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return _snapshotFromJson(map);
    } finally {
      client.close();
    }
  }

  /// Pulls latest trip/travelers/expenses snapshot from Host Phone on same Wi-Fi/Hotspot.
  static Future<RemoteTripSnapshot?> pullFromHost(String hostPort) async {
    try {
      final cleaned = _normalizeHostPort(hostPort);
      final uri = Uri.parse('http://$cleaned/sync/pull');
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
      try {
        final req = await client.getUrl(uri);
        final res = await req.close().timeout(const Duration(seconds: 5));
        if (res.statusCode < 200 || res.statusCode >= 300) return null;
        final raw = await utf8.decodeStream(res);
        final map = jsonDecode(raw) as Map<String, dynamic>;
        return _snapshotFromJson(map);
      } finally {
        client.close();
      }
    } catch (_) {
      return null;
    }
  }

  /// Pushes queued local expense/traveler changes to Host Phone on same Wi-Fi/Hotspot.
  static Future<SyncReport> pushToHost(
    String hostPort, {
    required String tripId,
    required List<SyncQueueItem> items,
  }) async {
    final cleaned = _normalizeHostPort(hostPort);
    final uri = Uri.parse('http://$cleaned/sync/push');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'tripId': tripId,
          'items': items.map((i) => i.toJson()).toList(),
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 6));
      final raw = await utf8.decodeStream(res);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return SyncReport(
          success: false,
          message: 'Wi-Fi host sync failed (HTTP ${res.statusCode})',
          timestamp: DateTime.now().toUtc(),
        );
      }
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return SyncReport(
        success: map['success'] as bool? ?? true,
        message: map['message'] as String? ?? 'Synced over Wi-Fi',
        itemsPushed: map['itemsPushed'] as int? ?? items.length,
        conflictsResolved: map['conflictsResolved'] as int? ?? 0,
        timestamp: DateTime.now().toUtc(),
      );
    } catch (e) {
      return SyncReport(
        success: false,
        message: 'Could not reach Wi-Fi host ($cleaned): $e',
        timestamp: DateTime.now().toUtc(),
      );
    } finally {
      client.close();
    }
  }

  /// Finds the preferred private LAN IPv4 address on Android/desktop interfaces.
  static Future<String?> findLocalIpv4Address() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') || ip.startsWith('10.')) {
            return ip;
          }
          fallback ??= ip;
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  static String _escapeHtml(String s) {
    return s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');
  }
}
