import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'remote_sync_repository.dart';
import 'sync_models.dart';

/// Optional live cloud backend configuration (e.g. Firebase Realtime Database
/// URL `https://<project>-default-rtdb.firebaseio.com` or compatible REST endpoint).
class CloudBackendConfig {
  final String serverUrl;
  final String? authToken;

  const CloudBackendConfig({
    this.serverUrl = '',
    this.authToken,
  });

  bool get isConfigured => normalizedUrl.isNotEmpty;

  String get normalizedUrl {
    var trimmed = serverUrl.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Map<String, dynamic> toJson() => {
        'serverUrl': normalizedUrl,
        if (authToken != null && authToken!.trim().isNotEmpty)
          'authToken': authToken!.trim(),
      };

  factory CloudBackendConfig.fromJson(Map<String, dynamic> json) {
    return CloudBackendConfig(
      serverUrl: (json['serverUrl'] as String?) ?? '',
      authToken: json['authToken'] as String?,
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
}

/// SharedPreferences implementation persisting sync rooms across app restarts.
class SharedPrefsSyncRoomStorage implements SyncRoomStorage {
  static const _roomsKey = 'yeetrip_sync_rooms_v1';
  static const _configKey = 'yeetrip_cloud_backend_config_v1';
  static const _snapshotsKey = 'yeetrip_sync_cached_rooms_v1';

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
    } catch (_) {}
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
    } catch (_) {}
  }

  @override
  Future<CloudBackendConfig> loadCloudConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_configKey);
      if (raw == null || raw.isEmpty) return const CloudBackendConfig();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return CloudBackendConfig.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const CloudBackendConfig();
  }

  @override
  Future<void> saveCloudConfig(CloudBackendConfig config) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_configKey, jsonEncode(config.toJson()));
    } catch (_) {}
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
    } catch (_) {}
  }

  static Map<String, dynamic> _snapshotToJson(RemoteTripSnapshot snap) => {
        'inviteCode': snap.inviteCode,
        'trip': snap.trip.toJson(),
        'travelers': snap.travelers.map((t) => t.toJson()).toList(),
        'expenses': snap.expenses.map((e) => e.toJson()).toList(),
      };

  static RemoteTripSnapshot? _snapshotFromJson(Map<String, dynamic> json) {
    try {
      final code = json['inviteCode'] as String?;
      final tripJson = json['trip'];
      if (code == null || tripJson is! Map) return null;
      final trip = SyncEntityRecord.fromJson(
        Map<String, dynamic>.from(tripJson),
      );
      final travelers = (json['travelers'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => SyncEntityRecord.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final expenses = (json['expenses'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => SyncEntityRecord.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      return RemoteTripSnapshot(
        inviteCode: code.toUpperCase(),
        trip: trip,
        travelers: travelers,
        expenses: expenses,
      );
    } catch (_) {
      return null;
    }
  }
}

/// In-memory room storage for fast deterministic unit and widget tests.
class InMemorySyncRoomStorage implements SyncRoomStorage {
  final Map<String, TripSyncRoom> _rooms = {};
  final Map<String, RemoteTripSnapshot> _snapshots = {};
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
}
