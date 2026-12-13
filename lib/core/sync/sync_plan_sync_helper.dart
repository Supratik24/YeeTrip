import 'dart:convert';

import 'package:drift/drift.dart';

import '../../data/local/app_database.dart' hide Traveler;
import '../../data/repositories/expense_repository.dart';
import '../../features/expenses/domain/expense_model.dart';
import 'conflict_resolver.dart';
import 'sync_checklist_booking_helper.dart';
import 'sync_models.dart';

/// Builds and applies sync records for itinerary items, places, comments,
/// category allocations, and recurring expense rules.
abstract final class SyncPlanSyncHelper {
  static Future<({
    List<SyncEntityRecord> itineraryItems,
    List<SyncEntityRecord> places,
    List<SyncEntityRecord> comments,
    List<SyncEntityRecord> recurringRules,
    List<SyncEntityRecord> checklistItems,
    List<SyncEntityRecord> bookings,
  })> buildPlanRecords({
    required AppDatabase db,
    required String tripId,
    required Map<String, DateTime> lastSyncedTimes,
  }) async {
    final itineraryRows = await (db.select(db.itineraryItems)
          ..where((i) => i.tripId.equals(tripId)))
        .get();
    final placeRows = await (db.select(db.tripPlaces)
          ..where((p) => p.tripId.equals(tripId)))
        .get();
    final commentRows = await (db.select(db.expenseComments)
          ..where((c) => c.tripId.equals(tripId)))
        .get();
    final recurringRows = await (db.select(db.recurringExpenses)
          ..where((r) => r.tripId.equals(tripId)))
        .get();
    final extraPlan = await SyncChecklistBookingHelper.buildRecords(
      db: db,
      tripId: tripId,
      lastSyncedTimes: lastSyncedTimes,
    );

    return (
      itineraryItems: itineraryRows
          .map(
            (r) => SyncEntityRecord(
              entityId: r.id,
              entityType: SyncEntityType.itineraryItem,
              tripId: tripId,
              version: 1,
              updatedAt: lastSyncedTimes[r.id] ?? r.createdAt.toUtc(),
              data: itineraryRowToMap(r),
            ),
          )
          .toList(),
      places: placeRows
          .map(
            (r) => SyncEntityRecord(
              entityId: r.id,
              entityType: SyncEntityType.tripPlace,
              tripId: tripId,
              version: 1,
              updatedAt: lastSyncedTimes[r.id] ?? r.createdAt.toUtc(),
              data: placeRowToMap(r),
            ),
          )
          .toList(),
      comments: commentRows
          .map(
            (r) => SyncEntityRecord(
              entityId: r.id,
              entityType: SyncEntityType.expenseComment,
              tripId: tripId,
              version: 1,
              updatedAt: lastSyncedTimes[r.id] ?? r.createdAt.toUtc(),
              data: commentRowToMap(r),
            ),
          )
          .toList(),
      recurringRules: recurringRows
          .map(
            (r) => SyncEntityRecord(
              entityId: r.id,
              entityType: SyncEntityType.recurringRule,
              tripId: tripId,
              version: 1,
              updatedAt: lastSyncedTimes[r.id] ?? r.createdAt.toUtc(),
              data: recurringRowToMap(r),
            ),
          )
          .toList(),
      checklistItems: extraPlan.checklistItems,
      bookings: extraPlan.bookings,
    );
  }

  static Map<String, dynamic> itineraryRowToMap(ItineraryItem r) => {
        'dayNumber': r.dayNumber,
        'title': r.title,
        if (r.location != null) 'location': r.location,
        if (r.timeSlot != null) 'timeSlot': r.timeSlot,
        if (r.startTimeMinutes != null)
          'startTimeMinutes': r.startTimeMinutes,
        'category': r.category,
        'estimatedCostPaise': r.estimatedCostPaise,
        if (r.notes != null) 'notes': r.notes,
        'isCompleted': r.isCompleted,
        'sortOrder': r.sortOrder,
        'createdAt': r.createdAt.toUtc().toIso8601String(),
      };

  static Map<String, dynamic> placeRowToMap(TripPlace r) => {
        'name': r.name,
        'category': r.category,
        'latitude': r.latitude,
        'longitude': r.longitude,
        if (r.addressNote != null) 'addressNote': r.addressNote,
        'dayNumber': r.dayNumber,
        'visited': r.visited,
        'createdAt': r.createdAt.toUtc().toIso8601String(),
      };

  static Map<String, dynamic> commentRowToMap(ExpenseComment r) => {
        'expenseId': r.expenseId,
        if (r.authorTravelerId != null)
          'authorTravelerId': r.authorTravelerId,
        'authorName': r.authorName,
        'body': r.body,
        'isDispute': r.isDispute,
        'isResolved': r.isResolved,
        'createdAt': r.createdAt.toUtc().toIso8601String(),
      };

  static Map<String, dynamic> recurringRowToMap(RecurringExpense r) => {
        'description': r.description,
        'amountPaise': r.amountPaise,
        'category': r.category,
        'paidBy': r.paidBy,
        'splitsJson': r.splitsJson,
        'totalDays': r.totalDays,
        'generatedDaysCount': r.generatedDaysCount,
        'startDate': r.startDate.toUtc().toIso8601String(),
        if (r.notes != null) 'notes': r.notes,
        'tagsJson': r.tagsJson,
        'isActive': r.isActive,
        'createdAt': r.createdAt.toUtc().toIso8601String(),
      };

  static Future<void> applyAllocationsToDb({
    required AppDatabase db,
    required String tripId,
    required Map<String, int> allocations,
  }) async {
    if (allocations.isEmpty) return;
    await db.transaction(() async {
      await (db.delete(db.categoryAllocations)
            ..where((a) => a.tripId.equals(tripId)))
          .go();
      for (final entry in allocations.entries) {
        await db.into(db.categoryAllocations).insert(
              CategoryAllocationsCompanion.insert(
                tripId: tripId,
                category: entry.key,
                percent: entry.value,
              ),
            );
      }
    });
    db.notifyUpdates(
      {TableUpdate.onTable(db.trips, kind: UpdateKind.update)},
    );
  }

  /// Applies a single incoming itinerary, place, comment, or recurring record.
  /// Returns `(applied, conflictResolved)`.
  static Future<(bool applied, bool conflict)> applyPlanEntity({
    required AppDatabase db,
    required ConflictResolver resolver,
    required Map<String, DateTime> lastSyncedTimes,
    required String tripId,
    required SyncEntityRecord change,
  }) async {
    switch (change.entityType) {
      case SyncEntityType.itineraryItem:
        return _applyItinerary(db, resolver, lastSyncedTimes, tripId, change);
      case SyncEntityType.tripPlace:
        return _applyPlace(db, resolver, lastSyncedTimes, tripId, change);
      case SyncEntityType.expenseComment:
        return _applyComment(db, resolver, lastSyncedTimes, tripId, change);
      case SyncEntityType.recurringRule:
        return _applyRecurring(db, resolver, lastSyncedTimes, tripId, change);
      case SyncEntityType.checklistItem:
        return SyncChecklistBookingHelper.applyChecklistItem(
          db,
          resolver,
          lastSyncedTimes,
          tripId,
          change,
        );
      case SyncEntityType.tripBooking:
        return SyncChecklistBookingHelper.applyBooking(
          db,
          resolver,
          lastSyncedTimes,
          tripId,
          change,
        );
      case SyncEntityType.trip:
      case SyncEntityType.traveler:
      case SyncEntityType.categoryAllocation:
      case SyncEntityType.expense:
        return (false, false);
    }
  }

  static Future<(bool, bool)> _applyItinerary(
    AppDatabase db,
    ConflictResolver resolver,
    Map<String, DateTime> lastSyncedTimes,
    String tripId,
    SyncEntityRecord change,
  ) async {
    final existing = await (db.select(db.itineraryItems)
          ..where((i) => i.id.equals(change.entityId)))
        .getSingleOrNull();
    if (change.isDeleted) {
      if (existing != null) {
        await (db.delete(db.itineraryItems)
              ..where((i) => i.id.equals(change.entityId)))
            .go();
        return (true, false);
      }
      return (false, false);
    }

    final d = change.data;
    final title = (d['title'] as String?)?.trim();
    if (title == null || title.isEmpty) return (false, false);
    final dayNumber = (d['dayNumber'] as int? ?? 1).clamp(1, 365);
    final location = d['location'] as String?;
    final timeSlot = d['timeSlot'] as String?;
    final startTimeMinutes = d['startTimeMinutes'] as int?;
    final category = (d['category'] as String?) ?? 'Activities';
    final estimatedCostPaise = d['estimatedCostPaise'] as int? ?? 0;
    final notes = d['notes'] as String?;
    final isCompleted = d['isCompleted'] as bool? ?? false;
    final sortOrder = d['sortOrder'] as int? ?? 0;

    if (existing == null) {
      final createdStr = d['createdAt'] as String?;
      await db.into(db.itineraryItems).insert(
            ItineraryItemsCompanion.insert(
              id: change.entityId,
              tripId: tripId,
              dayNumber: dayNumber,
              title: title,
              location: Value(location),
              timeSlot: Value(timeSlot),
              startTimeMinutes: Value(startTimeMinutes),
              category: Value(category),
              estimatedCostPaise: Value(estimatedCostPaise),
              notes: Value(notes),
              isCompleted: Value(isCompleted),
              sortOrder: Value(sortOrder),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)
                      : null) ??
                  change.updatedAt,
            ),
          );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }

    final unchanged = existing.dayNumber == dayNumber &&
        existing.title == title &&
        existing.location == location &&
        existing.timeSlot == timeSlot &&
        existing.startTimeMinutes == startTimeMinutes &&
        existing.category == category &&
        existing.estimatedCostPaise == estimatedCostPaise &&
        existing.notes == notes &&
        existing.isCompleted == isCompleted &&
        existing.sortOrder == sortOrder;
    if (unchanged) return (false, false);

    final localRec = SyncEntityRecord(
      entityId: existing.id,
      entityType: SyncEntityType.itineraryItem,
      tripId: tripId,
      version: 1,
      updatedAt: lastSyncedTimes[existing.id] ?? existing.createdAt.toUtc(),
      data: itineraryRowToMap(existing),
    );
    if (resolver.resolveWinner(local: localRec, remote: change) ==
        ConflictWinner.remote) {
      await (db.update(db.itineraryItems)
            ..where((i) => i.id.equals(change.entityId)))
          .write(
        ItineraryItemsCompanion(
          dayNumber: Value(dayNumber),
          title: Value(title),
          location: Value(location),
          timeSlot: Value(timeSlot),
          startTimeMinutes: Value(startTimeMinutes),
          category: Value(category),
          estimatedCostPaise: Value(estimatedCostPaise),
          notes: Value(notes),
          isCompleted: Value(isCompleted),
          sortOrder: Value(sortOrder),
        ),
      );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }
    return (false, true);
  }

  static Future<(bool, bool)> _applyPlace(
    AppDatabase db,
    ConflictResolver resolver,
    Map<String, DateTime> lastSyncedTimes,
    String tripId,
    SyncEntityRecord change,
  ) async {
    final existing = await (db.select(db.tripPlaces)
          ..where((p) => p.id.equals(change.entityId)))
        .getSingleOrNull();
    if (change.isDeleted) {
      if (existing != null) {
        await (db.delete(db.tripPlaces)
              ..where((p) => p.id.equals(change.entityId)))
            .go();
        return (true, false);
      }
      return (false, false);
    }

    final d = change.data;
    final name = (d['name'] as String?)?.trim();
    final latNum = d['latitude'] as num?;
    final lngNum = d['longitude'] as num?;
    if (name == null || name.isEmpty || latNum == null || lngNum == null) {
      return (false, false);
    }
    final lat = latNum.toDouble();
    final lng = lngNum.toDouble();
    final category = (d['category'] as String?) ?? 'Spot';
    final addressNote = d['addressNote'] as String?;
    final dayNumber = (d['dayNumber'] as int? ?? 1).clamp(1, 365);
    final visited = d['visited'] as bool? ?? true;

    if (existing == null) {
      final createdStr = d['createdAt'] as String?;
      await db.into(db.tripPlaces).insert(
            TripPlacesCompanion.insert(
              id: change.entityId,
              tripId: tripId,
              name: name,
              category: Value(category),
              latitude: lat,
              longitude: lng,
              addressNote: Value(addressNote),
              dayNumber: Value(dayNumber),
              visited: Value(visited),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)
                      : null) ??
                  change.updatedAt,
            ),
          );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }

    final unchanged = existing.name == name &&
        existing.latitude == lat &&
        existing.longitude == lng &&
        existing.addressNote == addressNote &&
        existing.visited == visited;
    if (unchanged) return (false, false);

    final localRec = SyncEntityRecord(
      entityId: existing.id,
      entityType: SyncEntityType.tripPlace,
      tripId: tripId,
      version: 1,
      updatedAt: lastSyncedTimes[existing.id] ?? existing.createdAt.toUtc(),
      data: placeRowToMap(existing),
    );
    if (resolver.resolveWinner(local: localRec, remote: change) ==
        ConflictWinner.remote) {
      await (db.update(db.tripPlaces)
            ..where((p) => p.id.equals(change.entityId)))
          .write(
        TripPlacesCompanion(
          latitude: Value(lat),
          longitude: Value(lng),
          addressNote: Value(addressNote),
          visited: Value(visited),
        ),
      );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }
    return (false, true);
  }

  static Future<(bool, bool)> _applyComment(
    AppDatabase db,
    ConflictResolver resolver,
    Map<String, DateTime> lastSyncedTimes,
    String tripId,
    SyncEntityRecord change,
  ) async {
    final existing = await (db.select(db.expenseComments)
          ..where((c) => c.id.equals(change.entityId)))
        .getSingleOrNull();
    if (change.isDeleted) {
      if (existing != null) {
        await (db.delete(db.expenseComments)
              ..where((c) => c.id.equals(change.entityId)))
            .go();
        return (true, false);
      }
      return (false, false);
    }

    final d = change.data;
    final expenseId = d['expenseId'] as String?;
    final body = (d['body'] as String?)?.trim();
    if (expenseId == null || body == null || body.isEmpty) {
      return (false, false);
    }
    final expExists = await (db.select(db.expenses)
          ..where((e) => e.id.equals(expenseId)))
        .getSingleOrNull();
    if (expExists == null) return (false, false);

    final isResolved = d['isResolved'] as bool? ?? false;
    if (existing == null) {
      final createdStr = d['createdAt'] as String?;
      await db.into(db.expenseComments).insert(
            ExpenseCommentsCompanion.insert(
              id: change.entityId,
              expenseId: expenseId,
              tripId: tripId,
              authorTravelerId: Value(d['authorTravelerId'] as String?),
              authorName: (d['authorName'] as String?) ?? 'Traveler',
              body: body,
              isDispute: Value(d['isDispute'] as bool? ?? false),
              isResolved: Value(isResolved),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)
                      : null) ??
                  change.updatedAt,
            ),
          );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }

    if (existing.isResolved == isResolved) return (false, false);
    final localRec = SyncEntityRecord(
      entityId: existing.id,
      entityType: SyncEntityType.expenseComment,
      tripId: tripId,
      version: 1,
      updatedAt: lastSyncedTimes[existing.id] ?? existing.createdAt.toUtc(),
      data: commentRowToMap(existing),
    );
    if (resolver.resolveWinner(local: localRec, remote: change) ==
        ConflictWinner.remote) {
      await (db.update(db.expenseComments)
            ..where((c) => c.id.equals(change.entityId)))
          .write(ExpenseCommentsCompanion(isResolved: Value(isResolved)));
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }
    return (false, true);
  }

  static Future<(bool, bool)> _applyRecurring(
    AppDatabase db,
    ConflictResolver resolver,
    Map<String, DateTime> lastSyncedTimes,
    String tripId,
    SyncEntityRecord change,
  ) async {
    final existing = await (db.select(db.recurringExpenses)
          ..where((r) => r.id.equals(change.entityId)))
        .getSingleOrNull();
    if (change.isDeleted) {
      if (existing != null) {
        await (db.delete(db.recurringExpenses)
              ..where((r) => r.id.equals(change.entityId)))
            .go();
        return (true, false);
      }
      return (false, false);
    }

    final d = change.data;
    final desc = (d['description'] as String?)?.trim();
    final amountPaise = d['amountPaise'] as int?;
    final paidBy = d['paidBy'] as String?;
    final splitsJson = d['splitsJson'] as String? ??
        (d['splits'] is List
            ? jsonEncode(d['splits'])
            : null);
    final totalDays = d['totalDays'] as int?;
    if (desc == null ||
        desc.isEmpty ||
        amountPaise == null ||
        paidBy == null ||
        splitsJson == null ||
        totalDays == null) {
      return (false, false);
    }
    final payerExists = await (db.select(db.travelers)
          ..where((t) => t.id.equals(paidBy)))
        .getSingleOrNull();
    if (payerExists == null) return (false, false);

    final isActive = d['isActive'] as bool? ?? true;
    final generatedDaysCount = d['generatedDaysCount'] as int? ?? 0;
    if (existing == null) {
      final startStr = d['startDate'] as String?;
      final createdStr = d['createdAt'] as String?;
      final tagsJson = d['tagsJson'] as String? ??
          DriftExpenseRepository.encodeTags(
            (d['tags'] as List? ?? const []).map((e) => e.toString()),
          );
      await db.into(db.recurringExpenses).insert(
            RecurringExpensesCompanion.insert(
              id: change.entityId,
              tripId: tripId,
              description: desc,
              amountPaise: amountPaise,
              category: (d['category'] as String?) ?? 'Buffer',
              paidBy: paidBy,
              splitsJson: splitsJson,
              totalDays: totalDays,
              generatedDaysCount: Value(generatedDaysCount),
              startDate: (startStr != null
                      ? DateTime.tryParse(startStr)
                      : null) ??
                  change.updatedAt,
              notes: Value(d['notes'] as String?),
              tagsJson: Value(tagsJson),
              isActive: Value(isActive),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)
                      : null) ??
                  change.updatedAt,
            ),
          );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }

    if (existing.isActive == isActive &&
        existing.generatedDaysCount == generatedDaysCount) {
      return (false, false);
    }
    final localRec = SyncEntityRecord(
      entityId: existing.id,
      entityType: SyncEntityType.recurringRule,
      tripId: tripId,
      version: 1,
      updatedAt: lastSyncedTimes[existing.id] ?? existing.createdAt.toUtc(),
      data: recurringRowToMap(existing),
    );
    if (resolver.resolveWinner(local: localRec, remote: change) ==
        ConflictWinner.remote) {
      await (db.update(db.recurringExpenses)
            ..where((r) => r.id.equals(change.entityId)))
          .write(
        RecurringExpensesCompanion(
          isActive: Value(isActive),
          generatedDaysCount: Value(generatedDaysCount),
        ),
      );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }
    return (false, true);
  }

  /// Serializes split models cleanly if needed by callers.
  static List<Map<String, dynamic>> splitsToJson(List<ExpenseSplitModel> splits) =>
      splits
          .map((s) => {'travelerId': s.travelerId, 'sharePaise': s.sharePaise})
          .toList();
}
