import '../../data/local/app_database.dart' hide Traveler;
import '../../data/repositories/expense_repository.dart';
import 'remote_sync_repository.dart';
import 'sync_models.dart';
import 'sync_plan_sync_helper.dart';

/// Builds portable [RemoteTripSnapshot] instances from local SQLite rows.
abstract final class SyncSnapshotBuilder {
  static Future<RemoteTripSnapshot> buildTripSnapshot({
    required AppDatabase db,
    required String tripId,
    required String? resolvedInviteCode,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
  }) async {
    final tripRow = await (db.select(db.trips)
          ..where((t) => t.id.equals(tripId)))
        .getSingleOrNull();
    if (tripRow == null) {
      throw Exception('Trip not found locally: $tripId');
    }

    final travelerRows = await (db.select(db.travelers)
          ..where((t) => t.tripId.equals(tripId)))
        .get();
    final allocationRows = await (db.select(db.categoryAllocations)
          ..where((c) => c.tripId.equals(tripId)))
        .get();
    final expenseRows = await (db.select(db.expenses)
          ..where((e) => e.tripId.equals(tripId)))
        .get();

    final allocationsMap = <String, int>{
      for (final a in allocationRows) a.category: a.percent,
    };
    final nowUtc = DateTime.now().toUtc();

    final tripRecord = SyncEntityRecord(
      entityId: tripRow.id,
      entityType: SyncEntityType.trip,
      tripId: tripRow.id,
      version: 1,
      updatedAt: nowUtc,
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
        if (tripRow.emergencyNotes != null)
          'emergencyNotes': tripRow.emergencyNotes,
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
            updatedAt: nowUtc,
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
      final splits = await (db.select(db.expenseSplits)
            ..where((s) => s.expenseId.equals(exp.id)))
          .get();

      expenseRecords.add(
        recordFromExpenseRow(
          exp,
          splits
              .map((s) => {
                    'travelerId': s.travelerId,
                    'sharePaise': s.sharePaise,
                  })
              .toList(),
          updatedAt: lastSyncedSnapshotTimes[exp.id] ?? exp.createdAt.toUtc(),
        ),
      );
    }

    final plan = await SyncPlanSyncHelper.buildPlanRecords(
      db: db,
      tripId: tripId,
      lastSyncedTimes: lastSyncedSnapshotTimes,
    );

    return RemoteTripSnapshot(
      inviteCode: resolvedInviteCode ?? generateFallbackCode(tripRow.name),
      trip: tripRecord,
      travelers: travelerRecords,
      expenses: expenseRecords,
      itineraryItems: plan.itineraryItems,
      places: plan.places,
      comments: plan.comments,
      recurringRules: plan.recurringRules,
      checklistItems: plan.checklistItems,
      bookings: plan.bookings,
    );
  }

  static SyncEntityRecord recordFromExpenseRow(
    Expense exp,
    List<Map<String, dynamic>> splits, {
    DateTime? updatedAt,
  }) {
    return SyncEntityRecord(
      entityId: exp.id,
      entityType: SyncEntityType.expense,
      tripId: exp.tripId,
      version: 1,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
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
        if (exp.isPersonal) 'isPersonal': true,
        'createdAt': exp.createdAt.toUtc().toIso8601String(),
        'splits': splits,
      },
    );
  }

  static String generateFallbackCode(String tripName) {
    final clean = tripName.replaceAll(RegExp(r'[^a-zA-Z]'), '').toUpperCase();
    final prefix =
        clean.length >= 3 ? clean.substring(0, 3) : clean.padRight(3, 'X');
    return '$prefix-101';
  }
}
