import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../app_logger.dart';
import 'remote_sync_repository.dart';
import 'sync_models.dart';

/// Optional live cloud backend configuration (e.g. Firebase Realtime Database
/// URL `https://<project>-default-rtdb.firebaseio.com` or compatible REST endpoint).
class CloudBackendConfig {
  final String serverUrl;
  final String? authToken;
  final bool disabledExplicitly;

  const CloudBackendConfig({
    this.serverUrl = '',
    this.authToken,
    this.disabledExplicitly = false,
  });

  bool get isConfigured => !disabledExplicitly && normalizedUrl.isNotEmpty;

  String get normalizedUrl {
    if (disabledExplicitly) return '';
    var trimmed = serverUrl.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Map<String, dynamic> toJson() => {
        'serverUrl': serverUrl.trim(),
        if (authToken != null && authToken!.trim().isNotEmpty)
          'authToken': authToken!.trim(),
        if (disabledExplicitly) 'disabledExplicitly': true,
      };

  factory CloudBackendConfig.fromJson(Map<String, dynamic> json) {
    return CloudBackendConfig(
      serverUrl: (json['serverUrl'] as String?) ?? '',
      authToken: json['authToken'] as String?,
      disabledExplicitly: json['disabledExplicitly'] as bool? ?? false,
    );
  }
}

/// Persistence interface for cloud sync room metadata and cached snapshots.
abstract class SyncRoomStorage {
  Future<Map<String, TripSyncRoom>> loadRooms();
  Future<void> saveRoom(TripSyncRoom room);
  Future<void> removeRoom(String tripId);

  Future<CloudBackendConfig> loadCloudConfig();
  Future<void> saveCloudConfig(CloudBackendConfig config);

  Future<Map<String, RemoteTripSnapshot>> loadCachedSnapshots();
  Future<void> saveCachedSnapshot(RemoteTripSnapshot snapshot);

  Future<List<SyncQueueItem>> loadQueue();
  Future<void> saveQueue(List<SyncQueueItem> items);
}

/// SharedPreferences implementation persisting sync rooms across app restarts.
class SharedPrefsSyncRoomStorage implements SyncRoomStorage {
  static const _roomsKey = 'yeetrip_sync_rooms_v1';
  static const _configKey = 'yeetrip_cloud_backend_config_v1';
  static const _snapshotsKey = 'yeetrip_sync_cached_rooms_v1';
  static const _queueKey = 'yeetrip_sync_queue_v1';
  static const _envCloudUrl = String.fromEnvironment(
    'CLOUD_SYNC_URL',
    defaultValue: 'https://yeetrip-sync-default-rtdb.firebaseio.com',
  );
  static const _envCloudAuth =
      String.fromEnvironment('CLOUD_SYNC_AUTH', defaultValue: '');

  static CloudBackendConfig get defaultCloudConfig => CloudBackendConfig(
        serverUrl: _envCloudUrl.trim(),
        authToken:
            _envCloudAuth.trim().isNotEmpty ? _envCloudAuth.trim() : null,
      );

  @override
  Future<Map<String, TripSyncRoom>> loadRooms() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_roomsKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, TripSyncRoom>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map) {
          final room = TripSyncRoom.fromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
          result[entry.key.toString()] = room;
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> saveRoom(TripSyncRoom room) async {
    try {
      final current = await loadRooms();
      current[room.tripId] = room;
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode({
        for (final e in current.entries) e.key: e.value.toJson(),
      });
      await prefs.setString(_roomsKey, encoded);
    } catch (e, st) {
      AppLogger.logError('Failed to save sync room', e, st);
    }
  }

  @override
  Future<void> removeRoom(String tripId) async {
    try {
      final current = await loadRooms();
      current.remove(tripId);
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode({
        for (final e in current.entries) e.key: e.value.toJson(),
      });
      await prefs.setString(_roomsKey, encoded);
    } catch (e, st) {
      AppLogger.logError('Failed to remove sync room', e, st);
    }
  }

  @override
  Future<CloudBackendConfig> loadCloudConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_configKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final parsed =
              CloudBackendConfig.fromJson(Map<String, dynamic>.from(decoded));
          if (parsed.disabledExplicitly || parsed.isConfigured) {
            return parsed;
          }
        }
      }
    } catch (e, st) {
      AppLogger.logError('Failed to load cloud backend config', e, st);
    }
    return defaultCloudConfig;
  }

  @override
  Future<void> saveCloudConfig(CloudBackendConfig config) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_configKey, jsonEncode(config.toJson()));
    } catch (e, st) {
      AppLogger.logError('Failed to save cloud backend config', e, st);
    }
  }

  @override
  Future<Map<String, RemoteTripSnapshot>> loadCachedSnapshots() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_snapshotsKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, RemoteTripSnapshot>{};
      for (final entry in decoded.entries) {
        if (entry.value is Map) {
          final snap = _snapshotFromJson(
            Map<String, dynamic>.from(entry.value as Map),
          );
          if (snap != null) {
            result[snap.inviteCode.toUpperCase()] = snap;
          }
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> saveCachedSnapshot(RemoteTripSnapshot snapshot) async {
    try {
      final current = await loadCachedSnapshots();
      current[snapshot.inviteCode.toUpperCase()] = snapshot;
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode({
        for (final e in current.entries) e.key: _snapshotToJson(e.value),
      });
      await prefs.setString(_snapshotsKey, encoded);
    } catch (e, st) {
      AppLogger.logError('Failed to save cached snapshot', e, st);
    }
  }

  @override
  Future<List<SyncQueueItem>> loadQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_queueKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => SyncQueueItem.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> saveQueue(List<SyncQueueItem> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(items.map((i) => i.toJson()).toList());
      await prefs.setString(_queueKey, encoded);
    } catch (e, st) {
      AppLogger.logError('Failed to save sync queue', e, st);
    }
  }

  static Map<String, dynamic> _snapshotToJson(RemoteTripSnapshot snap) => {
        'inviteCode': snap.inviteCode,
        'trip': snap.trip.toJson(),
        'travelers': snap.travelers.map((t) => t.toJson()).toList(),
        'expenses': snap.expenses.map((e) => e.toJson()).toList(),
        if (snap.itineraryItems.isNotEmpty)
          'itineraryItems': snap.itineraryItems.map((i) => i.toJson()).toList(),
        if (snap.places.isNotEmpty)
          'places': snap.places.map((p) => p.toJson()).toList(),
        if (snap.comments.isNotEmpty)
          'comments': snap.comments.map((c) => c.toJson()).toList(),
        if (snap.recurringRules.isNotEmpty)
          'recurringRules': snap.recurringRules.map((r) => r.toJson()).toList(),
        if (snap.checklistItems.isNotEmpty)
          'checklistItems': snap.checklistItems.map((c) => c.toJson()).toList(),
        if (snap.bookings.isNotEmpty)
          'bookings': snap.bookings.map((b) => b.toJson()).toList(),
      };

  static List<SyncEntityRecord> _decodeList(dynamic raw) =>
      (raw as List? ?? const [])
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => SyncEntityRecord.fromJson(Map<String, dynamic>.from(m)))
          .toList();

  static RemoteTripSnapshot? _snapshotFromJson(Map<String, dynamic> json) {
    try {
      final code = json['inviteCode'] as String?;
      final tripJson = json['trip'];
      if (code == null || tripJson is! Map) return null;
      final trip = SyncEntityRecord.fromJson(
        Map<String, dynamic>.from(tripJson),
      );
      return RemoteTripSnapshot(
        inviteCode: code.toUpperCase(),
        trip: trip,
        travelers: _decodeList(json['travelers']),
        expenses: _decodeList(json['expenses']),
        itineraryItems: _decodeList(json['itineraryItems']),
        places: _decodeList(json['places']),
        comments: _decodeList(json['comments']),
        recurringRules: _decodeList(json['recurringRules']),
        checklistItems: _decodeList(json['checklistItems']),
        bookings: _decodeList(json['bookings']),
      );
    } catch (e, st) {
      AppLogger.logError('Failed to decode cached sync snapshot', e, st);
      return null;
    }
  }
}

/// In-memory room storage for fast deterministic unit and widget tests.
class InMemorySyncRoomStorage implements SyncRoomStorage {
  final Map<String, TripSyncRoom> _rooms = {};
  final Map<String, RemoteTripSnapshot> _snapshots = {};
  final List<SyncQueueItem> _queue = [];
  CloudBackendConfig _config = const CloudBackendConfig();

  @override
  Future<Map<String, TripSyncRoom>> loadRooms() async =>
      Map<String, TripSyncRoom>.from(_rooms);

  @override
  Future<void> saveRoom(TripSyncRoom room) async {
    _rooms[room.tripId] = room;
  }

  @override
  Future<void> removeRoom(String tripId) async {
    _rooms.remove(tripId);
  }

  @override
  Future<CloudBackendConfig> loadCloudConfig() async => _config;

  @override
  Future<void> saveCloudConfig(CloudBackendConfig config) async {
    _config = config;
  }

  @override
  Future<Map<String, RemoteTripSnapshot>> loadCachedSnapshots() async =>
      Map<String, RemoteTripSnapshot>.from(_snapshots);

  @override
  Future<void> saveCachedSnapshot(RemoteTripSnapshot snapshot) async {
    _snapshots[snapshot.inviteCode.toUpperCase()] = snapshot;
  }

  @override
  Future<List<SyncQueueItem>> loadQueue() async =>
      List<SyncQueueItem>.from(_queue);

  @override
  Future<void> saveQueue(List<SyncQueueItem> items) async {
    _queue
      ..clear()
      ..addAll(items);
  }
}
