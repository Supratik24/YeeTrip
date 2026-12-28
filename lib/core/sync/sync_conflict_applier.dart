import 'dart:convert';

import 'package:drift/drift.dart';

import '../../data/local/app_database.dart' hide Traveler;
import '../../data/repositories/expense_repository.dart';
import 'conflict_resolver.dart';
import 'sync_clock.dart';
import 'sync_models.dart';
import 'sync_plan_sync_helper.dart';
import 'sync_trip_loader.dart';

/// Applies remote entity deltas to local SQLite tables using [ConflictResolver].
abstract final class SyncConflictApplier {
  static Future<(int pulledCount, int pullConflicts)>
  applyRemoteChangesToLocalDb({
    required AppDatabase db,
    required ConflictResolver resolver,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
    required String tripId,
    required List<SyncEntityRecord> remoteChanges,
    required Set<String> deletedIds,
  }) async {
    int pulledCount = 0;
    int pullConflicts = 0;

    // Apply parent entities before children so FK/display references exist locally.
    final sorted = List<SyncEntityRecord>.from(remoteChanges)
      ..sort((a, b) {
        int rank(SyncEntityType t) => switch (t) {
          SyncEntityType.trip => 0,
          SyncEntityType.categoryAllocation => 1,
          SyncEntityType.traveler => 2,
          SyncEntityType.expense => 3,
          SyncEntityType.recurringRule => 4,
          SyncEntityType.expenseComment => 5,
          SyncEntityType.itineraryItem => 6,
          SyncEntityType.tripPlace => 7,
          SyncEntityType.checklistItem => 8,
          SyncEntityType.tripBooking => 9,
        };
        return rank(a.entityType).compareTo(rank(b.entityType));
      });

    for (final change in sorted) {
      SyncClock.instance.observe(change.updatedAt);
      if (change.entityType == SyncEntityType.traveler) {
        if (deletedIds.contains(change.entityId)) continue;
        if (change.isDeleted) {
          final hasPaid = await (db.select(
            db.expenses,
          )..where((e) => e.paidBy.equals(change.entityId))).get();
          final hasSplits =
              await (db.select(db.expenseSplits)..where(
                    (s) =>
                        s.travelerId.equals(change.entityId) &
                        s.sharePaise.isBiggerThanValue(0),
                  ))
                  .get();
          if (hasPaid.isEmpty && hasSplits.isEmpty) {
            final removed = await (db.delete(
              db.travelers,
            )..where((t) => t.id.equals(change.entityId))).go();
            if (removed > 0) pulledCount++;
          }
        } else if (await SyncTripLoader.upsertTravelerFromRecord(
          db: db,
          tripId: tripId,
          record: change,
        )) {
          pulledCount++;
        }
      } else if (change.entityType == SyncEntityType.expense) {
        if (deletedIds.contains(change.entityId)) continue;

        if (change.isDeleted) {
          final existing = await (db.select(
            db.expenses,
          )..where((e) => e.id.equals(change.entityId))).getSingleOrNull();
          if (existing != null) {
            await (db.delete(
              db.expenses,
            )..where((e) => e.id.equals(change.entityId))).go();
            pulledCount++;
          }
        } else {
          final existing = await (db.select(
            db.expenses,
          )..where((e) => e.id.equals(change.entityId))).getSingleOrNull();

          final expData = change.data;
          if (existing == null) {
            await SyncTripLoader.insertMissingExpenseFromRecord(
              db: db,
              tripId: tripId,
              expRecord: change,
              lastSyncedSnapshotTimes: lastSyncedSnapshotTimes,
            );
            pulledCount++;
          } else {
            final existingSplits = await (db.select(
              db.expenseSplits,
            )..where((s) => s.expenseId.equals(existing.id))).get();
            final localSplitsMap = <String, int>{
              for (final s in existingSplits) s.travelerId: s.sharePaise,
            };
            final remoteRawSplits = (expData['splits'] as List? ?? const [])
                .whereType<Map<dynamic, dynamic>>()
                .map((s) => Map<String, dynamic>.from(s))
                .toList();
            final reconciledRemoteSplits =
                ConflictResolver.reconcileExpenseSplits(
                  amountPaise: expData['amountPaise'] as int,
                  paidByTravelerId: expData['paidBy'] as String,
                  splits: remoteRawSplits,
                );
            final remoteSplitsMap = <String, int>{
              for (final s in reconciledRemoteSplits)
                s['travelerId'] as String: s['sharePaise'] as int,
            };
            final localTags = DriftExpenseRepository.decodeTags(
              existing.tagsJson,
            );
            final remoteTags = DriftExpenseRepository.normalizeTags(
              (expData['tags'] as List? ?? const []).map((e) => e.toString()),
            );

            final localUpdated =
                lastSyncedSnapshotTimes[existing.id] ??
                existing.createdAt.toUtc();
            final localRecord = SyncEntityRecord(
              entityId: existing.id,
              entityType: SyncEntityType.expense,
              tripId: tripId,
              version: 1,
              updatedAt: localUpdated,
              data: {
                'description': existing.description,
                'amountPaise': existing.amountPaise,
                'category': existing.category,
                'paidBy': existing.paidBy,
                'confirmed': existing.confirmed,
                'upiTxnId': existing.upiTxnId,
                'notes': existing.notes,
                'tags': localTags,
                'originalCurrency': existing.originalCurrency,
                'originalAmountPaise': existing.originalAmountPaise,
                'exchangeRate': existing.exchangeRate,
                'isPersonal': existing.isPersonal,
                'splits': existingSplits
                    .map(
                      (s) => {
                        'travelerId': s.travelerId,
                        'sharePaise': s.sharePaise,
                      },
                    )
                    .toList(),
              },
            );

            final isPersonal = expData['isPersonal'] as bool? ?? false;
            final remoteConfirmed = expData['confirmed'] as bool? ?? true;
            final remoteUpiTxn = expData['upiTxnId'] as String?;
            final remoteOrigCurrency = expData['originalCurrency'] as String?;
            final remoteOrigAmount = expData['originalAmountPaise'] as int?;
            final remoteExRate = (expData['exchangeRate'] as num?)?.toDouble();

            final splitsEqual =
                localSplitsMap.length == remoteSplitsMap.length &&
                localSplitsMap.entries.every(
                  (e) => remoteSplitsMap[e.key] == e.value,
                );
            final isIdenticalCore =
                existing.description == (expData['description'] as String) &&
                existing.amountPaise == (expData['amountPaise'] as int) &&
                existing.category == (expData['category'] as String) &&
                existing.paidBy == (expData['paidBy'] as String) &&
                existing.notes == (expData['notes'] as String?) &&
                existing.isPersonal == isPersonal &&
                existing.confirmed == remoteConfirmed &&
                existing.upiTxnId == remoteUpiTxn &&
                existing.originalCurrency == remoteOrigCurrency &&
                existing.originalAmountPaise == remoteOrigAmount &&
                existing.exchangeRate == remoteExRate &&
                jsonEncode(localTags) == jsonEncode(remoteTags) &&
                splitsEqual;
            if (isIdenticalCore) continue;

            final winner = resolver.resolveWinner(
              local: localRecord,
              remote: change,
            );

            if (winner == ConflictWinner.remote) {
              await (db.update(
                db.expenses,
              )..where((e) => e.id.equals(change.entityId))).write(
                ExpensesCompanion(
                  description: Value(expData['description'] as String),
                  amountPaise: Value(expData['amountPaise'] as int),
                  category: Value(expData['category'] as String),
                  paidBy: Value(expData['paidBy'] as String),
                  confirmed: Value(remoteConfirmed),
                  upiTxnId: Value(remoteUpiTxn),
                  notes: Value(expData['notes'] as String?),
                  tagsJson: expData['tags'] is List
                      ? Value(DriftExpenseRepository.encodeTags(remoteTags))
                      : const Value.absent(),
                  originalCurrency: Value(remoteOrigCurrency),
                  originalAmountPaise: Value(remoteOrigAmount),
                  exchangeRate: Value(remoteExRate),
                  isPersonal: Value(isPersonal),
                ),
              );

              await (db.delete(
                db.expenseSplits,
              )..where((s) => s.expenseId.equals(change.entityId))).go();

              for (final splitMap in reconciledRemoteSplits) {
                await db
                    .into(db.expenseSplits)
                    .insertOnConflictUpdate(
                      ExpenseSplitsCompanion(
                        expenseId: Value(change.entityId),
                        travelerId: Value(splitMap['travelerId'] as String),
                        sharePaise: Value(splitMap['sharePaise'] as int),
                      ),
                    );
              }
              lastSyncedSnapshotTimes[change.entityId] = change.updatedAt;
              pulledCount++;
            } else {
              pullConflicts++;
            }
          }
        }
      } else if (change.entityType == SyncEntityType.trip) {
        final tripData = change.data;
        final existingTrip = await (db.select(
          db.trips,
        )..where((t) => t.id.equals(tripId))).getSingleOrNull();
        if (existingTrip != null) {
          final nextName = (tripData['name'] as String?) ?? existingTrip.name;
          final nextBudget =
              (tripData['totalBudgetPaise'] as int?) ??
              existingTrip.totalBudgetPaise;
          final nextDays = (tripData['days'] as int?) ?? existingTrip.days;
          final nextCurrency =
              (tripData['currency'] as String?) ?? existingTrip.currency;
          final nextDest = tripData['destination'] as String?;
          final nextStatus =
              (tripData['status'] as String?) ?? existingTrip.status;
          final startStr = tripData['startDate'] as String?;
          final endStr = tripData['endDate'] as String?;
          final nextStart = startStr != null
              ? DateTime.tryParse(startStr)
              : existingTrip.startDate;
          final nextEnd = endStr != null
              ? DateTime.tryParse(endStr)
              : existingTrip.endDate;
          final nextEmergencyNotes = tripData['emergencyNotes'] as String?;

          final tripChanged =
              existingTrip.name != nextName ||
              existingTrip.totalBudgetPaise != nextBudget ||
              existingTrip.days != nextDays ||
              existingTrip.currency != nextCurrency ||
              existingTrip.destination != nextDest ||
              existingTrip.status != nextStatus ||
              existingTrip.startDate != nextStart ||
              existingTrip.endDate != nextEnd ||
              existingTrip.emergencyNotes != nextEmergencyNotes;

          if (tripChanged) {
            await (db.update(
              db.trips,
            )..where((t) => t.id.equals(tripId))).write(
              TripsCompanion(
                name: Value(nextName),
                totalBudgetPaise: Value(nextBudget),
                days: Value(nextDays),
                currency: Value(nextCurrency),
                destination: Value(nextDest),
                status: Value(nextStatus),
                startDate: Value(nextStart),
                endDate: Value(nextEnd),
                emergencyNotes: Value(nextEmergencyNotes),
              ),
            );
            pulledCount++;
          }

          final rawAlloc = tripData['categoryAllocations'] as Map?;
          if (rawAlloc != null && rawAlloc.isNotEmpty) {
            final parsedAlloc = <String, int>{
              for (final entry in rawAlloc.entries)
                if (entry.value is int)
                  entry.key.toString(): entry.value as int,
            };
            if (parsedAlloc.isNotEmpty) {
              final existingAllocRows = await (db.select(
                db.categoryAllocations,
              )..where((a) => a.tripId.equals(tripId))).get();
              final existingMap = {
                for (final a in existingAllocRows) a.category: a.percent,
              };
              final changedAlloc =
                  existingMap.length != parsedAlloc.length ||
                  parsedAlloc.entries.any((e) => existingMap[e.key] != e.value);
              if (changedAlloc) {
                await SyncPlanSyncHelper.applyAllocationsToDb(
                  db: db,
                  tripId: tripId,
                  allocations: parsedAlloc,
                );
                pulledCount++;
              }
            }
          }
        }
      } else if (change.entityType == SyncEntityType.categoryAllocation) {
        final rawAlloc = change.data['categoryAllocations'] as Map?;
        if (rawAlloc != null && rawAlloc.isNotEmpty) {
          final parsedAlloc = <String, int>{
            for (final entry in rawAlloc.entries)
              if (entry.value is int) entry.key.toString(): entry.value as int,
          };
          if (parsedAlloc.isNotEmpty) {
            await SyncPlanSyncHelper.applyAllocationsToDb(
              db: db,
              tripId: tripId,
              allocations: parsedAlloc,
            );
            pulledCount++;
          }
        }
      } else {
        if (deletedIds.contains(change.entityId)) continue;
        final res = await SyncPlanSyncHelper.applyPlanEntity(
          db: db,
          resolver: resolver,
          lastSyncedTimes: lastSyncedSnapshotTimes,
          tripId: tripId,
          change: change,
        );
        if (res.$1) pulledCount++;
        if (res.$2) pullConflicts++;
      }
    }

    if (pulledCount > 0) {
      db.notifyUpdates({
        TableUpdate.onTable(db.trips, kind: UpdateKind.update),
        TableUpdate.onTable(db.expenses, kind: UpdateKind.update),
        TableUpdate.onTable(db.itineraryItems, kind: UpdateKind.update),
        TableUpdate.onTable(db.tripPlaces, kind: UpdateKind.update),
        TableUpdate.onTable(db.expenseComments, kind: UpdateKind.update),
        TableUpdate.onTable(db.recurringExpenses, kind: UpdateKind.update),
        TableUpdate.onTable(db.tripChecklistItems, kind: UpdateKind.update),
        TableUpdate.onTable(db.tripBookings, kind: UpdateKind.update),
      });
    }

    return (pulledCount, pullConflicts);
  }
}
