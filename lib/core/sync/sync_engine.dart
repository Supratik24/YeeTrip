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
      : 'Trip with invite code "$inviteCode" was not found locally. Ask your friend to share the QR code or full Invite Link (or connect the same Cloud Server URL in Cloud Sync).';
}

/// Orchestrates local SQLite persistence, offline queueing, remote syncing,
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
  bool _roomsLoaded = false;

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
    }
  }

  /// Observes real-time sync room state for a trip, always yielding the latest
  /// cached or persisted state immediately on subscription.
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
    unawaited(_roomStorage.saveRoom(room));
    _getController(room.tripId).add(room);
  }

  /// Builds a complete [RemoteTripSnapshot] from the current SQLite rows for [tripId].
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

    final tripRecord = SyncEntityRecord(
      entityId: tripRow.id,
      entityType: SyncEntityType.trip,
      tripId: tripRow.id,
      version: 1,
      updatedAt: DateTime.now().toUtc(),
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
            updatedAt: DateTime.now().toUtc(),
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
        SyncEntityRecord(
          entityId: exp.id,
          entityType: SyncEntityType.expense,
          tripId: tripId,
          version: 1,
          updatedAt: exp.createdAt.toUtc(),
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
            'splits': splits
                .map((s) => {
                      'travelerId': s.travelerId,
                      'sharePaise': s.sharePaise,
                    })
                .toList(),
          },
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

  String _generateFallbackCode(String tripName) {
    final clean = tripName.replaceAll(RegExp(r'[^a-zA-Z]'), '').toUpperCase();
    final prefix =
        clean.length >= 3 ? clean.substring(0, 3) : clean.padRight(3, 'X');
    return '$prefix-101';
  }

  /// Shares a local trip to cloud, creating/refreshing a room and returning its 6-char code.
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

  /// Joins a remote trip via a 6-character invite code (or embedded invite URI)
  /// and downloads it into local SQLite.
  Future<TripWithDetails> joinTripByCode(String inviteCode) async {
    await _ensureRoomsLoaded();

    final parsed = TripInviteCodec.extract(inviteCode);
    if (parsed != null && parsed.hasEmbeddedSnapshot) {
      return joinFromSnapshot(parsed.snapshot!);
    }

    final lookupCode = parsed?.inviteCode ?? inviteCode.trim().toUpperCase();
    final snapshot = await _remoteSync.fetchTripByInviteCode(lookupCode);
    if (snapshot == null) {
      final hasCloud = _remoteSync is HybridRemoteSyncRepository &&
          (await _remoteSync.getConfig()).isConfigured;
      throw TripInviteNotFoundException(
        inviteCode: lookupCode,
        hasCloudBackend: hasCloud,
      );
    }

    return joinFromSnapshot(snapshot);
  }

  /// Joins a trip from a portable [RemoteTripSnapshot] (QR payload / link / cloud).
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
      );
    }

    if (_remoteSync is HybridRemoteSyncRepository) {
      await _remoteSync.cacheSnapshot(snapshot);
    }

    final room = TripSyncRoom(
      tripId: tripId,
      inviteCode: snapshot.inviteCode,
      createdAt: DateTime.now().toUtc(),
      lastSyncedAt: DateTime.now().toUtc(),
      status: SyncStatus.synced,
    );
    _updateRoom(room);

    return _loadJoinedTripDetails(snapshot);
  }

  /// Ensures [name] exists as a [Traveler] in the joined [tripId], adding them
  /// or backfilling their [upiVpa] if missing. Safe no-op if [tripId] is absent locally.
  Future<void> ensureJoiningTraveler({
    required String tripId,
    required String name,
    String? upiVpa,
  }) async {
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
    String? matchedUpi;
    for (final t in existingTravelers) {
      final tLower = t.name.trim().toLowerCase();
      if (tLower == nameLower ||
          tLower == firstNameLower ||
          nameLower.startsWith(tLower)) {
        matchedId = t.id;
        matchedUpi = t.upiVpa;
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
      }
      return;
    }

    await _db.into(_db.travelers).insert(
          TravelersCompanion.insert(
            id: _uuid.v4(),
            tripId: tripId,
            name: cleanName,
            upiVpa: Value(
              cleanUpi != null && cleanUpi.isNotEmpty ? cleanUpi : null,
            ),
          ),
        );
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

      // Insert missing travelers / backfill contact metadata
      for (final t in snapshot.travelers) {
        final existingTrav = await (_db.select(_db.travelers)
              ..where((row) => row.id.equals(t.entityId)))
            .getSingleOrNull();
        if (existingTrav == null) {
          await _db.into(_db.travelers).insert(
                TravelersCompanion(
                  id: Value(t.entityId),
                  tripId: Value(tripId),
                  name: Value(t.data['name'] as String),
                  upiVpa: Value(t.data['upiVpa'] as String?),
                  phone: Value(t.data['phone'] as String?),
                ),
              );
        }
      }

      // Insert missing expenses & splits
      for (final expRecord in snapshot.expenses) {
        final existingExp = await (_db.select(_db.expenses)
              ..where((row) => row.id.equals(expRecord.entityId)))
            .getSingleOrNull();
        if (existingExp != null) continue;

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
                originalAmountPaise:
                    Value(expData['originalAmountPaise'] as int?),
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
      }
    });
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

  /// Performs a full bidirectional sync cycle for a trip:
  /// 1. Push pending local changes from queue
  /// 2. Pull remote changes and merge using Last-Write-Wins
  Future<SyncReport> syncTrip(String tripId) async {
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
      // Ensure remote cache has full current trip state before pushing delta
      if (_remoteSync is HybridRemoteSyncRepository &&
          _remoteSync.hasCloudBackend) {
        final localSnap = await buildTripSnapshot(
          tripId,
          inviteCode: room.inviteCode,
        );
        await _remoteSync.cacheSnapshot(localSnap);
      }

      // 1. Push local changes
      final pendingItems = _syncQueue.getItemsForTrip(tripId);
      int pushedCount = 0;
      int pushConflicts = 0;

      if (pendingItems.isNotEmpty) {
        final pushReport = await _remoteSync.pushChanges(
          inviteCode: room.inviteCode,
          queueItems: pendingItems,
        );
        pushedCount = pushReport.itemsPushed;
        pushConflicts = pushReport.conflictsResolved;
        _syncQueue.removeItems(pendingItems.map((i) => i.id).toList());
      }

      // 2. Pull remote changes
      final remoteChanges = await _remoteSync.pullChanges(
        inviteCode: room.inviteCode,
        since: room.lastSyncedAt,
      );

      int pulledCount = 0;
      int pullConflicts = 0;

      for (final change in remoteChanges) {
        if (change.entityType == SyncEntityType.expense) {
          if (change.isDeleted) {
            await (_db.delete(_db.expenses)
                  ..where((e) => e.id.equals(change.entityId)))
                .go();
            pulledCount++;
          } else {
            final existing = await (_db.select(_db.expenses)
                  ..where((e) => e.id.equals(change.entityId)))
                .getSingleOrNull();

            final expData = change.data;
            if (existing == null) {
              await _db.into(_db.expenses).insert(
                    ExpensesCompanion(
                      id: Value(change.entityId),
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
                      originalCurrency:
                          Value(expData['originalCurrency'] as String?),
                      originalAmountPaise:
                          Value(expData['originalAmountPaise'] as int?),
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
                await _db.into(_db.expenseSplits).insert(
                      ExpenseSplitsCompanion(
                        expenseId: Value(change.entityId),
                        travelerId: Value(splitMap['travelerId'] as String),
                        sharePaise: Value(splitMap['sharePaise'] as int),
                      ),
                    );
              }
              pulledCount++;
            } else {
              final localRecord = SyncEntityRecord(
                entityId: existing.id,
                entityType: SyncEntityType.expense,
                tripId: tripId,
                version: 1,
                updatedAt: existing.createdAt.toUtc(),
                data: {'amountPaise': existing.amountPaise},
              );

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
                  await _db.into(_db.expenseSplits).insert(
                        ExpenseSplitsCompanion(
                          expenseId: Value(change.entityId),
                          travelerId: Value(splitMap['travelerId'] as String),
                          sharePaise: Value(splitMap['sharePaise'] as int),
                        ),
                      );
                }
                pulledCount++;
              } else {
                pullConflicts++;
              }
            }
          }
        } else if (change.entityType == SyncEntityType.trip) {
          final tripData = change.data;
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

      final updatedRoom = room.copyWith(
        status: SyncStatus.synced,
        lastSyncedAt: DateTime.now().toUtc(),
        pendingChangesCount: _syncQueue.countForTrip(tripId),
      );
      _updateRoom(updatedRoom);

      return SyncReport(
        success: true,
        message: 'Sync completed: $pushedCount pushed, $pulledCount pulled',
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

  // Queue helper methods called by repositories when changes occur
  void recordLocalExpenseChange({
    required String tripId,
    required String expenseId,
    required SyncOperationType operation,
    required Map<String, dynamic> data,
  }) {
    _syncQueue.enqueue(
      SyncQueueItem(
        id: '${expenseId}_${DateTime.now().millisecondsSinceEpoch}',
        tripId: tripId,
        entityType: SyncEntityType.expense,
        entityId: expenseId,
        operation: operation,
        version: 1,
        updatedAt: DateTime.now().toUtc(),
        payload: data,
        createdAt: DateTime.now().toUtc(),
      ),
    );

    final room = _rooms[tripId];
    if (room != null) {
      _updateRoom(room.copyWith(
        pendingChangesCount: _syncQueue.countForTrip(tripId),
      ));
    }
  }
}
