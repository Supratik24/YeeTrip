import 'package:drift/drift.dart';

import '../../data/local/app_database.dart' hide Traveler;
import '../../data/repositories/expense_repository.dart';
import 'conflict_resolver.dart';
import 'sync_models.dart';
import 'sync_trip_loader.dart';

/// Applies remote entity deltas to local SQLite tables using [ConflictResolver].
abstract final class SyncConflictApplier {
  static Future<(int pulledCount, int pullConflicts)> applyRemoteChangesToLocalDb({
    required AppDatabase db,
    required ConflictResolver resolver,
    required Map<String, DateTime> lastSyncedSnapshotTimes,
    required String tripId,
    required List<SyncEntityRecord> remoteChanges,
    required Set<String> deletedIds,
  }) async {
    int pulledCount = 0;
    int pullConflicts = 0;

    // Apply travelers before expenses so FK/display references exist locally.
    final sorted = List<SyncEntityRecord>.from(remoteChanges)
      ..sort((a, b) {
        int rank(SyncEntityType t) => switch (t) {
              SyncEntityType.trip => 0,
              SyncEntityType.traveler => 1,
              SyncEntityType.categoryAllocation => 2,
              SyncEntityType.expense => 3,
            };
        return rank(a.entityType).compareTo(rank(b.entityType));
      });

    for (final change in sorted) {
      if (change.entityType == SyncEntityType.traveler) {
        if (await SyncTripLoader.upsertTravelerFromRecord(
          db: db,
          tripId: tripId,
          record: change,
        )) {
          pulledCount++;
        }
      } else if (change.entityType == SyncEntityType.expense) {
        if (deletedIds.contains(change.entityId)) continue;

        if (change.isDeleted) {
          final existing = await (db.select(db.expenses)
                ..where((e) => e.id.equals(change.entityId)))
              .getSingleOrNull();
          if (existing != null) {
            await (db.delete(db.expenses)
                  ..where((e) => e.id.equals(change.entityId)))
                .go();
            pulledCount++;
          }
        } else {
          final existing = await (db.select(db.expenses)
                ..where((e) => e.id.equals(change.entityId)))
              .getSingleOrNull();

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
            final localUpdated =
                lastSyncedSnapshotTimes[existing.id] ?? existing.createdAt.toUtc();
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
                'notes': existing.notes,
              },
            );

            // Avoid spurious re-writes on polling when key fields match and
            // remote timestamp is not newer.
            final isIdenticalCore =
                existing.description == (expData['description'] as String) &&
                    existing.amountPaise == (expData['amountPaise'] as int) &&
                    existing.category == (expData['category'] as String) &&
                    existing.paidBy == (expData['paidBy'] as String) &&
                    existing.notes == (expData['notes'] as String?);
            if (isIdenticalCore) continue;

            final winner = resolver.resolveWinner(
              local: localRecord,
              remote: change,
            );

            if (winner == ConflictWinner.remote) {
              await (db.update(db.expenses)
                    ..where((e) => e.id.equals(change.entityId)))
                  .write(
                ExpensesCompanion(
                  description: Value(expData['description'] as String),
                  amountPaise: Value(expData['amountPaise'] as int),
                  category: Value(expData['category'] as String),
                  paidBy: Value(expData['paidBy'] as String),
                  notes: Value(expData['notes'] as String?),
                  tagsJson: expData['tags'] is List
                      ? Value(
                          DriftExpenseRepository.encodeTags(
                            (expData['tags'] as List)
                                .map((e) => e.toString()),
                          ),
                        )
                      : const Value.absent(),
                  originalCurrency:
                      Value(expData['originalCurrency'] as String?),
                  originalAmountPaise:
                      Value(expData['originalAmountPaise'] as int?),
                  exchangeRate: Value(
                    (expData['exchangeRate'] as num?)?.toDouble(),
                  ),
                ),
              );

              await (db.delete(db.expenseSplits)
                    ..where((s) => s.expenseId.equals(change.entityId)))
                  .go();

              final rawSplits = expData['splits'] as List? ?? [];
              for (final s in rawSplits) {
                final splitMap = Map<String, dynamic>.from(s as Map);
                await db.into(db.expenseSplits).insertOnConflictUpdate(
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
        final existingTrip = await (db.select(db.trips)
              ..where((t) => t.id.equals(tripId)))
            .getSingleOrNull();
        if (existingTrip != null &&
            (existingTrip.name != (tripData['name'] as String) ||
                existingTrip.totalBudgetPaise !=
                    (tripData['totalBudgetPaise'] as int) ||
                existingTrip.days != (tripData['days'] as int))) {
          await (db.update(db.trips)..where((t) => t.id.equals(tripId))).write(
            TripsCompanion(
              name: Value(tripData['name'] as String),
              totalBudgetPaise: Value(tripData['totalBudgetPaise'] as int),
              days: Value(tripData['days'] as int),
            ),
          );
          pulledCount++;
        }
      }
    }

    if (pulledCount > 0) {
      db.notifyUpdates({
        TableUpdate.onTable(db.trips, kind: UpdateKind.update),
        TableUpdate.onTable(db.expenses, kind: UpdateKind.update),
      });
    }

    return (pulledCount, pullConflicts);
  }
}
