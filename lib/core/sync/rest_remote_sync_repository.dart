import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../app_logger.dart';
import 'conflict_resolver.dart';
import 'invite_code.dart';
import 'local_share_server.dart';
import 'remote_sync_repository.dart';
import 'sync_clock.dart';
import 'sync_models.dart';
import 'sync_room_storage.dart';

typedef FirebaseAuthTokenProvider = Future<String?> Function({
  bool forceRefresh,
});
typedef CurrentUidProvider = String? Function();

class _UnauthorizedRestException implements Exception {
  final String message;
  const _UnauthorizedRestException(this.message);
  @override
  String toString() => message;
}

/// Persistent + HTTPS REST + Same-Wi-Fi/Hotspot P2P sync repository.
///
/// Works seamlessly across three modes:
/// 1. **Live Cloud Server Mode**: When a Firebase Realtime Database REST URL
///    (e.g. `https://<project>-default-rtdb.firebaseio.com`) or compatible REST
///    relay is configured via [updateConfig], uses atomic per-entity REST updates
///    so simultaneous edits from multiple devices never overwrite each other.
/// 2. **Live Same-Wi-Fi / Hotspot Peer Sync**: When connected to a host device via
///    [registerLanPeer], pushes & pulls changes directly over local Wi-Fi/Hotspot.
/// 3. **Local Persistent Cache**: Persists snapshots in [SyncRoomStorage] across restarts.
class HybridRemoteSyncRepository implements RemoteSyncRepository {
  final SyncRoomStorage _storage;
  final ConflictResolver _resolver;
  final Random _random;
  final HttpClient? _httpClient;
  final FirebaseAuthTokenProvider? _authTokenProvider;
  final CurrentUidProvider? _currentUidProvider;

  bool _isOnline = true;
  CloudBackendConfig _config = const CloudBackendConfig();
  bool _initialized = false;

  final Map<String, RemoteTripSnapshot> _cachedByCode = {};
  final Map<String, String> _codeByTripId = {};
  final Map<String, String> _lanHostByCode = {};
  final Map<String, Map<String, bool>> _membersByCode = {};

  HybridRemoteSyncRepository({
    SyncRoomStorage? storage,
    ConflictResolver? resolver,
    Random? random,
    this._httpClient,
    CloudBackendConfig? initialConfig,
    this._authTokenProvider,
    this._currentUidProvider,
  }) : _storage = storage ?? SharedPrefsSyncRoomStorage(),
       _resolver = resolver ?? const ConflictResolver(),
       _random = random ?? Random.secure(),
       _config =
           initialConfig ??
           (storage is SharedPrefsSyncRoomStorage || storage == null
               ? SharedPrefsSyncRoomStorage.defaultCloudConfig
               : const CloudBackendConfig());

  CloudBackendConfig get config => _config;
  bool get hasCloudBackend => _config.isConfigured;

  bool hasLiveTransportForCode(String code) {
    if (hasCloudBackend) return true;
    final host = _lanHostByCode[code.trim().toUpperCase()];
    return host != null && host.trim().isNotEmpty;
  }

  void registerLanPeer(String inviteCode, String? lanHost) {
    final normalized = inviteCode.trim().toUpperCase();
    final host = lanHost?.trim();
    if (host == null || host.isEmpty) {
      _lanHostByCode.remove(normalized);
    } else {
      _lanHostByCode[normalized] = host;
    }
  }

  String? lanHostForCode(String inviteCode) =>
      _lanHostByCode[inviteCode.trim().toUpperCase()];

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
    final rooms = await _storage.loadRooms();
    for (final room in rooms.values) {
      if (room.hasLanPeer) {
        _lanHostByCode[room.inviteCode.trim().toUpperCase()] = room.lanHost!
            .trim();
      }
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

  String generateInviteCode(String tripName) =>
      InviteCode.generate(tripName, _random);

  /// Registers/refreshes a snapshot in local cache.
  Future<void> cacheSnapshot(RemoteTripSnapshot snapshot) async {
    await _ensureInitialized();
    final code = snapshot.inviteCode.trim().toUpperCase();
    final normalizedSnap = RemoteTripSnapshot(
      inviteCode: code,
      trip: snapshot.trip,
      travelers: snapshot.travelers,
      expenses: snapshot.expenses,
      itineraryItems: snapshot.itineraryItems,
      places: snapshot.places,
      comments: snapshot.comments,
      recurringRules: snapshot.recurringRules,
      checklistItems: snapshot.checklistItems,
      bookings: snapshot.bookings,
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
    List<SyncEntityRecord> initialItineraryItems = const [],
    List<SyncEntityRecord> initialPlaces = const [],
    List<SyncEntityRecord> initialComments = const [],
    List<SyncEntityRecord> initialRecurringRules = const [],
    List<SyncEntityRecord> initialChecklistItems = const [],
    List<SyncEntityRecord> initialBookings = const [],
  }) async {
    if (!_isOnline) {
      throw Exception('Cannot create cloud room: device is offline');
    }
    await _ensureInitialized();

    String code = _codeByTripId[tripId] ?? '';
    if (code.isEmpty) {
      for (var attempt = 0; attempt < 8; attempt++) {
        final candidate = generateInviteCode(tripName);
        if (_cachedByCode.containsKey(candidate)) continue;
        if (hasCloudBackend) {
          try {
            final taken = await _getRoomFromRest(candidate);
            if (taken != null) continue;
          } on _UnauthorizedRestException {
            // Room belongs to another member (or guest lacks auth); treat collision check safely.
            if ((_currentUidProvider?.call() ?? '').isNotEmpty) {
              continue;
            }
          }
        }
        code = candidate;
        break;
      }
      if (code.isEmpty) {
        code = generateInviteCode(tripName);
      }
    } else if (hasCloudBackend) {
      // Room already exists locally: never clobber existing remote room data.
      RemoteTripSnapshot? existingRemote;
      try {
        existingRemote = await _getRoomFromRest(code);
      } on _UnauthorizedRestException {
        existingRemote = await _joinAndGetRoom(code);
      }
      if (existingRemote != null) {
        await cacheSnapshot(existingRemote);
        return code;
      }
    }

    final snapshot = RemoteTripSnapshot(
      inviteCode: code,
      trip: initialTripRecord,
      travelers: initialTravelers,
      expenses: initialExpenses,
      itineraryItems: initialItineraryItems,
      places: initialPlaces,
      comments: initialComments,
      recurringRules: initialRecurringRules,
      checklistItems: initialChecklistItems,
      bookings: initialBookings,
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
      RemoteTripSnapshot? remote;
      try {
        remote = await _getRoomFromRest(normalizedCode);
      } on _UnauthorizedRestException {
        remote = await _joinAndGetRoom(normalizedCode);
      }
      if (remote != null) {
        await cacheSnapshot(remote);
        return remote;
      }
    }

    final lanHost = _lanHostByCode[normalizedCode];
    if (lanHost != null && lanHost.isNotEmpty) {
      final peerSnap = await LocalShareServer.pullFromHost(lanHost);
      if (peerSnap != null) {
        await cacheSnapshot(peerSnap);
        return peerSnap;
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
    final lanHost = _lanHostByCode[normalizedCode];

    // If using Same-Wi-Fi/Hotspot peer (without Firebase REST URL), push directly
    // to Host Phone's live HTTP endpoint.
    if (!hasCloudBackend && lanHost != null && lanHost.isNotEmpty) {
      final report = await LocalShareServer.pushToHost(
        lanHost,
        tripId: queueItems.isNotEmpty ? queueItems.first.tripId : '',
        items: queueItems,
      );
      if (!report.success) {
        return report;
      }
    }

    RemoteTripSnapshot? remoteBefore;
    if (hasCloudBackend) {
      try {
        remoteBefore = await _getRoomFromRest(
          normalizedCode,
          includeDeleted: true,
        );
      } on _UnauthorizedRestException {
        remoteBefore = await _joinAndGetRoom(
          normalizedCode,
          includeDeleted: true,
        );
      }
    }
    final current = remoteBefore ?? _cachedByCode[normalizedCode];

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
    final itineraryMap = <String, SyncEntityRecord>{
      for (final i in current.itineraryItems) i.entityId: i,
    };
    final placesMap = <String, SyncEntityRecord>{
      for (final p in current.places) p.entityId: p,
    };
    final commentsMap = <String, SyncEntityRecord>{
      for (final c in current.comments) c.entityId: c,
    };
    final recurringMap = <String, SyncEntityRecord>{
      for (final r in current.recurringRules) r.entityId: r,
    };
    final checklistMap = <String, SyncEntityRecord>{
      for (final c in current.checklistItems) c.entityId: c,
    };
    final bookingsMap = <String, SyncEntityRecord>{
      for (final b in current.bookings) b.entityId: b,
    };

    final restUpdates = <SyncEntityRecord>[];
    int applied = 0;
    int conflicts = 0;

    void mergeRecord(
      Map<String, SyncEntityRecord> store,
      SyncQueueItem item,
      SyncEntityRecord incoming,
    ) {
      final existing = store[item.entityId];
      if (existing == null) {
        store[item.entityId] = incoming;
        restUpdates.add(incoming);
        applied++;
      } else if (item.operation == SyncOperationType.delete) {
        final tombstone = existing.copyWith(
          isDeleted: true,
          version: existing.version + 1,
          updatedAt: item.updatedAt,
        );
        store[item.entityId] = tombstone;
        restUpdates.add(tombstone);
        applied++;
      } else {
        final winner = _resolver.resolveWinner(
          local: existing,
          remote: incoming,
        );
        final merged = _mergeAgainstBase(existing, incoming, item, winner);
        if (merged != null) {
          if (!identical(merged, existing)) {
            store[item.entityId] = merged;
            restUpdates.add(merged);
          }
          applied++;
        } else if (winner == ConflictWinner.remote) {
          store[item.entityId] = incoming;
          restUpdates.add(incoming);
          applied++;
        } else {
          conflicts++;
        }
      }
    }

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
          final mergedTrip = _mergeAgainstBase(
            tripRecord,
            incoming,
            item,
            winner,
          );
          if (mergedTrip != null) {
            if (!identical(mergedTrip, tripRecord)) {
              tripRecord = mergedTrip;
              restUpdates.add(mergedTrip);
            }
            applied++;
          } else if (winner == ConflictWinner.remote) {
            tripRecord = incoming;
            restUpdates.add(incoming);
            applied++;
          } else {
            conflicts++;
          }
          break;
        case SyncEntityType.traveler:
          mergeRecord(travelersMap, item, incoming);
          break;
        case SyncEntityType.expense:
          mergeRecord(expensesMap, item, incoming);
          break;
        case SyncEntityType.categoryAllocation:
          final allocs = item.payload['categoryAllocations'];
          if (allocs is Map) {
            if (_resolver.resolveWinner(local: tripRecord, remote: incoming) ==
                ConflictWinner.remote) {
              tripRecord = tripRecord.copyWith(
                updatedAt: item.updatedAt,
                data: {
                  ...tripRecord.data,
                  'categoryAllocations': Map<String, dynamic>.from(allocs),
                },
              );
              restUpdates.add(tripRecord);
              applied++;
            } else {
              conflicts++;
            }
          } else {
            applied++;
          }
          break;
        case SyncEntityType.itineraryItem:
          mergeRecord(itineraryMap, item, incoming);
          break;
        case SyncEntityType.tripPlace:
          mergeRecord(placesMap, item, incoming);
          break;
        case SyncEntityType.expenseComment:
          mergeRecord(commentsMap, item, incoming);
          break;
        case SyncEntityType.recurringRule:
          mergeRecord(recurringMap, item, incoming);
          break;
        case SyncEntityType.checklistItem:
          mergeRecord(checklistMap, item, incoming);
          break;
        case SyncEntityType.tripBooking:
          mergeRecord(bookingsMap, item, incoming);
          break;
      }
    }

    final updated = RemoteTripSnapshot(
      inviteCode: normalizedCode,
      trip: tripRecord,
      travelers: travelersMap.values.toList(),
      expenses: expensesMap.values.toList(),
      itineraryItems: itineraryMap.values.toList(),
      places: placesMap.values.toList(),
      comments: commentsMap.values.toList(),
      recurringRules: recurringMap.values.toList(),
      checklistItems: checklistMap.values.toList(),
      bookings: bookingsMap.values.toList(),
    );

    await cacheSnapshot(updated);
    if (hasCloudBackend) {
      if (remoteBefore == null) {
        // First time pushing when remote hasn't been seen yet -> multi-path
        // PATCH merges child records cleanly without wiping concurrent rooms.
        await _patchRoomToRest(updated);
      } else {
        // Room already exists -> atomic per-entity writes prevent multi-phone race overwrites!
        for (final rec in restUpdates) {
          await _putEntityToRest(normalizedCode, rec);
        }
      }
    }

    return SyncReport(
      success: true,
      message: hasCloudBackend
          ? 'Synced $applied change(s) to cloud'
          : (lanHost != null && lanHost.isNotEmpty
                ? 'Synced $applied change(s) over Wi-Fi'
                : 'Saved $applied change(s) locally ($conflicts conflicts)'),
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
    RemoteTripSnapshot? snap;
    if (hasCloudBackend) {
      try {
        snap = await _getRoomFromRest(normalizedCode, includeDeleted: true);
      } on _UnauthorizedRestException {
        snap = await _joinAndGetRoom(normalizedCode, includeDeleted: true);
      }
      snap ??= _cachedByCode[normalizedCode];
    } else {
      final lanHost = _lanHostByCode[normalizedCode];
      if (lanHost != null && lanHost.isNotEmpty) {
        snap = await LocalShareServer.pullFromHost(lanHost);
      }
      snap ??= _cachedByCode[normalizedCode];
    }
    if (snap == null) return [];

    await cacheSnapshot(snap);

    // Tolerate up to 10 minutes of clock drift between phones when filtering by `since`.
    final skewCutoff = since?.subtract(const Duration(minutes: 10));

    final changes = <SyncEntityRecord>[];
    if (skewCutoff == null || !snap.trip.updatedAt.isBefore(skewCutoff)) {
      changes.add(snap.trip);
    }
    final collections = [
      snap.travelers,
      snap.expenses,
      snap.itineraryItems,
      snap.places,
      snap.comments,
      snap.recurringRules,
      snap.checklistItems,
      snap.bookings,
    ];
    for (final col in collections) {
      for (final rec in col) {
        if (skewCutoff == null || !rec.updatedAt.isBefore(skewCutoff)) {
          changes.add(rec);
        }
      }
    }
    return changes;
  }

  /// Field-level three-way merge of a pushed local edit ([incoming]) with
  /// the room's current record ([existing]). Returns `null` when no base is
  /// known (falls back to whole-record LWW), and [existing] itself when the
  /// merge changes nothing.
  SyncEntityRecord? _mergeAgainstBase(
    SyncEntityRecord existing,
    SyncEntityRecord incoming,
    SyncQueueItem item,
    ConflictWinner winner,
  ) {
    final base = item.basePayload;
    if (base == null || existing.isDeleted) return null;
    final mergedData = ConflictResolver.mergeFields(
      base: base,
      local: incoming.data,
      remote: existing.data,
      winner: winner == ConflictWinner.remote
          ? ConflictWinner.local
          : ConflictWinner.remote,
    );
    if (existing.entityType == SyncEntityType.expense &&
        mergedData['amountPaise'] is int &&
        mergedData['paidBy'] is String) {
      final rawSplits = (mergedData['splits'] as List? ?? const [])
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      mergedData['splits'] = ConflictResolver.reconcileExpenseSplits(
        amountPaise: mergedData['amountPaise'] as int,
        paidByTravelerId: mergedData['paidBy'] as String,
        splits: rawSplits,
      );
    }
    // Nothing new to write: the room already holds the merged state.
    if (jsonEncode(mergedData) == jsonEncode(existing.data)) return existing;
    final stamp = SyncClock.instance.now();
    return existing.copyWith(
      data: mergedData,
      version:
          (existing.version > incoming.version
              ? existing.version
              : incoming.version) +
          1,
      updatedAt: stamp,
    );
  }

  Future<Uri> _buildRoomUri(
    String code, {
    String? childPath,
    bool forceRefreshAuth = false,
  }) async {
    final base = _config.normalizedUrl;
    String? token;
    if (_authTokenProvider != null) {
      try {
        token = (await _authTokenProvider(forceRefresh: forceRefreshAuth))
            ?.trim();
      } catch (e, st) {
        AppLogger.logError('Failed to resolve Firebase auth token', e, st);
      }
    }
    token = (token != null && token.isNotEmpty)
        ? token
        : _config.authToken?.trim();
    final suffix = childPath != null ? '/$childPath' : '';
    final path = '$base/yeetrip_rooms/$code$suffix.json';
    if (token != null && token.isNotEmpty) {
      return Uri.parse('$path?auth=${Uri.encodeQueryComponent(token)}');
    }
    return Uri.parse(path);
  }

  Future<RemoteTripSnapshot?> _joinAndGetRoom(
    String code, {
    bool includeDeleted = false,
  }) async {
    final uid = _currentUidProvider?.call()?.trim();
    if (uid == null || uid.isEmpty) {
      throw const _UnauthorizedRestException(
        'Sign in with your account to access synced cloud trips.',
      );
    }
    final joined = await _joinRoomMembership(code, uid);
    if (!joined) return null;
    try {
      return await _getRoomFromRest(code, includeDeleted: includeDeleted);
    } on _UnauthorizedRestException {
      return null;
    }
  }

  Future<bool> _joinRoomMembership(String code, String uid) async {
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = await _buildRoomUri(code, childPath: 'members/$uid');
      final req = await client.putUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(true));
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final existing = _membersByCode[code] ?? <String, bool>{};
        _membersByCode[code] = {...existing, uid: true};
        return true;
      }
      return false;
    } catch (_) {
      return false;
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  Future<void> _putEntityToRest(
    String code,
    SyncEntityRecord record, {
    bool forceRefreshAuth = false,
  }) async {
    final childPath = switch (record.entityType) {
      SyncEntityType.trip => 'trip',
      SyncEntityType.traveler => 'travelers/${record.entityId}',
      SyncEntityType.expense => 'expenses/${record.entityId}',
      SyncEntityType.categoryAllocation => 'trip',
      SyncEntityType.itineraryItem => 'itineraryItems/${record.entityId}',
      SyncEntityType.tripPlace => 'places/${record.entityId}',
      SyncEntityType.expenseComment => 'comments/${record.entityId}',
      SyncEntityType.recurringRule => 'recurringRules/${record.entityId}',
      SyncEntityType.checklistItem => 'checklistItems/${record.entityId}',
      SyncEntityType.tripBooking => 'bookings/${record.entityId}',
    };

    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = await _buildRoomUri(
        code,
        childPath: childPath,
        forceRefreshAuth: forceRefreshAuth,
      );
      final req = await client.putUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(record.toJson()));
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      if ((res.statusCode == 401 || res.statusCode == 403) &&
          !forceRefreshAuth &&
          _authTokenProvider != null) {
        return await _putEntityToRest(code, record, forceRefreshAuth: true);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Cloud server returned HTTP ${res.statusCode}');
      }
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  Future<void> _patchRoomToRest(
    RemoteTripSnapshot snapshot, {
    bool forceRefreshAuth = false,
  }) async {
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = await _buildRoomUri(
        snapshot.inviteCode,
        forceRefreshAuth: forceRefreshAuth,
      );
      final req = await client.patchUrl(uri);
      req.headers.contentType = ContentType.json;
      final currentUid = _currentUidProvider?.call()?.trim();
      final members = <String, bool>{
        ...?_membersByCode[snapshot.inviteCode],
        if (currentUid != null && currentUid.isNotEmpty) currentUid: true,
      };
      if (members.isNotEmpty) {
        _membersByCode[snapshot.inviteCode] = members;
      }

      final patch = <String, dynamic>{
        'inviteCode': snapshot.inviteCode,
        'trip': snapshot.trip.toJson(),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        for (final t in snapshot.travelers)
          'travelers/${t.entityId}': t.toJson(),
        for (final e in snapshot.expenses) 'expenses/${e.entityId}': e.toJson(),
        for (final i in snapshot.itineraryItems)
          'itineraryItems/${i.entityId}': i.toJson(),
        for (final p in snapshot.places) 'places/${p.entityId}': p.toJson(),
        for (final c in snapshot.comments) 'comments/${c.entityId}': c.toJson(),
        for (final r in snapshot.recurringRules)
          'recurringRules/${r.entityId}': r.toJson(),
        for (final c in snapshot.checklistItems)
          'checklistItems/${c.entityId}': c.toJson(),
        for (final b in snapshot.bookings) 'bookings/${b.entityId}': b.toJson(),
        for (final m in members.entries) 'members/${m.key}': m.value,
      };
      req.write(jsonEncode(patch));
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      if ((res.statusCode == 401 || res.statusCode == 403) &&
          !forceRefreshAuth &&
          _authTokenProvider != null) {
        return await _patchRoomToRest(snapshot, forceRefreshAuth: true);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Cloud server returned HTTP ${res.statusCode}');
      }
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  Future<void> _putRoomToRest(
    RemoteTripSnapshot snapshot, {
    bool forceRefreshAuth = false,
  }) async {
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = await _buildRoomUri(
        snapshot.inviteCode,
        forceRefreshAuth: forceRefreshAuth,
      );
      final req = await client.putUrl(uri);
      req.headers.contentType = ContentType.json;
      final currentUid = _currentUidProvider?.call()?.trim();
      final members = <String, bool>{
        ...?_membersByCode[snapshot.inviteCode],
        if (currentUid != null && currentUid.isNotEmpty) currentUid: true,
      };
      if (members.isNotEmpty) {
        _membersByCode[snapshot.inviteCode] = members;
      }
      final body = jsonEncode({
        'inviteCode': snapshot.inviteCode,
        'trip': snapshot.trip.toJson(),
        'travelers': _recordsToRestMap(snapshot.travelers),
        'expenses': _recordsToRestMap(snapshot.expenses),
        if (snapshot.itineraryItems.isNotEmpty)
          'itineraryItems': _recordsToRestMap(snapshot.itineraryItems),
        if (snapshot.places.isNotEmpty)
          'places': _recordsToRestMap(snapshot.places),
        if (snapshot.comments.isNotEmpty)
          'comments': _recordsToRestMap(snapshot.comments),
        if (snapshot.recurringRules.isNotEmpty)
          'recurringRules': _recordsToRestMap(snapshot.recurringRules),
        if (snapshot.checklistItems.isNotEmpty)
          'checklistItems': _recordsToRestMap(snapshot.checklistItems),
        if (snapshot.bookings.isNotEmpty)
          'bookings': _recordsToRestMap(snapshot.bookings),
        if (members.isNotEmpty) 'members': members,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      });
      req.write(body);
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      if ((res.statusCode == 401 || res.statusCode == 403) &&
          !forceRefreshAuth &&
          _authTokenProvider != null) {
        return await _putRoomToRest(snapshot, forceRefreshAuth: true);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Cloud server returned HTTP ${res.statusCode}');
      }
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  Future<RemoteTripSnapshot?> _getRoomFromRest(
    String code, {
    bool includeDeleted = false,
    bool forceRefreshAuth = false,
  }) async {
    final client = _httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = await _buildRoomUri(code, forceRefreshAuth: forceRefreshAuth);
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 10));
      final text = await utf8.decodeStream(res);
      if (res.statusCode == 404) return null;
      if (res.statusCode == 401 || res.statusCode == 403) {
        if (!forceRefreshAuth && _authTokenProvider != null) {
          return await _getRoomFromRest(
            code,
            includeDeleted: includeDeleted,
            forceRefreshAuth: true,
          );
        }
        throw _UnauthorizedRestException(
          'Cloud server returned HTTP ${res.statusCode}',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('Cloud server returned HTTP ${res.statusCode}');
      }
      if (text.trim().isEmpty || text.trim() == 'null') return null;

      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final rawMembers = decoded['members'];
      if (rawMembers is Map) {
        _membersByCode[code] = {
          for (final entry in rawMembers.entries)
            if (entry.value == true) entry.key.toString(): true,
        };
      }
      final tripRaw = decoded['trip'];
      if (tripRaw is! Map) return null;

      final trip = SyncEntityRecord.fromJson(
        Map<String, dynamic>.from(tripRaw),
      );

      return RemoteTripSnapshot(
        inviteCode: code,
        trip: trip,
        travelers: _parseRestCollection(
          decoded['travelers'],
          includeDeleted: includeDeleted,
        ),
        expenses: _parseRestCollection(
          decoded['expenses'],
          includeDeleted: includeDeleted,
        ),
        itineraryItems: _parseRestCollection(
          decoded['itineraryItems'],
          includeDeleted: includeDeleted,
        ),
        places: _parseRestCollection(
          decoded['places'],
          includeDeleted: includeDeleted,
        ),
        comments: _parseRestCollection(
          decoded['comments'],
          includeDeleted: includeDeleted,
        ),
        recurringRules: _parseRestCollection(
          decoded['recurringRules'],
          includeDeleted: includeDeleted,
        ),
        checklistItems: _parseRestCollection(
          decoded['checklistItems'],
          includeDeleted: includeDeleted,
        ),
        bookings: _parseRestCollection(
          decoded['bookings'],
          includeDeleted: includeDeleted,
        ),
      );
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  static Map<String, dynamic> _recordsToRestMap(
    List<SyncEntityRecord> records,
  ) => {for (final r in records) r.entityId: r.toJson()};

  static List<SyncEntityRecord> _parseRestCollection(
    dynamic raw, {
    required bool includeDeleted,
  }) {
    final result = <SyncEntityRecord>[];
    final Iterable<dynamic> values = raw is Map
        ? raw.values
        : (raw is List ? raw : const <dynamic>[]);
    for (final val in values) {
      if (val is Map) {
        final rec = SyncEntityRecord.fromJson(Map<String, dynamic>.from(val));
        if (includeDeleted || !rec.isDeleted) result.add(rec);
      }
    }
    return result;
  }
}
