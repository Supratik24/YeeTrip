import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../data/local/app_database.dart' hide Traveler;
import '../../bookings/domain/trip_booking_model.dart';
import '../../checklists/domain/checklist_item_model.dart';

/// Serializes and restores `checklistItems` and `bookings` sections for [TripBackupService].
abstract final class TripBackupPlanExtrasHelper {
  static Map<String, dynamic> encodePlanExtras({
    List<ChecklistItemModel> checklistItems = const [],
    List<TripBookingModel> bookings = const [],
  }) {
    return {
      if (checklistItems.isNotEmpty)
        'checklistItems': checklistItems
            .map((c) => {
                  'title': c.title,
                  'section': c.section,
                  'category': c.category,
                  if (c.assignedTravelerId != null)
                    'assignedTravelerId': c.assignedTravelerId,
                  'isShared': c.isShared,
                  'isDone': c.isDone,
                  'sortOrder': c.sortOrder,
                  'createdAt': c.createdAt.toUtc().toIso8601String(),
                })
            .toList(),
      if (bookings.isNotEmpty)
        'bookings': bookings
            .map((b) => {
                  'title': b.title,
                  'bookingType': b.bookingType,
                  if (b.confirmationCode != null)
                    'confirmationCode': b.confirmationCode,
                  if (b.providerName != null) 'providerName': b.providerName,
                  if (b.location != null) 'location': b.location,
                  if (b.startAt != null)
                    'startAt': b.startAt!.toUtc().toIso8601String(),
                  if (b.endAt != null)
                    'endAt': b.endAt!.toUtc().toIso8601String(),
                  if (b.cancellationDeadline != null)
                    'cancellationDeadline':
                        b.cancellationDeadline!.toUtc().toIso8601String(),
                  'amountPaise': b.amountPaise,
                  if (b.attachmentPath != null)
                    'attachmentPath': b.attachmentPath,
                  if (b.notes != null) 'notes': b.notes,
                  'dayNumber': b.dayNumber,
                  'createdAt': b.createdAt.toUtc().toIso8601String(),
                })
            .toList(),
    };
  }

  static Future<void> restorePlanExtras({
    required AppDatabase db,
    required Uuid uuid,
    required String newTripId,
    required Map<String, dynamic> decoded,
    required Map<String, String> oldToNewTravelerId,
    required DateTime fallbackNow,
  }) async {
    final rawChecklist = decoded['checklistItems'];
    if (rawChecklist is List) {
      var order = 0;
      for (final raw in rawChecklist) {
        if (raw is! Map) continue;
        final title = (raw['title'] as String?)?.trim();
        if (title == null || title.isEmpty) continue;
        final oldTid = raw['assignedTravelerId'] as String?;
        final newTid = oldTid != null ? oldToNewTravelerId[oldTid] : null;
        final createdStr = raw['createdAt'] as String?;
        await db.into(db.tripChecklistItems).insert(
              TripChecklistItemsCompanion.insert(
                id: uuid.v4(),
                tripId: newTripId,
                title: title,
                section: Value((raw['section'] as String?) ?? 'packing'),
                category: Value((raw['category'] as String?) ?? 'Gear'),
                assignedTravelerId: Value(newTid),
                isShared: Value(raw['isShared'] as bool? ?? false),
                isDone: Value(raw['isDone'] as bool? ?? false),
                sortOrder: Value(raw['sortOrder'] as int? ?? order++),
                createdAt: (createdStr != null
                        ? DateTime.tryParse(createdStr)?.toLocal()
                        : null) ??
                    fallbackNow,
              ),
            );
      }
    }

    final rawBookings = decoded['bookings'];
    if (rawBookings is List) {
      for (final raw in rawBookings) {
        if (raw is! Map) continue;
        final title = (raw['title'] as String?)?.trim();
        if (title == null || title.isEmpty) continue;
        final startStr = raw['startAt'] as String?;
        final endStr = raw['endAt'] as String?;
        final cancelStr = raw['cancellationDeadline'] as String?;
        final createdStr = raw['createdAt'] as String?;
        await db.into(db.tripBookings).insert(
              TripBookingsCompanion.insert(
                id: uuid.v4(),
                tripId: newTripId,
                title: title,
                bookingType: Value((raw['bookingType'] as String?) ?? 'flight'),
                confirmationCode:
                    Value((raw['confirmationCode'] as String?)?.trim()),
                providerName: Value((raw['providerName'] as String?)?.trim()),
                location: Value((raw['location'] as String?)?.trim()),
                startAt: Value(
                  startStr != null ? DateTime.tryParse(startStr)?.toLocal() : null,
                ),
                endAt: Value(
                  endStr != null ? DateTime.tryParse(endStr)?.toLocal() : null,
                ),
                cancellationDeadline: Value(
                  cancelStr != null
                      ? DateTime.tryParse(cancelStr)?.toLocal()
                      : null,
                ),
                amountPaise: Value(raw['amountPaise'] as int? ?? 0),
                attachmentPath:
                    Value((raw['attachmentPath'] as String?)?.trim()),
                notes: Value((raw['notes'] as String?)?.trim()),
                dayNumber: Value((raw['dayNumber'] as int? ?? 1).clamp(1, 365)),
                createdAt: (createdStr != null
                        ? DateTime.tryParse(createdStr)?.toLocal()
                        : null) ??
                    fallbackNow,
              ),
            );
      }
    }
  }
}
