import 'dart:async';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/local/app_database.dart' hide Traveler;
import '../../data/repositories/expense_repository.dart';
import '../../features/trips/domain/trip_model.dart';
import 'conflict_resolver.dart';
import 'remote_sync_repository.dart';
import 'rest_remote_sync_repository.dart';
import 'sync_models.dart';
import 'sync_queue.dart';
import 'sync_room_storage.dart';
import 'trip_invite_codec.dart';

/// Thrown when a short invite code cannot be found on the active sync source.
class TripInviteNotFoundException implements Exception {
  final String inviteCode;
  final bool hasCloudBackend;

  const TripInviteNotFoundException({
    required this.inviteCode,
    required this.hasCloudBackend,
  });

  @override
  String toString() => hasCloudBackend
      ? 'Trip with invite code "$inviteCode" was not found on the cloud server.'
      : 'Trip with invite code "$inviteCode" was not found locally. Ask your friend to share the QR code, Wi-Fi Link, or Invite File (or connect the same Cloud Server URL in Cloud Sync).';
}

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
  final Map<String, DateTime> _lastSyncedSnapshotTimes = {};
  bool _roomsLoaded = false;

  /// Optional callback fired whenever local changes push/merge so host LAN server
  /// keeps serving fresh data without hitting SQLite needlessly.
  void Function(RemoteTripSnapshot snapshot)? onLiveSnapshotUpdated;

  SyncEngine({
    required this._db,
    required this._remoteSync,
    SyncQueue? syncQueue,
    ConflictResolver? resolver,
    SyncRoomStorage? roomStorage,
    Uuid? uuid,
  })  : _syncQueue = syncQueue ?? SyncQueue(),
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
      if (entry.value.hasLanPeer &&
          _remoteSync is HybridRemoteSyncRepository) {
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

  /// Builds a complete [RemoteTripSnapshot] from current SQLite rows for [tripId].
  Future<RemoteTripSnapshot> buildTripSnapshot(
    String tripId, {
    String? inviteCode,
  }) async {
    await _ensureRoomsLoaded();

    final tripRow = await (_db.select(_db.trips)
          ..where((t) => t.id.equals(tripId)))
        .getSingleOrNull();
    if (tripRow == null) {
      throw Exception('Trip not found locally: $tripId');
    }

    final travelerRows = await (_db.select(_db.travelers)
          ..where((t) => t.tripId.equals(tripId)))
        .get();

    final allocationRows = await (_db.select(_db.categoryAllocations)
          ..where((c) => c.tripId.equals(tripId)))
        .get();

    final expenseRows = await (_db.select(_db.expenses)
          ..where((e) => e.tripId.equals(tripId)))
        .get();

    final allocationsMap = <String, int>{
      for (final a in allocationRows) a.category: a.percent,
    };

    final nowUtc = DateTime.now().toUtc();

    final tripRecord = SyncEntityRecord(
      entityId: tripRow.id,
      entityType: SyncEntityType.trip,
      tripId: tripRow.id,
      version: 1,
      updatedAt: nowUtc,
      data: {
        'name': tripRow.name,
        'totalBudgetPaise': tripRow.totalBudgetPaise,
        'days': tripRow.days,
        'currency': tripRow.currency,
        'createdAt': tripRow.createdAt.toUtc().toIso8601String(),
        if (tripRow.destination != null) 'destination': tripRow.destination,
        'status': tripRow.status,
        if (tripRow.startDate != null)
          'startDate': tripRow.startDate!.toUtc().toIso8601String(),
        if (tripRow.endDate != null)
          'endDate': tripRow.endDate!.toUtc().toIso8601String(),
        'categoryAllocations': allocationsMap,
      },
    );

    final travelerRecords = travelerRows
        .map(
          (t) => SyncEntityRecord(
            entityId: t.id,
            entityType: SyncEntityType.traveler,
            tripId: tripId,
            version: 1,
            updatedAt: nowUtc,
            data: {
              'name': t.name,
              'upiVpa': t.upiVpa,
              if (t.phone != null) 'phone': t.phone,
            },
          ),
        )
        .toList();

    final expenseRecords = <SyncEntityRecord>[];
    for (final exp in expenseRows) {
      final splits = await (_db.select(_db.expenseSplits)
            ..where((s) => s.expenseId.equals(exp.id)))
          .get();

      expenseRecords.add(
        _recordFromExpenseRow(
          exp,
          splits
              .map((s) => {
                    'travelerId': s.travelerId,
                    'sharePaise': s.sharePaise,
                  })
              .toList(),
          updatedAt: _lastSyncedSnapshotTimes[exp.id] ?? exp.createdAt.toUtc(),
        ),
      );
    }

    final resolvedCode = inviteCode ??
        _rooms[tripId]?.inviteCode ??
        _generateFallbackCode(tripRow.name);

    return RemoteTripSnapshot(
      inviteCode: resolvedCode,
      trip: tripRecord,
      travelers: travelerRecords,
      expenses: expenseRecords,
    );
  }

  SyncEntityRecord _recordFromExpenseRow(
    Expense exp,
    List<Map<String, dynamic>> splits, {
    DateTime? updatedAt,
  }) {
    return SyncEntityRecord(
      entityId: exp.id,
      entityType: SyncEntityType.expense,
      tripId: exp.tripId,
      version: 1,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
      data: {
        'description': exp.description,
        'amountPaise': exp.amountPaise,
        'category': exp.category,
        'paidBy': exp.paidBy,
        'source': exp.source,
        'confirmed': exp.confirmed,
        'upiTxnId': exp.upiTxnId,
        if (exp.notes != null) 'notes': exp.notes,
        'tags': DriftExpenseRepository.decodeTags(exp.tagsJson),
        if (exp.originalCurrency != null)
          'originalCurrency': exp.originalCurrency,
        if (exp.originalAmountPaise != null)
          'originalAmountPaise': exp.originalAmountPaise,
        if (exp.exchangeRate != null) 'exchangeRate': exp.exchangeRate,
        'createdAt': exp.createdAt.toUtc().toIso8601String(),
        'splits': splits,
      },
    );
  }

  String _generateFallbackCode(String tripName) {
    final clean = tripName.replaceAll(RegExp(r'[^a-zA-Z]'), '').toUpperCase();
    final prefix =
        clean.length >= 3 ? clean.substring(0, 3) : clean.padRight(3, 'X');
    return '$prefix-101';
  }

  /// Shares a local trip to cloud/room, creating or refreshing a room and returning its code.
  Future<TripSyncRoom> shareTrip(String tripId) async {
    await _ensureRoomsLoaded();

    final snapshot = await buildTripSnapshot(
      tripId,
      inviteCode: _rooms[tripId]?.inviteCode,
    );

    final existingRoom = _rooms[tripId];
    if (existingRoom != null) {
      if (_remoteSync is HybridRemoteSyncRepository) {
        final fullSnap = RemoteTripSnapshot(
          inviteCode: existingRoom.inviteCode,
          trip: snapshot.trip,
          travelers: snapshot.travelers,
          expenses: snapshot.expenses,
        );
        await _remoteSync.cacheSnapshot(fullSnap);
        if (_remoteSync.hasCloudBackend && _remoteSync.isOnline) {
          await _remoteSync.createSyncRoom(
            tripId: tripId,
            tripName: snapshot.trip.data['name'] as String,
            initialTripRecord: snapshot.trip,
            initialTravelers: snapshot.travelers,
            initialExpenses: snapshot.expenses,
          );
          _updateRoom(existingRoom);
          unawaited(syncTrip(tripId));
          return existingRoom;
        }
      }
      _updateRoom(existingRoom);
      return existingRoom;
    }

    final inviteCode = await _remoteSync.createSyncRoom(
      tripId: tripId,
      tripName: snapshot.trip.data['name'] as String,
      initialTripRecord: snapshot.trip,
      initialTravelers: snapshot.travelers,
      initialExpenses: snapshot.expenses,
    );

    final room = TripSyncRoom(
      tripId: tripId,
      inviteCode: inviteCode,
      createdAt: DateTime.now().toUtc(),
      lastSyncedAt: DateTime.now().toUtc(),
      status: SyncStatus.synced,
    );

    _updateRoom(room);
    return room;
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

    final parsed = TripInviteCodec.extract(inviteCode);
    if (parsed != null && parsed.hasEmbeddedSnapshot) {
      final trip = await joinFromSnapshot(parsed.snapshot!);
      if (parsed.hasLanHost) {
        await attachLanHost(trip.id, parsed.lanHost);
      }
      return trip;
    }

    final lookupCode = parsed?.inviteCode ?? inviteCode.trim().toUpperCase();
    if (parsed?.hasLanHost == true &&
        _remoteSync is HybridRemoteSyncRepository) {
      _remoteSync.registerLanPeer(lookupCode, parsed!.lanHost);
    }

    final snapshot = await _remoteSync.fetchTripByInviteCode(lookupCode);
    if (snapshot == null) {
      final hasCloud = _remoteSync is HybridRemoteSyncRepository &&
          (await _remoteSync.getConfig()).isConfigured;
      throw TripInviteNotFoundException(
        inviteCode: lookupCode,
        hasCloudBackend: hasCloud,
      );
    }

    final trip = await joinFromSnapshot(snapshot);
    if (parsed?.hasLanHost == true) {
      await attachLanHost(trip.id, parsed!.lanHost);
    }
    return trip;
  }

  /// Joins a trip from a portable [RemoteTripSnapshot] (QR payload / link / cloud / LAN).
  Future<TripWithDetails> joinFromSnapshot(
    RemoteTripSnapshot snapshot, {
    String? joiningTravelerName,
    String? joiningTravelerUpi,
  }) async {
    await _ensureRoomsLoaded();

    final tripId = snapshot.trip.tripId;

    await _upsertJoinedTrip(snapshot);

    if (joiningTravelerName != null && joiningTravelerName.trim().isNotEmpty) {
      await ensureJoiningTraveler(
        tripId: tripId,
        name: joiningTravelerName.trim(),
        upiVpa: joiningTravelerUpi?.trim(),
        queueForSync: true,
      );
    }

    if (_remoteSync is HybridRemoteSyncRepository) {
      await _remoteSync.cacheSnapshot(snapshot);
    }

    final existingRoom = _rooms[tripId];
    final room = TripSyncRoom(
      tripId: tripId,
      inviteCode: snapshot.inviteCode,
      createdAt: existingRoom?.createdAt ?? DateTime.now().toUtc(),
      lastSyncedAt: DateTime.now().toUtc(),
      status: SyncStatus.synced,
      pendingChangesCount: _syncQueue.countForTrip(tripId),
      lanHost: existingRoom?.lanHost,
      wifiServerEnabled: existingRoom?.wifiServerEnabled ?? false,
    );
    _updateRoom(room);

    // Immediately push joining traveler info and pull any omitted remote expenses.
    if (hasLiveTransport(tripId) && _remoteSync.isOnline) {
      unawaited(syncTrip(tripId));
    }

    return _loadJoinedTripDetails(snapshot);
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
    final tripExists = await (_db.select(_db.trips)
          ..where((t) => t.id.equals(tripId)))
        .getSingleOrNull();
    if (tripExists == null) return;

    final cleanName = name.trim();
    if (cleanName.isEmpty) return;

    final existingTravelers = await (_db.select(_db.travelers)
          ..where((t) => t.tripId.equals(tripId)))
        .get();

    final nameLower = cleanName.toLowerCase();
    final firstNameLower = nameLower.split(' ').first;
    final cleanUpi = upiVpa?.trim();

    String? matchedId;
    String? matchedName;
    String? matchedUpi;
    String? matchedPhone;
    for (final t in existingTravelers) {
      final tLower = t.name.trim().toLowerCase();
      if (tLower == nameLower ||
          tLower == firstNameLower ||
          nameLower.startsWith(tLower)) {
        matchedId = t.id;
        matchedName = t.name;
        matchedUpi = t.upiVpa;
        matchedPhone = t.phone;
        break;
      }
    }

    if (matchedId != null) {
      if ((matchedUpi == null || matchedUpi.isEmpty) &&
          cleanUpi != null &&
          cleanUpi.isNotEmpty) {
        await (_db.update(_db.travelers)
              ..where((t) => t.id.equals(matchedId!)))
            .write(TravelersCompanion(upiVpa: Value(cleanUpi)));
        if (queueForSync) {
          recordLocalTravelerChange(
            tripId: tripId,
            travelerId: matchedId,
            operation: SyncOperationType.update,
            data: {
              'name': ?matchedName,
              'upiVpa': cleanUpi,
              'phone': ?matchedPhone,
            },
          );
        }
      }
      return;
    }

    final newId = _uuid.v4();
    await _db.into(_db.travelers).insert(
          TravelersCompanion.insert(
            id: newId,
            tripId: tripId,
            name: cleanName,
            upiVpa: Value(
              cleanUpi != null && cleanUpi.isNotEmpty ? cleanUpi : null,
            ),
          ),
        );

    if (queueForSync) {
      recordLocalTravelerChange(
        tripId: tripId,
        travelerId: newId,
        operation: SyncOperationType.create,
        data: {
          'name': cleanName,
          if (cleanUpi != null && cleanUpi.isNotEmpty) 'upiVpa': cleanUpi,
        },
      );
    }
  }

  Future<void> _upsertJoinedTrip(RemoteTripSnapshot snapshot) async {
    final tripData = snapshot.trip.data;
    final tripId = snapshot.trip.tripId;

    final existing = await (_db.select(_db.trips)
          ..where((t) => t.id.equals(tripId)))
        .getSingleOrNull();

    await _db.transaction(() async {
      if (existing == null) {
        final startStr = tripData['startDate'] as String?;
        final endStr = tripData['endDate'] as String?;
        await _db.into(_db.trips).insert(
              TripsCompanion(
                id: Value(tripId),
                name: Value(tripData['name'] as String),
                totalBudgetPaise: Value(tripData['totalBudgetPaise'] as int),
                days: Value(tripData['days'] as int),
                currency: Value(tripData['currency'] as String? ?? 'INR'),
                createdAt: Value(
                  DateTime.parse(tripData['createdAt'] as String),
                ),
                destination: Value(tripData['destination'] as String?),
                status: Value(tripData['status'] as String? ?? 'active'),
                startDate: Value(
                  startStr != null ? DateTime.tryParse(startStr) : null,
                ),
                endDate: Value(
                  endStr != null ? DateTime.tryParse(endStr) : null,
                ),
              ),
            );

        final rawAlloc = tripData['categoryAllocations'] as Map?;
        if (rawAlloc != null) {
          for (final entry in rawAlloc.entries) {
            await _db.into(_db.categoryAllocations).insertOnConflictUpdate(
                  CategoryAllocationsCompanion(
                    tripId: Value(tripId),
                    category: Value(entry.key.toString()),
                    percent: Value(entry.value as int),
                  ),
                );
          }
        }
      }

      for (final t in snapshot.travelers) {
        await _upsertTravelerFromRecord(tripId, t);
      }

      for (final expRecord in snapshot.expenses) {
        await _insertMissingExpenseFromRecord(tripId, expRecord);
      }
    });
  }

  Future<bool> _upsertTravelerFromRecord(
    String tripId,
    SyncEntityRecord record,
  ) async {
    if (record.isDeleted) return false;
    final name = (record.data['name'] as String?)?.trim();
    if (name == null || name.isEmpty) return false;
    final upiVpa = record.data['upiVpa'] as String?;
    final phone = record.data['phone'] as String?;

    final existing = await (_db.select(_db.travelers)
          ..where((row) => row.id.equals(record.entityId)))
        .getSingleOrNull();
    if (existing == null) {
      await _db.into(_db.travelers).insert(
            TravelersCompanion(
              id: Value(record.entityId),
              tripId: Value(tripId),
              name: Value(name),
              upiVpa: Value(upiVpa),
              phone: Value(phone),
            ),
          );
      return true;
    }

    final needsUpi =
        (existing.upiVpa == null || existing.upiVpa!.isEmpty) &&
            upiVpa != null &&
            upiVpa.isNotEmpty;
    final needsPhone =
        (existing.phone == null || existing.phone!.isEmpty) &&
            phone != null &&
            phone.isNotEmpty;
    if (needsUpi || needsPhone || existing.name != name) {
      await (_db.update(_db.travelers)
            ..where((row) => row.id.equals(record.entityId)))
          .write(
        TravelersCompanion(
          name: Value(name),
          upiVpa: needsUpi ? Value(upiVpa) : const Value.absent(),
          phone: needsPhone ? Value(phone) : const Value.absent(),
        ),
      );
      return true;
    }
    return false;
  }

  Future<bool> _insertMissingExpenseFromRecord(
    String tripId,
    SyncEntityRecord expRecord,
  ) async {
    final existingExp = await (_db.select(_db.expenses)
          ..where((row) => row.id.equals(expRecord.entityId)))
        .getSingleOrNull();
    if (existingExp != null) return false;

    final expData = expRecord.data;
    await _db.into(_db.expenses).insert(
          ExpensesCompanion(
            id: Value(expRecord.entityId),
            tripId: Value(tripId),
            description: Value(expData['description'] as String),
            amountPaise: Value(expData['amountPaise'] as int),
            category: Value(expData['category'] as String),
            paidBy: Value(expData['paidBy'] as String),
            source: Value(expData['source'] as String? ?? 'manual'),
            confirmed: Value(expData['confirmed'] as bool? ?? true),
            upiTxnId: Value(expData['upiTxnId'] as String?),
            notes: Value(expData['notes'] as String?),
            tagsJson: Value(
              DriftExpenseRepository.encodeTags(
                (expData['tags'] as List? ?? const [])
                    .map((e) => e.toString()),
              ),
            ),
            originalCurrency: Value(expData['originalCurrency'] as String?),
            originalAmountPaise: Value(expData['originalAmountPaise'] as int?),
            exchangeRate: Value(
              (expData['exchangeRate'] as num?)?.toDouble(),
            ),
            createdAt: Value(
              DateTime.parse(expData['createdAt'] as String),
            ),
          ),
        );

    final rawSplits = expData['splits'] as List? ?? [];
    for (final s in rawSplits) {
      final splitMap = Map<String, dynamic>.from(s as Map);
      await _db.into(_db.expenseSplits).insertOnConflictUpdate(
            ExpenseSplitsCompanion(
              expenseId: Value(expRecord.entityId),
              travelerId: Value(splitMap['travelerId'] as String),
              sharePaise: Value(splitMap['sharePaise'] as int),
            ),
          );
    }
    _lastSyncedSnapshotTimes[expRecord.entityId] = expRecord.updatedAt;
    return true;
  }

  Future<TripWithDetails> _loadJoinedTripDetails(
    RemoteTripSnapshot snapshot,
  ) async {
    final tripId = snapshot.trip.tripId;
    final tripRow = await (_db.select(_db.trips)
          ..where((t) => t.id.equals(tripId)))
        .getSingleOrNull();
    if (tripRow != null) {
      final travs = await (_db.select(_db.travelers)
            ..where((t) => t.tripId.equals(tripId)))
          .get();
      final allocs = await (_db.select(_db.categoryAllocations)
            ..where((c) => c.tripId.equals(tripId)))
          .get();
      final exps = await (_db.select(_db.expenses)
            ..where((e) => e.tripId.equals(tripId)))
          .get();
      final spent = exps
          .where((e) => e.confirmed && e.source != 'settlement')
          .fold<int>(0, (s, e) => s + e.amountPaise);
      return TripWithDetails(
        id: tripRow.id,
        name: tripRow.name,
        totalBudgetPaise: tripRow.totalBudgetPaise,
        days: tripRow.days,
        currency: tripRow.currency,
        createdAt: tripRow.createdAt,
        destination: tripRow.destination,
        status: tripRow.status,
        startDate: tripRow.startDate,
        endDate: tripRow.endDate,
        travelers: travs
            .map(
              (t) => Traveler(
                id: t.id,
                tripId: t.tripId,
                name: t.name,
                upiVpa: t.upiVpa,
                avatarPath: t.avatarPath,
                phone: t.phone,
              ),
            )
            .toList(),
        categoryAllocations: {for (final a in allocs) a.category: a.percent},
        totalSpentPaise: spent,
      );
    }

    final tripData = snapshot.trip.data;
    final travelers = snapshot.travelers
        .map(
          (t) => Traveler(
            id: t.entityId,
            tripId: tripId,
            name: t.data['name'] as String,
            upiVpa: t.data['upiVpa'] as String?,
          ),
        )
        .toList();

    final allocations = <String, int>{};
    final rawAlloc = tripData['categoryAllocations'] as Map?;
    if (rawAlloc != null) {
      for (final entry in rawAlloc.entries) {
        allocations[entry.key.toString()] = entry.value as int;
      }
    }

    int totalSpent = 0;
    for (final exp in snapshot.expenses) {
      totalSpent += exp.data['amountPaise'] as int? ?? 0;
    }

    return TripWithDetails(
      id: tripId,
      name: tripData['name'] as String,
      totalBudgetPaise: tripData['totalBudgetPaise'] as int,
      days: tripData['days'] as int,
      currency: tripData['currency'] as String? ?? 'INR',
      createdAt: DateTime.parse(tripData['createdAt'] as String),
      travelers: travelers,
      categoryAllocations: allocations,
      totalSpentPaise: totalSpent,
    );
  }

  /// Applies incoming push items received over same-Wi-Fi/Hotspot directly into
  /// the Host device's SQLite database and cached room snapshot.
  Future<SyncReport> receiveLanPush(
    String tripId,
    List<SyncQueueItem> items,
  ) async {
    await _ensureRoomsLoaded();
    int merged = 0;
    int conflicts = 0;

    final records = items
        .map(
          (item) => SyncEntityRecord(
            entityId: item.entityId,
            entityType: item.entityType,
            tripId: tripId,
            version: item.version,
            updatedAt: item.updatedAt,
            isDeleted: item.operation == SyncOperationType.delete,
            data: item.payload,
          ),
        )
        .toList();

    final result = await _applyRemoteChangesToLocalDb(
      tripId: tripId,
      remoteChanges: records,
      deletedIds: const {},
    );
    merged += result.$1;
    conflicts += result.$2;

    final snap = await buildTripSnapshot(
      tripId,
      inviteCode: _rooms[tripId]?.inviteCode,
    );
    if (_remoteSync is HybridRemoteSyncRepository) {
      await _remoteSync.cacheSnapshot(snap);
    }
    onLiveSnapshotUpdated?.call(snap);

    final room = _rooms[tripId];
    if (room != null) {
      _updateRoom(
        room.copyWith(
          status: SyncStatus.synced,
          lastSyncedAt: DateTime.now().toUtc(),
          pendingChangesCount: _syncQueue.countForTrip(tripId),
        ),
      );
    }

    return SyncReport(
      success: true,
      message: 'Merged $merged live Wi-Fi update(s)',
      itemsPushed: merged,
      conflictsResolved: conflicts,
      timestamp: DateTime.now().toUtc(),
    );
  }

  /// Performs a coalesced bidirectional sync cycle for [tripId]:
  /// 1. Push pending local queue items (expenses, travelers, trip updates).
  /// 2. Pull remote changes and merge deterministically without clock-skew drops.
  /// 3. Backfill-push any unsynced local expenses/travelers absent from remote.
  Future<SyncReport> syncTrip(String tripId) {
    final existing = _inFlightSyncs[tripId];
    if (existing != null) return existing;

    final future = _performSyncTrip(tripId);
    _inFlightSyncs[tripId] = future;
    return future.whenComplete(() {
      if (identical(_inFlightSyncs[tripId], future)) {
        _inFlightSyncs.remove(tripId);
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
    final room = _rooms[tripId];
    if (room == null) {
      return SyncReport(
        success: false,
        message: 'Trip $tripId is not linked to a cloud room',
        timestamp: DateTime.now().toUtc(),
      );
    }

    if (!_remoteSync.isOnline) {
      _updateRoom(room.copyWith(
        status: SyncStatus.offline,
        pendingChangesCount: _syncQueue.countForTrip(tripId),
      ));
      return SyncReport.offline();
    }

    _updateRoom(room.copyWith(status: SyncStatus.syncing));

    try {
      // 1. Push pending local queue changes
      final pendingItems = _syncQueue.getItemsForTrip(tripId);
      int pushedCount = 0;
      int pushConflicts = 0;

      if (pendingItems.isNotEmpty) {
        final pushReport = await _remoteSync.pushChanges(
          inviteCode: room.inviteCode,
          queueItems: pendingItems,
        );
        if (!pushReport.success) {
          _updateRoom(room.copyWith(
            status: SyncStatus.error,
            pendingChangesCount: _syncQueue.countForTrip(tripId),
          ));
          return pushReport;
        }
        pushedCount = pushReport.itemsPushed;
        pushConflicts = pushReport.conflictsResolved;
        _syncQueue.removeItems(pendingItems.map((i) => i.id).toList());
        await _persistQueue();
      }

      // Keep local cache seeded when offline-only
      final liveTransport = hasLiveTransport(tripId);
      if (!liveTransport && _remoteSync is HybridRemoteSyncRepository) {
        final localSnap = await buildTripSnapshot(
          tripId,
          inviteCode: room.inviteCode,
        );
        await _remoteSync.cacheSnapshot(localSnap);
      }

      // 2. Pull remote changes (pull full room when using REST/LAN so clock
      // drift between phones never skips newly added expenses).
      final remoteChanges = await _remoteSync.pullChanges(
        inviteCode: room.inviteCode,
        since: _remoteSync is HybridRemoteSyncRepository && liveTransport
            ? null
            : room.lastSyncedAt,
      );

      final pendingDeletes = _syncQueue
          .getItemsForTrip(tripId)
          .where((i) => i.operation == SyncOperationType.delete)
          .map((i) => i.entityId)
          .toSet();

      final applyRes = await _applyRemoteChangesToLocalDb(
        tripId: tripId,
        remoteChanges: remoteChanges,
        deletedIds: pendingDeletes,
      );
      final pulledCount = applyRes.$1;
      final pullConflicts = applyRes.$2;

      // 3. Reconcile any local expenses/travelers missing on remote (e.g., created
      // before enabling cloud/Wi-Fi sync).
      if (liveTransport && _remoteSync is HybridRemoteSyncRepository) {
        final remoteExpenseIds = remoteChanges
            .where((c) => c.entityType == SyncEntityType.expense)
            .map((c) => c.entityId)
            .toSet();
        final remoteTravelerIds = remoteChanges
            .where((c) => c.entityType == SyncEntityType.traveler)
            .map((c) => c.entityId)
            .toSet();

        final localSnap = await buildTripSnapshot(
          tripId,
          inviteCode: room.inviteCode,
        );
        final missingQueue = <SyncQueueItem>[];
        final nowUtc = DateTime.now().toUtc();

        for (final t in localSnap.travelers) {
          if (!remoteTravelerIds.contains(t.entityId)) {
            missingQueue.add(
              SyncQueueItem(
                id: 'backfill_${t.entityId}_${nowUtc.millisecondsSinceEpoch}',
                tripId: tripId,
                entityType: SyncEntityType.traveler,
                entityId: t.entityId,
                operation: SyncOperationType.create,
                version: 1,
                updatedAt: nowUtc,
                payload: t.data,
                createdAt: nowUtc,
              ),
            );
          }
        }
        for (final e in localSnap.expenses) {
          if (!remoteExpenseIds.contains(e.entityId) &&
              !pendingDeletes.contains(e.entityId)) {
            missingQueue.add(
              SyncQueueItem(
                id: 'backfill_${e.entityId}_${nowUtc.millisecondsSinceEpoch}',
                tripId: tripId,
                entityType: SyncEntityType.expense,
                entityId: e.entityId,
                operation: SyncOperationType.create,
                version: 1,
                updatedAt: nowUtc,
                payload: e.data,
                createdAt: nowUtc,
              ),
            );
          }
        }
        if (missingQueue.isNotEmpty) {
          final extraPush = await _remoteSync.pushChanges(
            inviteCode: room.inviteCode,
            queueItems: missingQueue,
          );
          if (extraPush.success) {
            pushedCount += extraPush.itemsPushed;
          }
        }
      }

      final updatedSnap = await buildTripSnapshot(
        tripId,
        inviteCode: room.inviteCode,
      );
      onLiveSnapshotUpdated?.call(updatedSnap);

      final updatedRoom = room.copyWith(
        status: SyncStatus.synced,
        lastSyncedAt: DateTime.now().toUtc(),
        pendingChangesCount: _syncQueue.countForTrip(tripId),
      );
      _updateRoom(updatedRoom);

      return SyncReport(
        success: true,
        message: liveTransport
            ? 'Sync completed: $pushedCount pushed, $pulledCount pulled'
            : 'Offline backup updated ($pushedCount local changes)',
        itemsPushed: pushedCount,
        itemsPulled: pulledCount,
        conflictsResolved: pushConflicts + pullConflicts,
        timestamp: DateTime.now().toUtc(),
      );
    } catch (e) {
      _updateRoom(room.copyWith(status: SyncStatus.error));
      return SyncReport(
        success: false,
        message: 'Sync failed: $e',
        timestamp: DateTime.now().toUtc(),
      );
    }
  }

  Future<(int pulledCount, int pullConflicts)> _applyRemoteChangesToLocalDb({
    required String tripId,
    required List<SyncEntityRecord> remoteChanges,
    required Set<String> deletedIds,
  }) async {
    int pulledCount = 0;
    int pullConflicts = 0;

    // Apply travelers before expenses so FK/display references exist locally.
    final sorted = List<SyncEntityRecord>.from(remoteChanges)
      ..sort((a, b) {
        int rank(SyncEntityType t) => switch (t) {
              SyncEntityType.trip => 0,
              SyncEntityType.traveler => 1,
              SyncEntityType.categoryAllocation => 2,
              SyncEntityType.expense => 3,
            };
        return rank(a.entityType).compareTo(rank(b.entityType));
      });

    for (final change in sorted) {
      if (change.entityType == SyncEntityType.traveler) {
        if (await _upsertTravelerFromRecord(tripId, change)) {
          pulledCount++;
        }
      } else if (change.entityType == SyncEntityType.expense) {
        if (deletedIds.contains(change.entityId)) continue;

        if (change.isDeleted) {
          final existing = await (_db.select(_db.expenses)
                ..where((e) => e.id.equals(change.entityId)))
              .getSingleOrNull();
          if (existing != null) {
            await (_db.delete(_db.expenses)
                  ..where((e) => e.id.equals(change.entityId)))
                .go();
            pulledCount++;
          }
        } else {
          final existing = await (_db.select(_db.expenses)
                ..where((e) => e.id.equals(change.entityId)))
              .getSingleOrNull();

          final expData = change.data;
          if (existing == null) {
            await _insertMissingExpenseFromRecord(tripId, change);
            pulledCount++;
          } else {
            final localUpdated =
                _lastSyncedSnapshotTimes[existing.id] ?? existing.createdAt.toUtc();
            final localRecord = SyncEntityRecord(
              entityId: existing.id,
              entityType: SyncEntityType.expense,
              tripId: tripId,
              version: 1,
              updatedAt: localUpdated,
              data: {
                'description': existing.description,
                'amountPaise': existing.amountPaise,
                'category': existing.category,
                'paidBy': existing.paidBy,
                'notes': existing.notes,
              },
            );

            // Avoid spurious re-writes on polling when key fields match and
            // remote timestamp is not newer.
            final isIdenticalCore =
                existing.description == (expData['description'] as String) &&
                    existing.amountPaise == (expData['amountPaise'] as int) &&
                    existing.category == (expData['category'] as String) &&
                    existing.paidBy == (expData['paidBy'] as String) &&
                    existing.notes == (expData['notes'] as String?);
            if (isIdenticalCore) continue;

            final winner = _resolver.resolveWinner(
              local: localRecord,
              remote: change,
            );

            if (winner == ConflictWinner.remote) {
              await (_db.update(_db.expenses)
                    ..where((e) => e.id.equals(change.entityId)))
                  .write(
                ExpensesCompanion(
                  description: Value(expData['description'] as String),
                  amountPaise: Value(expData['amountPaise'] as int),
                  category: Value(expData['category'] as String),
                  paidBy: Value(expData['paidBy'] as String),
                  notes: Value(expData['notes'] as String?),
                  tagsJson: expData['tags'] is List
                      ? Value(
                          DriftExpenseRepository.encodeTags(
                            (expData['tags'] as List)
                                .map((e) => e.toString()),
                          ),
                        )
                      : const Value.absent(),
                  originalCurrency:
                      Value(expData['originalCurrency'] as String?),
                  originalAmountPaise:
                      Value(expData['originalAmountPaise'] as int?),
                  exchangeRate: Value(
                    (expData['exchangeRate'] as num?)?.toDouble(),
                  ),
                ),
              );

              await (_db.delete(_db.expenseSplits)
                    ..where((s) => s.expenseId.equals(change.entityId)))
                  .go();

              final rawSplits = expData['splits'] as List? ?? [];
              for (final s in rawSplits) {
                final splitMap = Map<String, dynamic>.from(s as Map);
                await _db.into(_db.expenseSplits).insertOnConflictUpdate(
                      ExpenseSplitsCompanion(
                        expenseId: Value(change.entityId),
                        travelerId: Value(splitMap['travelerId'] as String),
                        sharePaise: Value(splitMap['sharePaise'] as int),
                      ),
                    );
              }
              _lastSyncedSnapshotTimes[change.entityId] = change.updatedAt;
              pulledCount++;
            } else {
              pullConflicts++;
            }
          }
        }
      } else if (change.entityType == SyncEntityType.trip) {
        final tripData = change.data;
        final existingTrip = await (_db.select(_db.trips)
              ..where((t) => t.id.equals(tripId)))
            .getSingleOrNull();
        if (existingTrip != null &&
            (existingTrip.name != (tripData['name'] as String) ||
                existingTrip.totalBudgetPaise !=
                    (tripData['totalBudgetPaise'] as int) ||
                existingTrip.days != (tripData['days'] as int))) {
          await (_db.update(_db.trips)..where((t) => t.id.equals(tripId)))
              .write(
            TripsCompanion(
              name: Value(tripData['name'] as String),
              totalBudgetPaise: Value(tripData['totalBudgetPaise'] as int),
              days: Value(tripData['days'] as int),
            ),
          );
          pulledCount++;
        }
      }
    }

    if (pulledCount > 0) {
      _db.notifyUpdates({
        TableUpdate.onTable(_db.trips, kind: UpdateKind.update),
        TableUpdate.onTable(_db.expenses, kind: UpdateKind.update),
      });
    }

    return (pulledCount, pullConflicts);
  }

  /// Called automatically by expense repositories after SQLite commits. Only
  /// queues & triggers background sync when [tripId] is linked to a sync room.
  Future<void> onLocalExpenseRepositoryChange({
    required String tripId,
    required String expenseId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) async {
    await _ensureRoomsLoaded();
    final room = _rooms[tripId];
    if (room == null) return;

    recordLocalExpenseChange(
      tripId: tripId,
      expenseId: expenseId,
      operation: operation,
      data: data,
    );

    // Refresh Host Wi-Fi share cache immediately when available.
    if (_remoteSync is HybridRemoteSyncRepository) {
      final snap = await buildTripSnapshot(tripId, inviteCode: room.inviteCode);
      await _remoteSync.cacheSnapshot(snap);
      onLiveSnapshotUpdated?.call(snap);
    }

    if (hasLiveTransport(tripId) && _remoteSync.isOnline) {
      scheduleAutoSync(tripId);
    }
  }

  /// Enqueues an expense add/edit/delete mutation and saves queue cleanly.
  void recordLocalExpenseChange({
    required String tripId,
    required String expenseId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) {
    final nowUtc = DateTime.now().toUtc();
    _lastSyncedSnapshotTimes[expenseId] = nowUtc;
    _syncQueue.enqueue(
      SyncQueueItem(
        id: '${expenseId}_${nowUtc.microsecondsSinceEpoch}',
        tripId: tripId,
        entityType: SyncEntityType.expense,
        entityId: expenseId,
        operation: operation,
        version: 1,
        updatedAt: nowUtc,
        payload: data,
        createdAt: nowUtc,
      ),
    );
    unawaited(_persistQueue());

    final room = _rooms[tripId];
    if (room != null) {
      _updateRoom(room.copyWith(
        pendingChangesCount: _syncQueue.countForTrip(tripId),
      ));
    }
  }

  /// Enqueues a traveler add/update mutation and saves queue cleanly.
  void recordLocalTravelerChange({
    required String tripId,
    required String travelerId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) {
    final nowUtc = DateTime.now().toUtc();
    _syncQueue.enqueue(
      SyncQueueItem(
        id: '${travelerId}_${nowUtc.microsecondsSinceEpoch}',
        tripId: tripId,
        entityType: SyncEntityType.traveler,
        entityId: travelerId,
        operation: operation,
        version: 1,
        updatedAt: nowUtc,
        payload: data,
        createdAt: nowUtc,
      ),
    );
    unawaited(_persistQueue());

    final room = _rooms[tripId];
    if (room != null) {
      _updateRoom(room.copyWith(
        pendingChangesCount: _syncQueue.countForTrip(tripId),
      ));
    }
  }
}
