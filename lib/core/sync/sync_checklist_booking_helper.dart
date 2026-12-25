import 'package:drift/drift.dart';

import '../../data/local/app_database.dart' hide Traveler;
import 'conflict_resolver.dart';
import 'sync_models.dart';

/// Builds and merges sync records for [TripChecklistItems] and [TripBookings].
abstract final class SyncChecklistBookingHelper {
  static Future<
    ({List<SyncEntityRecord> checklistItems, List<SyncEntityRecord> bookings})
  >
  buildRecords({
    required AppDatabase db,
    required String tripId,
    required Map<String, DateTime> lastSyncedTimes,
  }) async {
    final checklistRows = await (db.select(
      db.tripChecklistItems,
    )..where((c) => c.tripId.equals(tripId))).get();
    final bookingRows = await (db.select(
      db.tripBookings,
    )..where((b) => b.tripId.equals(tripId))).get();

    return (
      checklistItems: checklistRows
          .map(
            (r) => SyncEntityRecord(
              entityId: r.id,
              entityType: SyncEntityType.checklistItem,
              tripId: tripId,
              version: 1,
              updatedAt: lastSyncedTimes[r.id] ?? r.createdAt.toUtc(),
              data: checklistRowToMap(r),
            ),
          )
          .toList(),
      bookings: bookingRows
          .map(
            (r) => SyncEntityRecord(
              entityId: r.id,
              entityType: SyncEntityType.tripBooking,
              tripId: tripId,
              version: 1,
              updatedAt: lastSyncedTimes[r.id] ?? r.createdAt.toUtc(),
              data: bookingRowToMap(r),
            ),
          )
          .toList(),
    );
  }

  static Map<String, dynamic> checklistRowToMap(TripChecklistItem r) => {
    'title': r.title,
    'section': r.section,
    'category': r.category,
    if (r.assignedTravelerId != null)
      'assignedTravelerId': r.assignedTravelerId,
    'isShared': r.isShared,
    'isDone': r.isDone,
    'sortOrder': r.sortOrder,
    'createdAt': r.createdAt.toUtc().toIso8601String(),
  };

  static Map<String, dynamic> bookingRowToMap(TripBooking r) => {
    'title': r.title,
    'bookingType': r.bookingType,
    if (r.confirmationCode != null) 'confirmationCode': r.confirmationCode,
    if (r.providerName != null) 'providerName': r.providerName,
    if (r.location != null) 'location': r.location,
    if (r.startAt != null) 'startAt': r.startAt!.toUtc().toIso8601String(),
    if (r.endAt != null) 'endAt': r.endAt!.toUtc().toIso8601String(),
    if (r.cancellationDeadline != null)
      'cancellationDeadline': r.cancellationDeadline!.toUtc().toIso8601String(),
    'amountPaise': r.amountPaise,
    if (r.attachmentPath != null) 'attachmentPath': r.attachmentPath,
    if (r.notes != null) 'notes': r.notes,
    'dayNumber': r.dayNumber,
    'createdAt': r.createdAt.toUtc().toIso8601String(),
  };

  static Future<(bool, bool)> applyChecklistItem(
    AppDatabase db,
    ConflictResolver resolver,
    Map<String, DateTime> lastSyncedTimes,
    String tripId,
    SyncEntityRecord change,
  ) async {
    final existing = await (db.select(
      db.tripChecklistItems,
    )..where((c) => c.id.equals(change.entityId))).getSingleOrNull();
    if (change.isDeleted) {
      if (existing != null) {
        await (db.delete(
          db.tripChecklistItems,
        )..where((c) => c.id.equals(change.entityId))).go();
        return (true, false);
      }
      return (false, false);
    }

    final d = change.data;
    final title = (d['title'] as String?)?.trim();
    if (title == null || title.isEmpty) return (false, false);
    final section = (d['section'] as String?) ?? 'packing';
    final category = (d['category'] as String?) ?? 'Gear';
    final assignedTravelerId = d['assignedTravelerId'] as String?;
    final isShared = d['isShared'] as bool? ?? false;
    final isDone = d['isDone'] as bool? ?? false;
    final sortOrder = d['sortOrder'] as int? ?? 0;

    if (existing == null) {
      final createdStr = d['createdAt'] as String?;
      await db
          .into(db.tripChecklistItems)
          .insert(
            TripChecklistItemsCompanion.insert(
              id: change.entityId,
              tripId: tripId,
              title: title,
              section: Value(section),
              category: Value(category),
              assignedTravelerId: Value(assignedTravelerId),
              isShared: Value(isShared),
              isDone: Value(isDone),
              sortOrder: Value(sortOrder),
              createdAt:
                  (createdStr != null ? DateTime.tryParse(createdStr) : null) ??
                  change.updatedAt,
            ),
          );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }

    final unchanged =
        existing.title == title &&
        existing.section == section &&
        existing.category == category &&
        existing.assignedTravelerId == assignedTravelerId &&
        existing.isShared == isShared &&
        existing.isDone == isDone &&
        existing.sortOrder == sortOrder;
    if (unchanged) return (false, false);

    final localRec = SyncEntityRecord(
      entityId: existing.id,
      entityType: SyncEntityType.checklistItem,
      tripId: tripId,
      version: 1,
      updatedAt: lastSyncedTimes[existing.id] ?? existing.createdAt.toUtc(),
      data: checklistRowToMap(existing),
    );
    if (resolver.resolveWinner(local: localRec, remote: change) ==
        ConflictWinner.remote) {
      await (db.update(
        db.tripChecklistItems,
      )..where((c) => c.id.equals(change.entityId))).write(
        TripChecklistItemsCompanion(
          title: Value(title),
          section: Value(section),
          category: Value(category),
          assignedTravelerId: Value(assignedTravelerId),
          isShared: Value(isShared),
          isDone: Value(isDone),
          sortOrder: Value(sortOrder),
        ),
      );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }
    return (false, true);
  }

  static Future<(bool, bool)> applyBooking(
    AppDatabase db,
    ConflictResolver resolver,
    Map<String, DateTime> lastSyncedTimes,
    String tripId,
    SyncEntityRecord change,
  ) async {
    final existing = await (db.select(
      db.tripBookings,
    )..where((b) => b.id.equals(change.entityId))).getSingleOrNull();
    if (change.isDeleted) {
      if (existing != null) {
        await (db.delete(
          db.tripBookings,
        )..where((b) => b.id.equals(change.entityId))).go();
        return (true, false);
      }
      return (false, false);
    }

    final d = change.data;
    final title = (d['title'] as String?)?.trim();
    if (title == null || title.isEmpty) return (false, false);
    final bookingType = (d['bookingType'] as String?) ?? 'flight';
    final confirmationCode = d['confirmationCode'] as String?;
    final providerName = d['providerName'] as String?;
    final location = d['location'] as String?;
    final startStr = d['startAt'] as String?;
    final endStr = d['endAt'] as String?;
    final cancelStr = d['cancellationDeadline'] as String?;
    final startAt = startStr != null ? DateTime.tryParse(startStr) : null;
    final endAt = endStr != null ? DateTime.tryParse(endStr) : null;
    final cancellationDeadline = cancelStr != null
        ? DateTime.tryParse(cancelStr)
        : null;
    final amountPaise = d['amountPaise'] as int? ?? 0;
    final attachmentPath = d['attachmentPath'] as String?;
    final notes = d['notes'] as String?;
    final dayNumber = (d['dayNumber'] as int? ?? 1).clamp(1, 365);

    if (existing == null) {
      final createdStr = d['createdAt'] as String?;
      await db
          .into(db.tripBookings)
          .insert(
            TripBookingsCompanion.insert(
              id: change.entityId,
              tripId: tripId,
              title: title,
              bookingType: Value(bookingType),
              confirmationCode: Value(confirmationCode),
              providerName: Value(providerName),
              location: Value(location),
              startAt: Value(startAt),
              endAt: Value(endAt),
              cancellationDeadline: Value(cancellationDeadline),
              amountPaise: Value(amountPaise),
              attachmentPath: Value(attachmentPath),
              notes: Value(notes),
              dayNumber: Value(dayNumber),
              createdAt:
                  (createdStr != null ? DateTime.tryParse(createdStr) : null) ??
                  change.updatedAt,
            ),
          );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }

    final unchanged =
        existing.title == title &&
        existing.bookingType == bookingType &&
        existing.confirmationCode == confirmationCode &&
        existing.providerName == providerName &&
        existing.location == location &&
        existing.startAt == startAt &&
        existing.endAt == endAt &&
        existing.cancellationDeadline == cancellationDeadline &&
        existing.amountPaise == amountPaise &&
        existing.notes == notes &&
        existing.dayNumber == dayNumber;
    if (unchanged) return (false, false);

    final localRec = SyncEntityRecord(
      entityId: existing.id,
      entityType: SyncEntityType.tripBooking,
      tripId: tripId,
      version: 1,
      updatedAt: lastSyncedTimes[existing.id] ?? existing.createdAt.toUtc(),
      data: bookingRowToMap(existing),
    );
    if (resolver.resolveWinner(local: localRec, remote: change) ==
        ConflictWinner.remote) {
      await (db.update(
        db.tripBookings,
      )..where((b) => b.id.equals(change.entityId))).write(
        TripBookingsCompanion(
          title: Value(title),
          bookingType: Value(bookingType),
          confirmationCode: Value(confirmationCode),
          providerName: Value(providerName),
          location: Value(location),
          startAt: Value(startAt),
          endAt: Value(endAt),
          cancellationDeadline: Value(cancellationDeadline),
          amountPaise: Value(amountPaise),
          attachmentPath: attachmentPath != null
              ? Value(attachmentPath)
              : const Value.absent(),
          notes: Value(notes),
          dayNumber: Value(dayNumber),
        ),
      );
      lastSyncedTimes[change.entityId] = change.updatedAt;
      return (true, false);
    }
    return (false, true);
  }
}
