import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../data/local/app_database.dart' hide Traveler;
import '../../features/trips/domain/trip_model.dart';
import 'conflict_resolver.dart';
import 'sync_clock.dart';
import 'remote_sync_repository.dart';
import 'rest_remote_sync_repository.dart';
import 'sync_cycle_runner.dart';
import 'sync_join_helper.dart';
import 'sync_models.dart';
import 'sync_queue.dart';
import 'sync_room_storage.dart';
import 'sync_snapshot_builder.dart';

export 'sync_join_helper.dart' show TripInviteNotFoundException;

/// Orchestrates local SQLite persistence, offline queueing, remote/LAN syncing,
/// portable invite import/export, and deterministic conflict resolution.
class SyncEngine {
  final AppDatabase _db;
  final RemoteSyncRepository _remoteSync;
  final SyncQueue _syncQueue;
  final ConflictResolver _resolver;
  final SyncRoomStorage _roomStorage;
  final Uuid _uuid;

  final Map<String, TripSyncRoom> _rooms = {};
  final _roomStreamControllers = <String, StreamController<TripSyncRoom?>>{};
  final Map<String, Future<SyncReport>> _inFlightSyncs = {};
  final Set<String> _resyncAfterInFlight = {};
  final Map<String, DateTime> _lastSyncedSnapshotTimes = {};

  /// Entity data as last agreed with the room (after a completed sync cycle),
  /// attached to queued edits as the base for field-level merges.
  final Map<String, Map<String, dynamic>> _lastAgreedData = {};
  bool _roomsLoaded = false;

  /// Optional callback fired whenever local changes push/merge so host LAN server
  /// keeps serving fresh data without hitting SQLite needlessly.
  void Function(RemoteTripSnapshot snapshot)? onLiveSnapshotUpdated;

  /// Optional callback fired when a trip leaves or unlinks its sync room.
  void Function(String tripId)? onRoomLeft;

  SyncEngine({
    required this._db,
    required this._remoteSync,
    SyncQueue? syncQueue,
    ConflictResolver? resolver,
    SyncRoomStorage? roomStorage,
    Uuid? uuid,
  }) : _syncQueue = syncQueue ?? SyncQueue(),
       _resolver = resolver ?? const ConflictResolver(),
       _roomStorage = roomStorage ?? InMemorySyncRoomStorage(),
       _uuid = uuid ?? const Uuid();

  SyncQueue get queue => _syncQueue;
  RemoteSyncRepository get remoteSync => _remoteSync;

  bool get hasConfiguredCloudBackend {
    final remote = _remoteSync;
    if (remote is HybridRemoteSyncRepository) {
      return remote.hasCloudBackend;
    }
    return false;
  }

  /// True when a trip has an active multi-device transport (Firebase/REST URL,
  /// remembered Wi-Fi/Hotspot host, or mock test server).
  bool hasLiveTransport(String tripId) {
    final remote = _remoteSync;
    if (remote is HybridRemoteSyncRepository) {
      final room = _rooms[tripId];
      if (remote.hasCloudBackend) return true;
      if (room != null && room.hasLanPeer) return true;
      return false;
    }
    return true;
  }

  StreamController<TripSyncRoom?> _getController(String tripId) {
    return _roomStreamControllers.putIfAbsent(
      tripId,
      () => StreamController<TripSyncRoom?>.broadcast(),
    );
  }

  Future<void> _ensureRoomsLoaded() async {
    if (_roomsLoaded) return;
    _roomsLoaded = true;
    final stored = await _roomStorage.loadRooms();
    for (final entry in stored.entries) {
      _rooms.putIfAbsent(entry.key, () => entry.value);
      if (entry.value.hasLanPeer && _remoteSync is HybridRemoteSyncRepository) {
        _remoteSync.registerLanPeer(
          entry.value.inviteCode,
          entry.value.lanHost,
        );
      }
    }
    if (_syncQueue.allItems.isEmpty) {
      final savedQueue = await _roomStorage.loadQueue();
      if (savedQueue.isNotEmpty) {
        _syncQueue.replaceAll(savedQueue);
      }
    }
  }

  Future<void> _persistQueue() async {
    await _roomStorage.saveQueue(_syncQueue.allItems);
  }

  /// Observes real-time sync room state for a trip, yielding latest state immediately.
  Stream<TripSyncRoom?> watchSyncRoom(String tripId) async* {
    await _ensureRoomsLoaded();
    yield _rooms[tripId];
    yield* _getController(tripId).stream;
  }

  /// Observes current sync status for a trip.
  Stream<SyncStatus> watchSyncStatus(String tripId) {
    return watchSyncRoom(tripId).map(
      (room) =>
          room?.status ??
          (_remoteSync.isOnline ? SyncStatus.synced : SyncStatus.offline),
    );
  }

  TripSyncRoom? getSyncRoom(String tripId) => _rooms[tripId];

  void _updateRoom(TripSyncRoom room) {
    _rooms[room.tripId] = room;
    if (room.hasLanPeer && _remoteSync is HybridRemoteSyncRepository) {
      _remoteSync.registerLanPeer(room.inviteCode, room.lanHost);
    }
    unawaited(_roomStorage.saveRoom(room));
    _getController(room.tripId).add(room);
  }

  Future<void> setWifiServerEnabled(String tripId, bool enabled) async {
    await _ensureRoomsLoaded();
    final room = _rooms[tripId];
    if (room == null) return;
    _updateRoom(room.copyWith(wifiServerEnabled: enabled));
  }

  /// Disconnects/unjoins a local trip from its sync room without deleting local trip data.
  Future<void> leaveRoom(String tripId) async {
    await _ensureRoomsLoaded();
    _rooms.remove(tripId);
    final pending = _syncQueue.getItemsForTrip(tripId);
    if (pending.isNotEmpty) {
      _syncQueue.removeItems(pending.map((i) => i.id).toList());
      await _persistQueue();
    }
    await _roomStorage.removeRoom(tripId);
    onRoomLeft?.call(tripId);
    _getController(tripId).add(null);
  }

  /// Builds a complete [RemoteTripSnapshot] from current SQLite rows for [tripId].
  Future<RemoteTripSnapshot> buildTripSnapshot(
    String tripId, {
    String? inviteCode,
  }) async {
    await _ensureRoomsLoaded();
    return SyncSnapshotBuilder.buildTripSnapshot(
      db: _db,
      tripId: tripId,
      resolvedInviteCode: inviteCode ?? _rooms[tripId]?.inviteCode,
      lastSyncedSnapshotTimes: _lastSyncedSnapshotTimes,
    );
  }

  /// Shares a local trip to cloud/room, creating or refreshing a room and returning its code.
  Future<TripSyncRoom> shareTrip(String tripId) async {
    await _ensureRoomsLoaded();
    return SyncJoinHelper.shareTrip(
      tripId: tripId,
      remoteSync: _remoteSync,
      existingRoom: _rooms[tripId],
      buildTripSnapshot: buildTripSnapshot,
      updateRoom: _updateRoom,
      syncTrip: syncTrip,
    );
  }

  /// Attaches or updates a same-Wi-Fi/Hotspot host address for a trip room
  /// and triggers a bidirectional sync if live transport becomes available.
  Future<void> attachLanHost(String tripId, String? lanHost) async {
    await _ensureRoomsLoaded();
    final room = _rooms[tripId];
    final clean = lanHost?.trim();
    if (room == null || clean == null || clean.isEmpty) return;
    _updateRoom(room.copyWith(lanHost: clean));
    scheduleAutoSync(tripId);
  }

  /// Joins a remote trip via a 6-character invite code (or embedded invite URI)
  /// and downloads it into local SQLite.
  Future<TripWithDetails> joinTripByCode(String inviteCode) async {
    await _ensureRoomsLoaded();
    return SyncJoinHelper.joinTripByCode(
      inviteCode: inviteCode,
      remoteSync: _remoteSync,
      joinFromSnapshot: joinFromSnapshot,
      attachLanHost: attachLanHost,
    );
  }

  /// Joins a trip from a portable [RemoteTripSnapshot] (QR payload / link / cloud / LAN).
  Future<TripWithDetails> joinFromSnapshot(
    RemoteTripSnapshot snapshot, {
    String? joiningTravelerName,
    String? joiningTravelerUpi,
  }) async {
    await _ensureRoomsLoaded();
    return SyncJoinHelper.joinFromSnapshot(
      db: _db,
      remoteSync: _remoteSync,
      syncQueue: _syncQueue,
      lastSyncedSnapshotTimes: _lastSyncedSnapshotTimes,
      snapshot: snapshot,
      existingRoom: _rooms[snapshot.trip.tripId],
      updateRoom: _updateRoom,
      hasLiveTransport: hasLiveTransport,
      syncTrip: syncTrip,
      ensureJoiningTraveler: ensureJoiningTraveler,
      joiningTravelerName: joiningTravelerName,
      joiningTravelerUpi: joiningTravelerUpi,
    );
  }

  /// Ensures [name] exists as a [Traveler] in the joined [tripId], adding them
  /// or backfilling their [upiVpa] if missing. Safe no-op if [tripId] is absent locally.
  Future<void> ensureJoiningTraveler({
    required String tripId,
    required String name,
    String? upiVpa,
    bool queueForSync = true,
  }) async {
    await _ensureRoomsLoaded();
    await SyncJoinHelper.ensureJoiningTraveler(
      db: _db,
      uuid: _uuid,
      tripId: tripId,
      name: name,
      upiVpa: upiVpa,
      queueForSync: queueForSync,
      recordLocalTravelerChange: recordLocalTravelerChange,
    );
  }

  /// Applies incoming push items received over same-Wi-Fi/Hotspot directly into
  /// the Host device's SQLite database and cached room snapshot.
  Future<SyncReport> receiveLanPush(
    String tripId,
    List<SyncQueueItem> items,
  ) async {
    await _ensureRoomsLoaded();
    return SyncJoinHelper.receiveLanPush(
      db: _db,
      resolver: _resolver,
      remoteSync: _remoteSync,
      syncQueue: _syncQueue,
      lastSyncedSnapshotTimes: _lastSyncedSnapshotTimes,
      tripId: tripId,
      items: items,
      room: _rooms[tripId],
      updateRoom: _updateRoom,
      buildTripSnapshot: buildTripSnapshot,
      onLiveSnapshotUpdated: onLiveSnapshotUpdated,
    );
  }

  /// Performs a coalesced bidirectional sync cycle for [tripId].
  /// If new local mutations enter the queue while a cycle is already running,
  /// schedules one follow-up sweep right after completion.
  Future<SyncReport> syncTrip(String tripId) {
    final existing = _inFlightSyncs[tripId];
    if (existing != null) {
      if (_syncQueue.countForTrip(tripId) > 0) {
        _resyncAfterInFlight.add(tripId);
      }
      return existing;
    }

    final future = _performSyncTrip(tripId);
    _inFlightSyncs[tripId] = future;
    return future.whenComplete(() {
      if (identical(_inFlightSyncs[tripId], future)) {
        _inFlightSyncs.remove(tripId);
      }
      if (_resyncAfterInFlight.remove(tripId) &&
          _syncQueue.countForTrip(tripId) > 0 &&
          hasLiveTransport(tripId) &&
          _remoteSync.isOnline) {
        scheduleAutoSync(tripId);
      }
    });
  }

  /// Schedules a non-blocking sync when a trip is linked to an active transport.
  void scheduleAutoSync(String tripId) {
    unawaited(_autoSyncIfLinked(tripId));
  }

  Future<void> _autoSyncIfLinked(String tripId) async {
    await _ensureRoomsLoaded();
    if (!_rooms.containsKey(tripId)) return;
    if (!hasLiveTransport(tripId)) return;
    if (!_remoteSync.isOnline) return;
    await syncTrip(tripId);
  }

  Future<SyncReport> _performSyncTrip(String tripId) async {
    await _ensureRoomsLoaded();
    return SyncCycleRunner.performSyncTrip(
      db: _db,
      remoteSync: _remoteSync,
      syncQueue: _syncQueue,
      resolver: _resolver,
      lastSyncedSnapshotTimes: _lastSyncedSnapshotTimes,
      tripId: tripId,
      room: _rooms[tripId],
      hasLiveTransport: hasLiveTransport,
      updateRoom: _updateRoom,
      persistQueue: _persistQueue,
      buildTripSnapshot: buildTripSnapshot,
      onLiveSnapshotUpdated: (snap) {
        _rememberAgreedState(snap);
        onLiveSnapshotUpdated?.call(snap);
      },
    );
  }

  void _rememberAgreedState(RemoteTripSnapshot snap) {
    void put(Iterable<SyncEntityRecord> records) {
      for (final r in records) {
        _lastAgreedData[r.entityId] = Map<String, dynamic>.from(r.data);
      }
    }

    put([snap.trip]);
    put(snap.travelers);
    put(snap.expenses);
    put(snap.itineraryItems);
    put(snap.places);
    put(snap.comments);
    put(snap.recurringRules);
    put(snap.checklistItems);
    put(snap.bookings);
  }

  /// Called automatically by expense repositories after SQLite commits. Only
  /// queues & triggers background sync when [tripId] is linked to a sync room.
  Future<void> onLocalExpenseRepositoryChange({
    required String tripId,
    required String expenseId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) async {
    await onLocalEntityRepositoryChange(
      tripId: tripId,
      entityType: SyncEntityType.expense,
      entityId: expenseId,
      isDelete: operation == SyncOperationType.delete,
      data: data,
    );
  }

  /// Called automatically by trip, traveler, budget, itinerary, place, comment,
  /// and recurring repositories after SQLite commits.
  Future<void> onLocalEntityRepositoryChange({
    required String tripId,
    required SyncEntityType entityType,
    required String entityId,
    required bool isDelete,
    Map<String, dynamic>? data,
  }) async {
    if (entityType == SyncEntityType.trip && isDelete) {
      await leaveRoom(tripId);
      return;
    }

    await _ensureRoomsLoaded();
    final room = _rooms[tripId];
    if (room == null) return;

    _enqueueEntityChange(
      tripId: tripId,
      entityType: entityType,
      entityId: entityId,
      operation: isDelete ? SyncOperationType.delete : SyncOperationType.update,
      data: data ?? const {},
    );

    if (_remoteSync is HybridRemoteSyncRepository) {
      final snap = await buildTripSnapshot(tripId, inviteCode: room.inviteCode);
      await _remoteSync.cacheSnapshot(snap);
      onLiveSnapshotUpdated?.call(snap);
    }

    if (hasLiveTransport(tripId) && _remoteSync.isOnline) {
      scheduleAutoSync(tripId);
    }
  }

  void _enqueueEntityChange({
    required String tripId,
    required SyncEntityType entityType,
    required String entityId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) {
    final nowUtc = SyncClock.instance.now();
    _lastSyncedSnapshotTimes[entityId] = nowUtc;
    _syncQueue.enqueue(
      SyncQueueItem(
        id: '${entityId}_${nowUtc.microsecondsSinceEpoch}',
        tripId: tripId,
        entityType: entityType,
        entityId: entityId,
        operation: operation,
        version: 1,
        updatedAt: nowUtc,
        payload: data,
        createdAt: nowUtc,
        basePayload: _lastAgreedData[entityId],
      ),
    );
    unawaited(_persistQueue());

    final room = _rooms[tripId];
    if (room != null) {
      _updateRoom(
        room.copyWith(pendingChangesCount: _syncQueue.countForTrip(tripId)),
      );
    }
  }

  /// Enqueues an expense add/edit/delete mutation and saves queue cleanly.
  void recordLocalExpenseChange({
    required String tripId,
    required String expenseId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) {
    _enqueueEntityChange(
      tripId: tripId,
      entityType: SyncEntityType.expense,
      entityId: expenseId,
      operation: operation,
      data: data,
    );
  }

  /// Enqueues a traveler add/update mutation and saves queue cleanly.
  void recordLocalTravelerChange({
    required String tripId,
    required String travelerId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) {
    _enqueueEntityChange(
      tripId: tripId,
      entityType: SyncEntityType.traveler,
      entityId: travelerId,
      operation: operation,
      data: data,
    );
  }
}
