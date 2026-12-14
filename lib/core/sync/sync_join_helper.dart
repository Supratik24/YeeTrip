import 'dart:async';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/local/app_database.dart' hide Traveler;
import '../../features/trips/domain/trip_model.dart';
import 'conflict_resolver.dart';
import 'remote_sync_repository.dart';
import 'rest_remote_sync_repository.dart';
import 'sync_conflict_applier.dart';
import 'sync_models.dart';
import 'sync_queue.dart';
import 'sync_trip_loader.dart';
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

/// Handles room sharing, code/snapshot joining, joining-traveler registration,
/// and incoming LAN push merges for [SyncEngine].
abstract final class SyncJoinHelper {
  static Future<TripSyncRoom> shareTrip({
    required String tripId,
    required RemoteSyncRepository remoteSync,
    required TripSyncRoom? existingRoom,
    required Future<RemoteTripSnapshot> Function(
      String tripId, {
      String? inviteCode,
    })
    buildTripSnapshot,
    required void Function(TripSyncRoom room) updateRoom,
    required Future<SyncReport> Function(String tripId) syncTrip,
  }) async {
    final snapshot = await buildTripSnapshot(
      tripId,
      inviteCode: existingRoom?.inviteCode,
    );

    if (existingRoom != null) {
      if (remoteSync is HybridRemoteSyncRepository) {
        final fullSnap = RemoteTripSnapshot(
          inviteCode: existingRoom.inviteCode,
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
        await remoteSync.cacheSnapshot(fullSnap);
        if (remoteSync.hasCloudBackend && remoteSync.isOnline) {
          await remoteSync.createSyncRoom(
            tripId: tripId,
            tripName: snapshot.trip.data['name'] as String,
            initialTripRecord: snapshot.trip,
            initialTravelers: snapshot.travelers,
            initialExpenses: snapshot.expenses,
            initialItineraryItems: snapshot.itineraryItems,
            initialPlaces: snapshot.places,
            initialComments: snapshot.comments,
            initialRecurringRules: snapshot.recurringRules,
            initialChecklistItems: snapshot.checklistItems,
            initialBookings: snapshot.bookings,
          );
          updateRoom(existingRoom);
          unawaited(syncTrip(tripId));
          return existingRoom;
        }
      }
      updateRoom(existingRoom);
      return existingRoom;
    }

    final inviteCode = await remoteSync.createSyncRoom(
      tripId: tripId,
      tripName: snapshot.trip.data['name'] as String,
      initialTripRecord: snapshot.trip,
      initialTravelers: snapshot.travelers,
      initialExpenses: snapshot.expenses,
      initialItineraryItems: snapshot.itineraryItems,
      initialPlaces: snapshot.places,
      initialComments: snapshot.comments,
      initialRecurringRules: snapshot.recurringRules,
      initialChecklistItems: snapshot.checklistItems,
      initialBookings: snapshot.bookings,
    );

    final room = TripSyncRoom(
      tripId: tripId,
      inviteCode: inviteCode,
      createdAt: DateTime.now().toUtc(),
      lastSyncedAt: DateTime.now().toUtc(),
      status: SyncStatus.synced,
    );

    updateRoom(room);
    return room;
  }

  static Future<TripWithDetails> joinTripByCode({
    required String inviteCode,
    required RemoteSyncRepository remoteSync,
    required Future<TripWithDetails> Function(RemoteTripSnapshot snapshot)
    joinFromSnapshot,
    required Future<void> Function(String tripId, String? lanHost)
    attachLanHost,
  }) async {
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
        remoteSync is HybridRemoteSyncRepository) {
      remoteSync.registerLanPeer(lookupCode, parsed!.lanHost);
    }

    final snapshot = await remoteSync.fetchTripByInviteCode(lookupCode);
    if (snapshot == null) {
      final hasCloud =
          remoteSync is HybridRemoteSyncRepository &&
          (await remoteSync.getConfig()).isConfigured;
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

  static Future<TripWithDetails> joinFromSnapshot({
    required AppDatabase db,
    required RemoteSyncRepository remoteSync,
    required SyncQueue syncQueue,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
    required RemoteTripSnapshot snapshot,
    required TripSyncRoom? existingRoom,
    required void Function(TripSyncRoom room) updateRoom,
    required bool Function(String tripId) hasLiveTransport,
    required Future<SyncReport> Function(String tripId) syncTrip,
    required Future<void> Function({
      required String tripId,
      required String name,
      String? upiVpa,
      bool queueForSync,
    })
    ensureJoiningTraveler,
    String? joiningTravelerName,
    String? joiningTravelerUpi,
  }) async {
    final tripId = snapshot.trip.tripId;

    await SyncTripLoader.upsertJoinedTrip(
      db: db,
      snapshot: snapshot,
      lastSyncedSnapshotTimes: lastSyncedSnapshotTimes,
    );

    if (joiningTravelerName != null && joiningTravelerName.trim().isNotEmpty) {
      await ensureJoiningTraveler(
        tripId: tripId,
        name: joiningTravelerName.trim(),
        upiVpa: joiningTravelerUpi?.trim(),
        queueForSync: true,
      );
    }

    if (remoteSync is HybridRemoteSyncRepository) {
      await remoteSync.cacheSnapshot(snapshot);
    }

    final room = TripSyncRoom(
      tripId: tripId,
      inviteCode: snapshot.inviteCode,
      createdAt: existingRoom?.createdAt ?? DateTime.now().toUtc(),
      lastSyncedAt: DateTime.now().toUtc(),
      status: SyncStatus.synced,
      pendingChangesCount: syncQueue.countForTrip(tripId),
      lanHost: existingRoom?.lanHost,
      wifiServerEnabled: existingRoom?.wifiServerEnabled ?? false,
    );
    updateRoom(room);

    // Immediately push joining traveler info and pull any omitted remote expenses.
    if (hasLiveTransport(tripId) && remoteSync.isOnline) {
      unawaited(syncTrip(tripId));
    }

    return SyncTripLoader.loadJoinedTripDetails(db: db, snapshot: snapshot);
  }

  static Future<void> ensureJoiningTraveler({
    required AppDatabase db,
    required Uuid uuid,
    required String tripId,
    required String name,
    required String? upiVpa,
    required bool queueForSync,
    required void Function({
      required String tripId,
      required String travelerId,
      required SyncOperationType operation,
      required Map<String, dynamic> data,
    })
    recordLocalTravelerChange,
  }) async {
    final tripExists = await (db.select(
      db.trips,
    )..where((t) => t.id.equals(tripId))).getSingleOrNull();
    if (tripExists == null) return;

    final cleanName = name.trim();
    if (cleanName.isEmpty) return;

    final existingTravelers = await (db.select(
      db.travelers,
    )..where((t) => t.tripId.equals(tripId))).get();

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
        await (db.update(db.travelers)..where((t) => t.id.equals(matchedId!)))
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

    final newId = uuid.v4();
    await db
        .into(db.travelers)
        .insert(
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

  static Future<SyncReport> receiveLanPush({
    required AppDatabase db,
    required ConflictResolver resolver,
    required RemoteSyncRepository remoteSync,
    required SyncQueue syncQueue,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
    required String tripId,
    required List<SyncQueueItem> items,
    required TripSyncRoom? room,
    required void Function(TripSyncRoom room) updateRoom,
    required Future<RemoteTripSnapshot> Function(
      String tripId, {
      String? inviteCode,
    })
    buildTripSnapshot,
    required void Function(RemoteTripSnapshot snapshot)? onLiveSnapshotUpdated,
  }) async {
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

    final result = await SyncConflictApplier.applyRemoteChangesToLocalDb(
      db: db,
      resolver: resolver,
      lastSyncedSnapshotTimes: lastSyncedSnapshotTimes,
      tripId: tripId,
      remoteChanges: records,
      deletedIds: const {},
    );

    final snap = await buildTripSnapshot(tripId, inviteCode: room?.inviteCode);
    if (remoteSync is HybridRemoteSyncRepository) {
      await remoteSync.cacheSnapshot(snap);
    }
    onLiveSnapshotUpdated?.call(snap);

    if (room != null) {
      updateRoom(
        room.copyWith(
          status: SyncStatus.synced,
          lastSyncedAt: DateTime.now().toUtc(),
          pendingChangesCount: syncQueue.countForTrip(tripId),
        ),
      );
    }

    return SyncReport(
      success: true,
      message: 'Merged ${result.$1} live Wi-Fi update(s)',
      itemsPushed: result.$1,
      conflictsResolved: result.$2,
      timestamp: DateTime.now().toUtc(),
    );
  }
}
