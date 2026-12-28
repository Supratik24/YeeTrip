import '../../data/local/app_database.dart' hide Traveler;
import 'conflict_resolver.dart';
import 'remote_sync_repository.dart';
import 'rest_remote_sync_repository.dart';
import 'sync_conflict_applier.dart';
import 'sync_models.dart';
import 'sync_queue.dart';

/// Executes a bidirectional push -> pull -> backfill sync cycle for one trip.
abstract final class SyncCycleRunner {
  static Future<SyncReport> performSyncTrip({
    required AppDatabase db,
    required RemoteSyncRepository remoteSync,
    required SyncQueue syncQueue,
    required ConflictResolver resolver,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
    required String tripId,
    required TripSyncRoom? room,
    required bool Function(String tripId) hasLiveTransport,
    required void Function(TripSyncRoom room) updateRoom,
    required Future<void> Function() persistQueue,
    required Future<RemoteTripSnapshot> Function(
      String tripId, {
      String? inviteCode,
    })
    buildTripSnapshot,
    required void Function(RemoteTripSnapshot snapshot)? onLiveSnapshotUpdated,
  }) async {
    if (room == null) {
      return SyncReport(
        success: false,
        message: 'Trip $tripId is not linked to a cloud room',
        timestamp: DateTime.now().toUtc(),
      );
    }

    if (!remoteSync.isOnline) {
      updateRoom(
        room.copyWith(
          status: SyncStatus.offline,
          pendingChangesCount: syncQueue.countForTrip(tripId),
        ),
      );
      return SyncReport.offline();
    }

    updateRoom(room.copyWith(status: SyncStatus.syncing));

    try {
      // 1. Push pending local queue changes
      final pendingItems = syncQueue.getItemsForTrip(tripId);
      int pushedCount = 0;
      int pushConflicts = 0;

      if (pendingItems.isNotEmpty) {
        final pushReport = await remoteSync.pushChanges(
          inviteCode: room.inviteCode,
          queueItems: pendingItems,
        );
        if (!pushReport.success) {
          updateRoom(
            room.copyWith(
              status: SyncStatus.error,
              pendingChangesCount: syncQueue.countForTrip(tripId),
            ),
          );
          return pushReport;
        }
        pushedCount = pushReport.itemsPushed;
        pushConflicts = pushReport.conflictsResolved;
        syncQueue.removeItems(pendingItems.map((i) => i.id).toList());
        await persistQueue();
      }

      // Keep local cache seeded when offline-only
      final liveTransport = hasLiveTransport(tripId);
      if (!liveTransport && remoteSync is HybridRemoteSyncRepository) {
        final localSnap = await buildTripSnapshot(
          tripId,
          inviteCode: room.inviteCode,
        );
        await remoteSync.cacheSnapshot(localSnap);
      }

      // 2. Pull remote changes (pull full room when using REST/LAN so clock
      // drift between phones never skips newly added expenses).
      final remoteChanges = await remoteSync.pullChanges(
        inviteCode: room.inviteCode,
        since: remoteSync is HybridRemoteSyncRepository && liveTransport
            ? null
            : room.lastSyncedAt,
      );

      final pendingDeletes = syncQueue
          .getItemsForTrip(tripId)
          .where((i) => i.operation == SyncOperationType.delete)
          .map((i) => i.entityId)
          .toSet();

      final applyRes = await SyncConflictApplier.applyRemoteChangesToLocalDb(
        db: db,
        resolver: resolver,
        lastSyncedSnapshotTimes: lastSyncedSnapshotTimes,
        tripId: tripId,
        remoteChanges: remoteChanges,
        deletedIds: pendingDeletes,
      );
      final pulledCount = applyRes.$1;
      final pullConflicts = applyRes.$2;

      // 3. Reconcile any local expenses/travelers missing on remote
      if (liveTransport && remoteSync is HybridRemoteSyncRepository) {
        pushedCount += await _backfillMissingEntities(
          remoteSync: remoteSync,
          room: room,
          tripId: tripId,
          remoteChanges: remoteChanges,
          pendingDeletes: pendingDeletes,
          lastSyncedSnapshotTimes: lastSyncedSnapshotTimes,
          buildTripSnapshot: buildTripSnapshot,
        );
      }

      final updatedSnap = await buildTripSnapshot(
        tripId,
        inviteCode: room.inviteCode,
      );
      onLiveSnapshotUpdated?.call(updatedSnap);

      updateRoom(
        room.copyWith(
          status: SyncStatus.synced,
          lastSyncedAt: DateTime.now().toUtc(),
          pendingChangesCount: syncQueue.countForTrip(tripId),
        ),
      );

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
      updateRoom(room.copyWith(status: SyncStatus.error));
      return SyncReport(
        success: false,
        message: 'Sync failed: $e',
        timestamp: DateTime.now().toUtc(),
      );
    }
  }

  static Future<int> _backfillMissingEntities({
    required HybridRemoteSyncRepository remoteSync,
    required TripSyncRoom room,
    required String tripId,
    required List<SyncEntityRecord> remoteChanges,
    required Set<String> pendingDeletes,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
    required Future<RemoteTripSnapshot> Function(
      String tripId, {
      String? inviteCode,
    })
    buildTripSnapshot,
  }) async {
    final remoteIdsByType = <SyncEntityType, Set<String>>{
      for (final type in SyncEntityType.values)
        type: remoteChanges
            .where((c) => c.entityType == type)
            .map((c) => c.entityId)
            .toSet(),
    };

    final localSnap = await buildTripSnapshot(
      tripId,
      inviteCode: room.inviteCode,
    );
    final missingQueue = <SyncQueueItem>[];
    final nowUtc = DateTime.now().toUtc();
    // Over LAN P2P, host snapshots omit tombstones; skip items we previously
    // synced so host-side deletions are not resurrected back onto the host.
    final isLanOnly = !remoteSync.hasCloudBackend;

    void addMissing(SyncEntityType type, List<SyncEntityRecord> records) {
      final remoteIds = remoteIdsByType[type] ?? const <String>{};
      for (final rec in records) {
        final blockedByLanHistory =
            isLanOnly && lastSyncedSnapshotTimes.containsKey(rec.entityId);
        if (!remoteIds.contains(rec.entityId) &&
            !pendingDeletes.contains(rec.entityId) &&
            !blockedByLanHistory) {
          missingQueue.add(
            SyncQueueItem(
              id: 'backfill_${rec.entityId}_${nowUtc.microsecondsSinceEpoch}',
              tripId: tripId,
              entityType: type,
              entityId: rec.entityId,
              operation: SyncOperationType.create,
              version: 1,
              updatedAt: nowUtc,
              payload: rec.data,
              createdAt: nowUtc,
            ),
          );
        }
      }
    }

    addMissing(SyncEntityType.traveler, localSnap.travelers);
    addMissing(SyncEntityType.expense, localSnap.expenses);
    addMissing(SyncEntityType.itineraryItem, localSnap.itineraryItems);
    addMissing(SyncEntityType.tripPlace, localSnap.places);
    addMissing(SyncEntityType.expenseComment, localSnap.comments);
    addMissing(SyncEntityType.recurringRule, localSnap.recurringRules);
    addMissing(SyncEntityType.checklistItem, localSnap.checklistItems);
    addMissing(SyncEntityType.tripBooking, localSnap.bookings);

    if (missingQueue.isEmpty) return 0;

    final extraPush = await remoteSync.pushChanges(
      inviteCode: room.inviteCode,
      queueItems: missingQueue,
    );
    return extraPush.success ? extraPush.itemsPushed : 0;
  }
}
