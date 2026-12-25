import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/sync/sync_checklist_booking_helper.dart';
import '../../core/sync/sync_models.dart';
import '../../features/checklists/domain/checklist_item_model.dart';
import '../local/app_database.dart';

/// Interface for trip packing lists and pre-trip checklists.
abstract class ChecklistRepository {
  Future<List<ChecklistItemModel>> getItems(String tripId);
  Stream<List<ChecklistItemModel>> watchItems(String tripId);
  Future<String> addItem({
    required String tripId,
    required String title,
    String section = 'packing',
    String category = 'Gear',
    String? assignedTravelerId,
    bool isShared = false,
  });
  Future<int> addTemplateItems(
    String tripId,
    List<ChecklistTemplateItem> templates,
  );
  Future<void> toggleDone(String itemId, bool isDone);
  Future<void> updateItem({
    required String itemId,
    required String title,
    required String section,
    required String category,
    String? assignedTravelerId,
    bool clearAssignedTraveler = false,
    required bool isShared,
  });
  Future<void> deleteItem(String itemId);
}

/// Drift SQLite implementation of [ChecklistRepository].
class DriftChecklistRepository implements ChecklistRepository {
  final AppDatabase _db;
  final Uuid _uuid;
  final SyncEntityMutationHook? _onMutated;

  DriftChecklistRepository(
    this._db, [
    Uuid? uuid,
    this._onMutated,
  ]) : _uuid = uuid ?? const Uuid();

  ChecklistItemModel _mapRow(TripChecklistItem row) {
    return ChecklistItemModel(
      id: row.id,
      tripId: row.tripId,
      title: row.title,
      section: row.section,
      category: row.category,
      assignedTravelerId: row.assignedTravelerId,
      isShared: row.isShared,
      isDone: row.isDone,
      sortOrder: row.sortOrder,
      createdAt: row.createdAt,
    );
  }

  void _notifyTripsChanged() {
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
  }

  Future<void> _notifySync(String itemId) async {
    final hook = _onMutated;
    if (hook == null) return;
    final row = await (_db.select(_db.tripChecklistItems)
          ..where((c) => c.id.equals(itemId)))
        .getSingleOrNull();
    if (row == null) return;
    await hook(
      tripId: row.tripId,
      entityType: SyncEntityType.checklistItem,
      entityId: row.id,
      isDelete: false,
      data: SyncChecklistBookingHelper.checklistRowToMap(row),
    );
  }

  @override
  Future<List<ChecklistItemModel>> getItems(String tripId) async {
    final rows = await (_db.select(_db.tripChecklistItems)
          ..where((c) => c.tripId.equals(tripId))
          ..orderBy([
            (c) => OrderingTerm.asc(c.isDone),
            (c) => OrderingTerm.asc(c.sortOrder),
            (c) => OrderingTerm.asc(c.createdAt),
          ]))
        .get();
    return rows.map(_mapRow).toList();
  }

  @override
  Stream<List<ChecklistItemModel>> watchItems(String tripId) {
    return (_db.select(_db.tripChecklistItems)
          ..where((c) => c.tripId.equals(tripId))
          ..orderBy([
            (c) => OrderingTerm.asc(c.isDone),
            (c) => OrderingTerm.asc(c.sortOrder),
            (c) => OrderingTerm.asc(c.createdAt),
          ]))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  @override
  Future<String> addItem({
    required String tripId,
    required String title,
    String section = 'packing',
    String category = 'Gear',
    String? assignedTravelerId,
    bool isShared = false,
  }) async {
    final existing = await getItems(tripId);
    final id = _uuid.v4();
    await _db.into(_db.tripChecklistItems).insert(
          TripChecklistItemsCompanion.insert(
            id: id,
            tripId: tripId,
            title: title.trim(),
            section: Value(section),
            category: Value(category),
            assignedTravelerId: Value(assignedTravelerId),
            isShared: Value(isShared),
            sortOrder: Value(existing.length),
            createdAt: DateTime.now(),
          ),
        );
    _notifyTripsChanged();
    await _notifySync(id);
    return id;
  }

  @override
  Future<int> addTemplateItems(
    String tripId,
    List<ChecklistTemplateItem> templates,
  ) async {
    final existing = await getItems(tripId);
    final existingTitles =
        existing.map((e) => e.title.trim().toLowerCase()).toSet();
    final createdIds = <String>[];
    var order = existing.length;

    await _db.transaction(() async {
      for (final tpl in templates) {
        final normalized = tpl.title.trim().toLowerCase();
        if (existingTitles.contains(normalized)) continue;
        existingTitles.add(normalized);
        final id = _uuid.v4();
        await _db.into(_db.tripChecklistItems).insert(
              TripChecklistItemsCompanion.insert(
                id: id,
                tripId: tripId,
                title: tpl.title.trim(),
                section: Value(tpl.section),
                category: Value(tpl.category),
                isShared: Value(tpl.isShared),
                sortOrder: Value(order++),
                createdAt: DateTime.now(),
              ),
            );
        createdIds.add(id);
      }
    });

    if (createdIds.isNotEmpty) {
      _notifyTripsChanged();
      for (final id in createdIds) {
        await _notifySync(id);
      }
    }
    return createdIds.length;
  }

  @override
  Future<void> toggleDone(String itemId, bool isDone) async {
    await (_db.update(_db.tripChecklistItems)..where((c) => c.id.equals(itemId)))
        .write(TripChecklistItemsCompanion(isDone: Value(isDone)));
    _notifyTripsChanged();
    await _notifySync(itemId);
  }

  @override
  Future<void> updateItem({
    required String itemId,
    required String title,
    required String section,
    required String category,
    String? assignedTravelerId,
    bool clearAssignedTraveler = false,
    required bool isShared,
  }) async {
    await (_db.update(_db.tripChecklistItems)..where((c) => c.id.equals(itemId)))
        .write(
      TripChecklistItemsCompanion(
        title: Value(title.trim()),
        section: Value(section),
        category: Value(category),
        assignedTravelerId: clearAssignedTraveler
            ? const Value(null)
            : (assignedTravelerId != null
                ? Value(assignedTravelerId)
                : const Value.absent()),
        isShared: Value(isShared),
      ),
    );
    _notifyTripsChanged();
    await _notifySync(itemId);
  }

  @override
  Future<void> deleteItem(String itemId) async {
    final existing = _onMutated != null
        ? await (_db.select(_db.tripChecklistItems)
              ..where((c) => c.id.equals(itemId)))
            .getSingleOrNull()
        : null;
    await (_db.delete(_db.tripChecklistItems)..where((c) => c.id.equals(itemId)))
        .go();
    _notifyTripsChanged();
    if (existing != null) {
      await _onMutated?.call(
        tripId: existing.tripId,
        entityType: SyncEntityType.checklistItem,
        entityId: itemId,
        isDelete: true,
      );
    }
  }
}
