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
    }) buildTripSnapshot,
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
    required Future<RemoteTripSnapshot> Function(
      String tripId, {
      String? inviteCode,
    }) buildTripSnapshot,
  }) async {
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
    if (missingQueue.isEmpty) return 0;

    final extraPush = await remoteSync.pushChanges(
      inviteCode: room.inviteCode,
      queueItems: missingQueue,
    );
    return extraPush.success ? extraPush.itemsPushed : 0;
  }
}
