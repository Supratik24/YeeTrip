import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../data/local/app_database.dart' hide Traveler;
import '../../../data/repositories/expense_repository.dart';
import '../../bookings/domain/trip_booking_model.dart';
import '../../checklists/domain/checklist_item_model.dart';
import '../../expenses/domain/expense_comment_model.dart';
import '../../expenses/domain/recurring_expense_model.dart';
import '../../places/domain/trip_place_model.dart';
import 'trip_backup_plan_extras_helper.dart';

/// Serializes and restores optional trip sections (`places`, `photos`,
/// `comments`, and `recurringExpenses`) for [TripBackupService].
abstract final class TripBackupExtrasHelper {
  static Map<String, dynamic> encodeExtras({
    List<TripPlaceModel> places = const [],
    List<ExpenseCommentModel> comments = const [],
    List<RecurringExpenseModel> recurringExpenses = const [],
    List<ChecklistItemModel> checklistItems = const [],
    List<TripBookingModel> bookings = const [],
  }) {
    return {
      ...TripBackupPlanExtrasHelper.encodePlanExtras(
        checklistItems: checklistItems,
        bookings: bookings,
      ),
      if (places.isNotEmpty)
        'places': places
            .map((p) => {
                  'name': p.name,
                  'category': p.category,
                  'latitude': p.latitude,
                  'longitude': p.longitude,
                  if (p.addressNote != null && p.addressNote!.isNotEmpty)
                    'addressNote': p.addressNote,
                  'dayNumber': p.dayNumber,
                  'visited': p.visited,
                  'createdAt': p.createdAt.toUtc().toIso8601String(),
                })
            .toList(),
      if (comments.isNotEmpty)
        'comments': comments
            .map((c) => {
                  'expenseId': c.expenseId,
                  if (c.authorTravelerId != null)
                    'authorTravelerId': c.authorTravelerId,
                  'authorName': c.authorName,
                  'body': c.body,
                  'isDispute': c.isDispute,
                  'isResolved': c.isResolved,
                  'createdAt': c.createdAt.toUtc().toIso8601String(),
                })
            .toList(),
      if (recurringExpenses.isNotEmpty)
        'recurringExpenses': recurringExpenses
            .map((r) => {
                  'description': r.description,
                  'amountPaise': r.amountPaise,
                  'category': r.category,
                  'paidBy': r.paidBy,
                  'splits': r.splits
                      .map((s) => {
                            'travelerId': s.travelerId,
                            'sharePaise': s.sharePaise,
                          })
                      .toList(),
                  'totalDays': r.totalDays,
                  'generatedDaysCount': r.generatedDaysCount,
                  'startDate': r.startDate.toUtc().toIso8601String(),
                  if (r.notes != null && r.notes!.isNotEmpty) 'notes': r.notes,
                  if (r.tags.isNotEmpty) 'tags': r.tags,
                  'isActive': r.isActive,
                  'createdAt': r.createdAt.toUtc().toIso8601String(),
                })
            .toList(),
    };
  }

  static Future<void> restoreExtras({
    required AppDatabase db,
    required Uuid uuid,
    required String newTripId,
    required Map<String, dynamic> decoded,
    required Map<String, String> oldToNewTravelerId,
    required Map<String, String> oldToNewExpenseId,
    required DateTime fallbackNow,
  }) async {
    await _restorePhotos(db, uuid, newTripId, decoded['photos'], fallbackNow);
    await _restorePlaces(db, uuid, newTripId, decoded['places'], fallbackNow);
    await _restoreComments(
      db,
      uuid,
      newTripId,
      decoded['comments'],
      oldToNewTravelerId,
      oldToNewExpenseId,
      fallbackNow,
    );
    await _restoreRecurring(
      db,
      uuid,
      newTripId,
      decoded['recurringExpenses'],
      oldToNewTravelerId,
      fallbackNow,
    );
    await TripBackupPlanExtrasHelper.restorePlanExtras(
      db: db,
      uuid: uuid,
      newTripId: newTripId,
      decoded: decoded,
      oldToNewTravelerId: oldToNewTravelerId,
      fallbackNow: fallbackNow,
    );
  }

  static Future<void> _restorePhotos(
    AppDatabase db,
    Uuid uuid,
    String newTripId,
    dynamic rawPhotos,
    DateTime fallbackNow,
  ) async {
    if (rawPhotos is! List) return;
    for (final raw in rawPhotos) {
      if (raw is! Map) continue;
      final imagePath = (raw['imagePath'] as String?)?.trim();
      if (imagePath == null || imagePath.isEmpty) continue;
      final createdStr = raw['createdAt'] as String?;
      await db.into(db.tripPhotos).insert(
            TripPhotosCompanion.insert(
              id: uuid.v4(),
              tripId: newTripId,
              imagePath: imagePath,
              caption: Value((raw['caption'] as String?)?.trim()),
              dayNumber: Value((raw['dayNumber'] as int? ?? 1).clamp(1, 365)),
              uploadedByTravelerId: const Value(null),
              uploadedByName: Value(
                (raw['uploadedByName'] as String?)?.trim().isNotEmpty == true
                    ? (raw['uploadedByName'] as String).trim()
                    : 'You',
              ),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)?.toLocal()
                      : null) ??
                  fallbackNow,
            ),
          );
    }
  }

  static Future<void> _restorePlaces(
    AppDatabase db,
    Uuid uuid,
    String newTripId,
    dynamic rawPlaces,
    DateTime fallbackNow,
  ) async {
    if (rawPlaces is! List) return;
    for (final raw in rawPlaces) {
      if (raw is! Map) continue;
      final name = (raw['name'] as String?)?.trim();
      final latNum = raw['latitude'] as num?;
      final lngNum = raw['longitude'] as num?;
      if (name == null || name.isEmpty || latNum == null || lngNum == null) {
        continue;
      }
      final createdStr = raw['createdAt'] as String?;
      await db.into(db.tripPlaces).insert(
            TripPlacesCompanion.insert(
              id: uuid.v4(),
              tripId: newTripId,
              name: name,
              category: Value((raw['category'] as String?) ?? 'Spot'),
              latitude: latNum.toDouble(),
              longitude: lngNum.toDouble(),
              addressNote: Value((raw['addressNote'] as String?)?.trim()),
              dayNumber: Value((raw['dayNumber'] as int? ?? 1).clamp(1, 365)),
              visited: Value(raw['visited'] as bool? ?? true),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)?.toLocal()
                      : null) ??
                  fallbackNow,
            ),
          );
    }
  }

  static Future<void> _restoreComments(
    AppDatabase db,
    Uuid uuid,
    String newTripId,
    dynamic rawComments,
    Map<String, String> oldToNewTravelerId,
    Map<String, String> oldToNewExpenseId,
    DateTime fallbackNow,
  ) async {
    if (rawComments is! List) return;
    for (final raw in rawComments) {
      if (raw is! Map) continue;
      final oldExpId = raw['expenseId'] as String?;
      final newExpId = oldExpId != null ? oldToNewExpenseId[oldExpId] : null;
      final body = (raw['body'] as String?)?.trim();
      if (newExpId == null || body == null || body.isEmpty) continue;
      final oldAuthor = raw['authorTravelerId'] as String?;
      final newAuthor =
          oldAuthor != null ? oldToNewTravelerId[oldAuthor] : null;
      final createdStr = raw['createdAt'] as String?;
      await db.into(db.expenseComments).insert(
            ExpenseCommentsCompanion.insert(
              id: uuid.v4(),
              expenseId: newExpId,
              tripId: newTripId,
              authorTravelerId: Value(newAuthor),
              authorName:
                  (raw['authorName'] as String?)?.trim().isNotEmpty == true
                      ? (raw['authorName'] as String).trim()
                      : 'Traveler',
              body: body,
              isDispute: Value(raw['isDispute'] as bool? ?? false),
              isResolved: Value(raw['isResolved'] as bool? ?? false),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)?.toLocal()
                      : null) ??
                  fallbackNow,
            ),
          );
    }
  }

  static Future<void> _restoreRecurring(
    AppDatabase db,
    Uuid uuid,
    String newTripId,
    dynamic rawRecurring,
    Map<String, String> oldToNewTravelerId,
    DateTime fallbackNow,
  ) async {
    if (rawRecurring is! List) return;
    for (final raw in rawRecurring) {
      if (raw is! Map) continue;
      final desc = (raw['description'] as String?)?.trim();
      final amountPaise = raw['amountPaise'];
      final oldPayer = raw['paidBy'] as String?;
      final newPayer = oldPayer != null ? oldToNewTravelerId[oldPayer] : null;
      final totalDays = raw['totalDays'];
      final rawSplits = raw['splits'];
      if (desc == null ||
          desc.isEmpty ||
          amountPaise is! int ||
          amountPaise <= 0 ||
          newPayer == null ||
          totalDays is! int ||
          totalDays < 1 ||
          rawSplits is! List) {
        continue;
      }

      final remappedSplits = <Map<String, dynamic>>[];
      var valid = true;
      for (final sp in rawSplits) {
        if (sp is! Map) continue;
        final oldTid = sp['travelerId'] as String?;
        final newTid = oldTid != null ? oldToNewTravelerId[oldTid] : null;
        final share = sp['sharePaise'];
        if (newTid == null || share is! int) {
          valid = false;
          break;
        }
        remappedSplits.add({'travelerId': newTid, 'sharePaise': share});
      }
      if (!valid || remappedSplits.isEmpty) continue;

      final tags = raw['tags'] is List
          ? DriftExpenseRepository.normalizeTags(
              (raw['tags'] as List).map((e) => e.toString()),
            )
          : const <String>[];
      final startStr = raw['startDate'] as String?;
      final createdStr = raw['createdAt'] as String?;
      await db.into(db.recurringExpenses).insert(
            RecurringExpensesCompanion.insert(
              id: uuid.v4(),
              tripId: newTripId,
              description: desc,
              amountPaise: amountPaise,
              category: (raw['category'] as String?) ?? 'Buffer',
              paidBy: newPayer,
              splitsJson: jsonEncode(remappedSplits),
              totalDays: totalDays,
              generatedDaysCount:
                  Value(raw['generatedDaysCount'] as int? ?? 0),
              startDate: (startStr != null
                      ? DateTime.tryParse(startStr)?.toLocal()
                      : null) ??
                  fallbackNow,
              notes: Value((raw['notes'] as String?)?.trim()),
              tagsJson: Value(DriftExpenseRepository.encodeTags(tags)),
              isActive: Value(raw['isActive'] as bool? ?? true),
              createdAt: (createdStr != null
                      ? DateTime.tryParse(createdStr)?.toLocal()
                      : null) ??
                  fallbackNow,
            ),
          );
    }
  }
}
