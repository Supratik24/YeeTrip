import 'sync_models.dart';

/// Manages offline-first operation queue for changes waiting to be synced to cloud.
class SyncQueue {
  final List<SyncQueueItem> _items = [];

  List<SyncQueueItem> get allItems => List.unmodifiable(_items);

  /// Enqueues a new sync operation, coalescing redundant mutations for the same entity.
  void enqueue(SyncQueueItem item) {
    if (item.operation == SyncOperationType.delete) {
      // If deleting something that was only created locally and never synced yet,
      // cancel all pending operations for this entity.
      final hasLocalCreate = _items.any(
        (i) =>
            i.tripId == item.tripId &&
            i.entityId == item.entityId &&
            i.entityType == item.entityType &&
            i.operation == SyncOperationType.create,
      );
      if (hasLocalCreate) {
        _items.removeWhere(
          (i) =>
              i.tripId == item.tripId &&
              i.entityId == item.entityId &&
              i.entityType == item.entityType,
        );
        return;
      }
      _items.removeWhere(
        (i) =>
            i.tripId == item.tripId &&
            i.entityId == item.entityId &&
            i.entityType == item.entityType,
      );
      _items.add(item);
      return;
    }

    // Consolidate prior create/update for the same entity while preserving `create`
    // operation semantics if the entity has never been pushed yet.
    final idx = _items.indexWhere(
      (i) =>
          i.tripId == item.tripId &&
          i.entityId == item.entityId &&
          i.entityType == item.entityType,
    );
    if (idx != -1) {
      final prev = _items[idx];
      _items[idx] = SyncQueueItem(
        id: item.id,
        tripId: item.tripId,
        entityType: item.entityType,
        entityId: item.entityId,
        operation: prev.operation == SyncOperationType.create
            ? SyncOperationType.create
            : item.operation,
        version: prev.version + 1,
        updatedAt: item.updatedAt,
        payload: item.payload,
        createdAt: prev.createdAt,
        // Keep the oldest base: it is what the room last agreed on.
        basePayload: prev.basePayload ?? item.basePayload,
      );
      return;
    }

    _items.add(item);
  }

  /// Replaces queue contents cleanly (used when hydrating persisted queue items).
  void replaceAll(List<SyncQueueItem> items) {
    _items
      ..clear()
      ..addAll(items);
  }

  /// Returns all queued operations for a specific trip, ordered by creation time.
  List<SyncQueueItem> getItemsForTrip(String tripId) {
    return _items.where((i) => i.tripId == tripId).toList();
  }

  /// Returns total count of pending operations for a trip.
  int countForTrip(String tripId) {
    return _items.where((i) => i.tripId == tripId).length;
  }

  /// Removes successfully synced items by their IDs.
  void removeItems(List<String> itemIds) {
    final idsSet = itemIds.toSet();
    _items.removeWhere((i) => idsSet.contains(i.id));
  }

  /// Clears all queue items for a trip.
  void clearTrip(String tripId) {
    _items.removeWhere((i) => i.tripId == tripId);
  }

  /// Clears the entire queue.
  void clearAll() {
    _items.clear();
  }
}
