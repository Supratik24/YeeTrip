import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'conflict_resolver.dart';
import 'remote_sync_repository.dart';
import 'sync_models.dart';
import 'sync_room_storage.dart';

/// Persistent + optional HTTPS REST cloud sync repository.
///
/// Works in two modes seamlessly:
/// 1. **Local Persistent Cache (Zero Config)**: Caches shared rooms in
///    [SyncRoomStorage] (`SharedPreferences`), keeping invite codes alive across
///    app restarts. Cross-device sharing uses compressed `yeetrip://join?...` QR
///    codes, share links, and `.yeetrip` invite files.
/// 2. **Live Cloud Server Mode**: When a Firebase Realtime Database REST URL
///    (e.g. `https://<project>-default-rtdb.firebaseio.com`) or compatible REST
///    relay is configured via [updateConfig], short 6-char codes like `GOA-782`
///    create, join, push, and pull live over HTTPS across devices.
class HybridRemoteSyncRepository implements RemoteSyncRepository {
  final SyncRoomStorage _storage;
  final ConflictResolver _resolver;
  final Random _random;
  final HttpClient? _httpClient;

  bool _isOnline = true;
  CloudBackendConfig _config = const CloudBackendConfig();
  bool _initialized = false;

  final Map<String, RemoteTripSnapshot> _cachedByCode = {};
  final Map<String, String> _codeByTripId = {};

  HybridRemoteSyncRepository({
    SyncRoomStorage? storage,
    ConflictResolver? resolver,
    Random? random,
    this._httpClient,
  })  : _storage = storage ?? SharedPrefsSyncRoomStorage(),
        _resolver = resolver ?? const ConflictResolver(),
        _random = random ?? Random.secure();

  CloudBackendConfig get config => _config;
  bool get hasCloudBackend => _config.isConfigured;

  @override
  bool get isOnline => _isOnline;

  @override
  void setOnline(bool online) {
    _isOnline = online;
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;
    _config = await _storage.loadCloudConfig();
    final cached = await _storage.loadCachedSnapshots();
    for (final entry in cached.entries) {
      _cachedByCode[entry.key.toUpperCase()] = entry.value;
      _codeByTripId[entry.value.trip.tripId] = entry.key.toUpperCase();
    }
  }

  Future<void> updateConfig(CloudBackendConfig newConfig) async {
    _config = newConfig;
    await _storage.saveCloudConfig(newConfig);
  }

  Future<CloudBackendConfig> getConfig() async {
    await _ensureInitialized();
    return _config;
  }

  String generateInviteCode(String tripName) {
    final cleanName =
        tripName.replaceAll(RegExp(r'[^a-zA-Z]'), '').toUpperCase();
    final prefix = cleanName.length >= 3
        ? cleanName.substring(0, 3)
        : cleanName.padRight(3, 'X');
    final num = (_random.nextInt(900) + 100).toString();
    return '$prefix-$num';
  }

  /// Registers/refreshes a snapshot in local cache (and pushes to REST if configured).
  Future<void> cacheSnapshot(RemoteTripSnapshot snapshot) async {
    await _ensureInitialized();
    final code = snapshot.inviteCode.trim().toUpperCase();
    final normalizedSnap = RemoteTripSnapshot(
      inviteCode: code,
      trip: snapshot.trip,
      travelers: snapshot.travelers,
      expenses: snapshot.expenses,
    );
    _cachedByCode[code] = normalizedSnap;
    _codeByTripId[snapshot.trip.tripId] = code;
    await _storage.saveCachedSnapshot(normalizedSnap);
  }

  @override
  Future<String> createSyncRoom({
    required String tripId,
    required String tripName,
    required SyncEntityRecord initialTripRecord,
    required List<SyncEntityRecord> initialTravelers,
    List<SyncEntityRecord> initialExpenses = const [],
  }) async {
    if (!_isOnline) {
      throw Exception('Cannot create cloud room: device is offline');
    }
    await _ensureInitialized();

    String code = _codeByTripId[tripId] ?? '';
    if (code.isEmpty) {
      do {
        code = generateInviteCode(tripName);
      } while (_cachedByCode.containsKey(code));
    }

    final snapshot = RemoteTripSnapshot(
      inviteCode: code,
      trip: initialTripRecord,
      travelers: initialTravelers,
      expenses: initialExpenses,
    );

    await cacheSnapshot(snapshot);

    if (hasCloudBackend) {
      await _putRoomToRest(snapshot);
    }

    return code;
  }

  @override
  Future<RemoteTripSnapshot?> fetchTripByInviteCode(String inviteCode) async {
    if (!_isOnline) {
      throw Exception('Cannot connect to cloud: device is offline');
    }
    await _ensureInitialized();

    final normalizedCode = inviteCode.trim().toUpperCase();

    if (hasCloudBackend) {
      final remote = await _getRoomFromRest(normalizedCode);
      if (remote != null) {
        await cacheSnapshot(remote);
        return remote;
      }
    }

    return _cachedByCode[normalizedCode];
  }

  @override
  Future<SyncReport> pushChanges({
    required String inviteCode,
    required List<SyncQueueItem> queueItems,
  }) async {
    if (!_isOnline) {
      return SyncReport.offline();
    }
    await _ensureInitialized();

    final normalizedCode = inviteCode.trim().toUpperCase();
    RemoteTripSnapshot? current =
        hasCloudBackend ? await _getRoomFromRest(normalizedCode) : null;
    current ??= _cachedByCode[normalizedCode];

    if (current == null) {
      return SyncReport(
        success: false,
        message: 'Cloud room not found for code $inviteCode',
        timestamp: DateTime.now().toUtc(),
      );
    }

    var tripRecord = current.trip;
    final travelersMap = <String, SyncEntityRecord>{
      for (final t in current.travelers) t.entityId: t,
    };
    final expensesMap = <String, SyncEntityRecord>{
      for (final e in current.expenses) e.entityId: e,
    };

    int applied = 0;
    int conflicts = 0;

    for (final item in queueItems) {
      final incoming = SyncEntityRecord(
        entityId: item.entityId,
        entityType: item.entityType,
        tripId: item.tripId,
        version: item.version,
        updatedAt: item.updatedAt,
        isDeleted: item.operation == SyncOperationType.delete,
        data: item.payload,
      );

      switch (item.entityType) {
        case SyncEntityType.trip:
          final winner = _resolver.resolveWinner(
            local: tripRecord,
            remote: incoming,
          );
          if (winner == ConflictWinner.remote) {
            tripRecord = incoming;
            applied++;
          } else {
            conflicts++;
          }
          break;
        case SyncEntityType.traveler:
          final existing = travelersMap[item.entityId];
          if (existing == null ||
              _resolver.resolveWinner(local: existing, remote: incoming) ==
                  ConflictWinner.remote) {
            travelersMap[item.entityId] = incoming;
            applied++;
          } else {
            conflicts++;
          }
          break;
        case SyncEntityType.expense:
          final existing = expensesMap[item.entityId];
          if (existing == null) {
            expensesMap[item.entityId] = incoming;
            applied++;
          } else if (item.operation == SyncOperationType.delete) {
            expensesMap[item.entityId] = existing.copyWith(
              isDeleted: true,
              version: existing.version + 1,
              updatedAt: item.updatedAt,
            );
            applied++;
          } else {
            final winner = _resolver.resolveWinner(
              local: existing,
              remote: incoming,
            );
            if (winner == ConflictWinner.remote) {
              expensesMap[item.entityId] = incoming;
              applied++;
            } else {
              conflicts++;
            }
          }
          break;
        case SyncEntityType.categoryAllocation:
          applied++;
          break;
      }
    }

    final updated = RemoteTripSnapshot(
      inviteCode: normalizedCode,
      trip: tripRecord,
      travelers: travelersMap.values.toList(),
      expenses: expensesMap.values.toList(),
    );

    await cacheSnapshot(updated);
    if (hasCloudBackend) {
      await _putRoomToRest(updated);
    }

    return SyncReport(
      success: true,
      message: hasCloudBackend
          ? 'Synced $applied changes to cloud ($conflicts conflicts)'
          : 'Saved $applied changes locally ($conflicts conflicts)',
      itemsPushed: applied,
      conflictsResolved: conflicts,
      timestamp: DateTime.now().toUtc(),
    );
  }

  @override
  Future<List<SyncEntityRecord>> pullChanges({
    required String inviteCode,
    DateTime? since,
  }) async {
    if (!_isOnline) {
      throw Exception('Cannot pull changes: device is offline');
    }
    await _ensureInitialized();

    final normalizedCode = inviteCode.trim().toUpperCase();
    final snap = hasCloudBackend
        ? (await _getRoomFromRest(normalizedCode) ??
            _cachedByCode[normalizedCode])
        : _cachedByCode[normalizedCode];
    if (snap == null) return [];

    await cacheSnapshot(snap);

    final changes = <SyncEntityRecord>[];
    if (since == null || !snap.trip.updatedAt.isBefore(since)) {
      changes.add(snap.trip);
    }
    for (final t in snap.travelers) {
      if (since == null || !t.updatedAt.isBefore(since)) {
        changes.add(t);
      }
    }
    for (final e in snap.expenses) {
      if (since == null || !e.updatedAt.isBefore(since)) {
        changes.add(e);
      }
    }
    return changes;
  }

  Uri _buildRoomUri(String code) {
    final base = _config.normalizedUrl;
    final token = _config.authToken?.trim();
    final path = '$base/yeetrip_rooms/$code.json';
    if (token != null && token.isNotEmpty) {
      return Uri.parse('$path?auth=${Uri.encodeQueryComponent(token)}');
    }
    return Uri.parse(path);
  }

  Future<void> _putRoomToRest(RemoteTripSnapshot snapshot) async {
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.putUrl(_buildRoomUri(snapshot.inviteCode));
      req.headers.contentType = ContentType.json;
      final body = jsonEncode({
        'inviteCode': snapshot.inviteCode,
        'trip': snapshot.trip.toJson(),
        'travelers': {
          for (final t in snapshot.travelers) t.entityId: t.toJson(),
        },
        'expenses': {
          for (final e in snapshot.expenses) e.entityId: e.toJson(),
        },
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      req.write(body);
      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Cloud server returned HTTP ${res.statusCode}');
      }
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  Future<RemoteTripSnapshot?> _getRoomFromRest(String code) async {
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(_buildRoomUri(code));
      final res = await req.close();
      final text = await utf8.decodeStream(res);
      if (res.statusCode == 404) return null;
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Cloud server returned HTTP ${res.statusCode}');
      }
      if (text.trim().isEmpty || text.trim() == 'null') return null;

      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final tripRaw = decoded['trip'];
      if (tripRaw is! Map) return null;

      final trip = SyncEntityRecord.fromJson(
        Map<String, dynamic>.from(tripRaw),
      );

      final travelers = <SyncEntityRecord>[];
      final rawTr = decoded['travelers'];
      if (rawTr is Map) {
        for (final val in rawTr.values) {
          if (val is Map) {
            final rec = SyncEntityRecord.fromJson(
              Map<String, dynamic>.from(val),
            );
            if (!rec.isDeleted) travelers.add(rec);
          }
        }
      } else if (rawTr is List) {
        for (final val in rawTr) {
          if (val is Map) {
            final rec = SyncEntityRecord.fromJson(
              Map<String, dynamic>.from(val),
            );
            if (!rec.isDeleted) travelers.add(rec);
          }
        }
      }

      final expenses = <SyncEntityRecord>[];
      final rawEx = decoded['expenses'];
      if (rawEx is Map) {
        for (final val in rawEx.values) {
          if (val is Map) {
            final rec = SyncEntityRecord.fromJson(
              Map<String, dynamic>.from(val),
            );
            if (!rec.isDeleted) expenses.add(rec);
          }
        }
      } else if (rawEx is List) {
        for (final val in rawEx) {
          if (val is Map) {
            final rec = SyncEntityRecord.fromJson(
              Map<String, dynamic>.from(val),
            );
            if (!rec.isDeleted) expenses.add(rec);
          }
        }
      }

      return RemoteTripSnapshot(
        inviteCode: code,
        trip: trip,
        travelers: travelers,
        expenses: expenses,
      );
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }
}
