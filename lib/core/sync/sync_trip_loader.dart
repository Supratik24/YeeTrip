import 'package:drift/drift.dart';

import '../../data/local/app_database.dart' hide Traveler;
import '../../data/repositories/expense_repository.dart';
import '../../features/trips/domain/trip_model.dart';
import 'conflict_resolver.dart';
import 'remote_sync_repository.dart';
import 'sync_models.dart';
import 'sync_plan_sync_helper.dart';

/// SQLite persistence and hydration helpers for joined or synced trips.
abstract final class SyncTripLoader {
  static Future<void> upsertJoinedTrip({
    required AppDatabase db,
    required RemoteTripSnapshot snapshot,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
  }) async {
    final tripData = snapshot.trip.data;
    final tripId = snapshot.trip.tripId;

    final existing = await (db.select(
      db.trips,
    )..where((t) => t.id.equals(tripId))).getSingleOrNull();

    await db.transaction(() async {
      if (existing == null) {
        final startStr = tripData['startDate'] as String?;
        final endStr = tripData['endDate'] as String?;
        await db
            .into(db.trips)
            .insert(
              TripsCompanion(
                id: Value(tripId),
                name: Value(tripData['name'] as String),
                totalBudgetPaise: Value(tripData['totalBudgetPaise'] as int),
                days: Value(tripData['days'] as int),
                currency: Value(tripData['currency'] as String? ?? 'INR'),
                createdAt: Value(
                  DateTime.parse(tripData['createdAt'] as String),
                ),
                destination: Value(tripData['destination'] as String?),
                status: Value(tripData['status'] as String? ?? 'active'),
                startDate: Value(
                  startStr != null ? DateTime.tryParse(startStr) : null,
                ),
                endDate: Value(
                  endStr != null ? DateTime.tryParse(endStr) : null,
                ),
                emergencyNotes: Value(tripData['emergencyNotes'] as String?),
              ),
            );

        final rawAlloc = tripData['categoryAllocations'] as Map?;
        if (rawAlloc != null) {
          for (final entry in rawAlloc.entries) {
            await db
                .into(db.categoryAllocations)
                .insertOnConflictUpdate(
                  CategoryAllocationsCompanion(
                    tripId: Value(tripId),
                    category: Value(entry.key.toString()),
                    percent: Value(entry.value as int),
                  ),
                );
          }
        }
      }

      for (final t in snapshot.travelers) {
        await upsertTravelerFromRecord(db: db, tripId: tripId, record: t);
      }

      for (final expRecord in snapshot.expenses) {
        await insertMissingExpenseFromRecord(
          db: db,
          tripId: tripId,
          expRecord: expRecord,
          lastSyncedSnapshotTimes: lastSyncedSnapshotTimes,
        );
      }

      const resolver = ConflictResolver();
      for (final r in snapshot.recurringRules) {
        await SyncPlanSyncHelper.applyPlanEntity(
          db: db,
          resolver: resolver,
          lastSyncedTimes: lastSyncedSnapshotTimes,
          tripId: tripId,
          change: r,
        );
      }
      for (final c in snapshot.comments) {
        await SyncPlanSyncHelper.applyPlanEntity(
          db: db,
          resolver: resolver,
          lastSyncedTimes: lastSyncedSnapshotTimes,
          tripId: tripId,
          change: c,
        );
      }
      for (final i in snapshot.itineraryItems) {
        await SyncPlanSyncHelper.applyPlanEntity(
          db: db,
          resolver: resolver,
          lastSyncedTimes: lastSyncedSnapshotTimes,
          tripId: tripId,
          change: i,
        );
      }
      for (final p in snapshot.places) {
        await SyncPlanSyncHelper.applyPlanEntity(
          db: db,
          resolver: resolver,
          lastSyncedTimes: lastSyncedSnapshotTimes,
          tripId: tripId,
          change: p,
        );
      }
      for (final cl in snapshot.checklistItems) {
        await SyncPlanSyncHelper.applyPlanEntity(
          db: db,
          resolver: resolver,
          lastSyncedTimes: lastSyncedSnapshotTimes,
          tripId: tripId,
          change: cl,
        );
      }
      for (final bk in snapshot.bookings) {
        await SyncPlanSyncHelper.applyPlanEntity(
          db: db,
          resolver: resolver,
          lastSyncedTimes: lastSyncedSnapshotTimes,
          tripId: tripId,
          change: bk,
        );
      }
    });
  }

  static Future<bool> upsertTravelerFromRecord({
    required AppDatabase db,
    required String tripId,
    required SyncEntityRecord record,
  }) async {
    if (record.isDeleted) return false;
    final name = (record.data['name'] as String?)?.trim();
    if (name == null || name.isEmpty) return false;
    final upiVpa = record.data['upiVpa'] as String?;
    final phone = record.data['phone'] as String?;

    final existing = await (db.select(
      db.travelers,
    )..where((row) => row.id.equals(record.entityId))).getSingleOrNull();
    if (existing == null) {
      await db
          .into(db.travelers)
          .insert(
            TravelersCompanion(
              id: Value(record.entityId),
              tripId: Value(tripId),
              name: Value(name),
              upiVpa: Value(upiVpa),
              phone: Value(phone),
            ),
          );
      return true;
    }

    final needsUpi =
        (existing.upiVpa == null || existing.upiVpa!.isEmpty) &&
        upiVpa != null &&
        upiVpa.isNotEmpty;
    final needsPhone =
        (existing.phone == null || existing.phone!.isEmpty) &&
        phone != null &&
        phone.isNotEmpty;
    if (needsUpi || needsPhone || existing.name != name) {
      await (db.update(
        db.travelers,
      )..where((row) => row.id.equals(record.entityId))).write(
        TravelersCompanion(
          name: Value(name),
          upiVpa: needsUpi ? Value(upiVpa) : const Value.absent(),
          phone: needsPhone ? Value(phone) : const Value.absent(),
        ),
      );
      return true;
    }
    return false;
  }

  static Future<bool> insertMissingExpenseFromRecord({
    required AppDatabase db,
    required String tripId,
    required SyncEntityRecord expRecord,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
  }) async {
    final existingExp = await (db.select(
      db.expenses,
    )..where((row) => row.id.equals(expRecord.entityId))).getSingleOrNull();
    if (existingExp != null) return false;

    final expData = expRecord.data;
    await db
        .into(db.expenses)
        .insert(
          ExpensesCompanion(
            id: Value(expRecord.entityId),
            tripId: Value(tripId),
            description: Value(expData['description'] as String),
            amountPaise: Value(expData['amountPaise'] as int),
            category: Value(expData['category'] as String),
            paidBy: Value(expData['paidBy'] as String),
            source: Value(expData['source'] as String? ?? 'manual'),
            confirmed: Value(expData['confirmed'] as bool? ?? true),
            upiTxnId: Value(expData['upiTxnId'] as String?),
            notes: Value(expData['notes'] as String?),
            tagsJson: Value(
              DriftExpenseRepository.encodeTags(
                (expData['tags'] as List? ?? const []).map((e) => e.toString()),
              ),
            ),
            originalCurrency: Value(expData['originalCurrency'] as String?),
            originalAmountPaise: Value(expData['originalAmountPaise'] as int?),
            exchangeRate: Value((expData['exchangeRate'] as num?)?.toDouble()),
            isPersonal: Value(expData['isPersonal'] as bool? ?? false),
            createdAt: Value(DateTime.parse(expData['createdAt'] as String)),
          ),
        );

    final rawSplits = (expData['splits'] as List? ?? const [])
        .whereType<Map<dynamic, dynamic>>()
        .map((s) => Map<String, dynamic>.from(s))
        .toList();
    final reconciledSplits = ConflictResolver.reconcileExpenseSplits(
      amountPaise: expData['amountPaise'] as int,
      paidByTravelerId: expData['paidBy'] as String,
      splits: rawSplits,
    );
    for (final splitMap in reconciledSplits) {
      await db
          .into(db.expenseSplits)
          .insertOnConflictUpdate(
            ExpenseSplitsCompanion(
              expenseId: Value(expRecord.entityId),
              travelerId: Value(splitMap['travelerId'] as String),
              sharePaise: Value(splitMap['sharePaise'] as int),
            ),
          );
    }
    lastSyncedSnapshotTimes[expRecord.entityId] = expRecord.updatedAt;
    return true;
  }

  static Future<TripWithDetails> loadJoinedTripDetails({
    required AppDatabase db,
    required RemoteTripSnapshot snapshot,
  }) async {
    final tripId = snapshot.trip.tripId;
    final tripRow = await (db.select(
      db.trips,
    )..where((t) => t.id.equals(tripId))).getSingleOrNull();
    if (tripRow != null) {
      final travs = await (db.select(
        db.travelers,
      )..where((t) => t.tripId.equals(tripId))).get();
      final allocs = await (db.select(
        db.categoryAllocations,
      )..where((c) => c.tripId.equals(tripId))).get();
      final exps = await (db.select(
        db.expenses,
      )..where((e) => e.tripId.equals(tripId))).get();
      final spent = exps
          .where((e) => e.confirmed && e.source != 'settlement')
          .fold<int>(0, (s, e) => s + e.amountPaise);
      return TripWithDetails(
        id: tripRow.id,
        name: tripRow.name,
        totalBudgetPaise: tripRow.totalBudgetPaise,
        days: tripRow.days,
        currency: tripRow.currency,
        createdAt: tripRow.createdAt,
        destination: tripRow.destination,
        status: tripRow.status,
        startDate: tripRow.startDate,
        endDate: tripRow.endDate,
        emergencyNotes: tripRow.emergencyNotes,
        travelers: travs
            .map(
              (t) => Traveler(
                id: t.id,
                tripId: t.tripId,
                name: t.name,
                upiVpa: t.upiVpa,
                avatarPath: t.avatarPath,
                phone: t.phone,
              ),
            )
            .toList(),
        categoryAllocations: {for (final a in allocs) a.category: a.percent},
        totalSpentPaise: spent,
      );
    }

    final tripData = snapshot.trip.data;
    final travelers = snapshot.travelers
        .map(
          (t) => Traveler(
            id: t.entityId,
            tripId: tripId,
            name: t.data['name'] as String,
            upiVpa: t.data['upiVpa'] as String?,
          ),
        )
        .toList();

    final allocations = <String, int>{};
    final rawAlloc = tripData['categoryAllocations'] as Map?;
    if (rawAlloc != null) {
      for (final entry in rawAlloc.entries) {
        allocations[entry.key.toString()] = entry.value as int;
      }
    }

    int totalSpent = 0;
    for (final exp in snapshot.expenses) {
      totalSpent += exp.data['amountPaise'] as int? ?? 0;
    }

    return TripWithDetails(
      id: tripId,
      name: tripData['name'] as String,
      totalBudgetPaise: tripData['totalBudgetPaise'] as int,
      days: tripData['days'] as int,
      currency: tripData['currency'] as String? ?? 'INR',
      createdAt: DateTime.parse(tripData['createdAt'] as String),
      travelers: travelers,
      categoryAllocations: allocations,
      totalSpentPaise: totalSpent,
    );
  }
}
