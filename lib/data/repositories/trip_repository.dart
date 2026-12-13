import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/categories.dart';
import '../../core/sync/sync_models.dart';
import '../../features/trips/domain/trip_model.dart';
import '../local/app_database.dart' hide Traveler;

/// Clean interface for Trip data operations.
/// UI never talks to drift directly; it accesses data through this interface.
abstract class TripRepository {
  Future<List<TripWithDetails>> getTrips();
  Stream<List<TripWithDetails>> watchTrips();
  Future<TripWithDetails?> getTripById(String id);
  Stream<TripWithDetails?> watchTripById(String id);
  Future<String> createTrip({
    required String name,
    required int totalBudgetPaise,
    required int days,
    required List<String> travelerNames,
    Map<String, int>? allocations,
    String? destination,
    String? coverPhotoPath,
    String? status,
    DateTime? startDate,
    DateTime? endDate,
    Map<String, String>? travelerPhones,
    String currency = 'INR',
  });
  Future<void> deleteTrip(String tripId);
  Future<void> updateCategoryAllocations(
    String tripId,
    Map<String, int> allocations,
  );
  Future<void> updateTripDetails({
    required String tripId,
    required String name,
    required int totalBudgetPaise,
    required int days,
    String? destination,
    bool clearDestination = false,
    String? coverPhotoPath,
    bool clearCoverPhoto = false,
    String? status,
    DateTime? startDate,
    DateTime? endDate,
    bool clearDates = false,
    String? currency,
    String? emergencyNotes,
    bool clearEmergencyNotes = false,
  });
  Future<String> addTraveler({
    required String tripId,
    required String name,
    String? upiVpa,
    String? avatarPath,
    String? phone,
  });
  Future<void> updateTraveler({
    required String travelerId,
    required String name,
    String? upiVpa,
    String? avatarPath,
    bool clearAvatarPath = false,
    String? phone,
  });
  Future<bool> canDeleteTraveler(String travelerId);
  Future<void> deleteTraveler(String travelerId);
}

/// Drift implementation of [TripRepository].
class DriftTripRepository implements TripRepository {
  final AppDatabase _db;
  final Uuid _uuid;
  final SyncEntityMutationHook? _onTripMutated;

  DriftTripRepository(
    this._db, [
    Uuid? uuid,
    this._onTripMutated,
  ]) : _uuid = uuid ?? const Uuid();

  @override
  Future<List<TripWithDetails>> getTrips() async {
    final tripRows = await (_db.select(_db.trips)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();

    final List<TripWithDetails> result = [];
    for (final row in tripRows) {
      final details = await _loadTripDetails(row);
      result.add(details);
    }
    return result;
  }

  @override
  Stream<List<TripWithDetails>> watchTrips() {
    return (_db.select(_db.trips)
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .watch()
        .asyncMap((rows) async {
      final List<TripWithDetails> result = [];
      for (final row in rows) {
        final details = await _loadTripDetails(row);
        result.add(details);
      }
      return result;
    });
  }

  @override
  Future<TripWithDetails?> getTripById(String id) async {
    final tripRow = await (_db.select(_db.trips)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();

    if (tripRow == null) return null;
    return _loadTripDetails(tripRow);
  }

  @override
  Stream<TripWithDetails?> watchTripById(String id) {
    return (_db.select(_db.trips)..where((t) => t.id.equals(id)))
        .watchSingleOrNull()
        .asyncMap((row) async {
      if (row == null) return null;
      return _loadTripDetails(row);
    });
  }

  @override
  Future<String> createTrip({
    required String name,
    required int totalBudgetPaise,
    required int days,
    required List<String> travelerNames,
    Map<String, int>? allocations,
    String? destination,
    String? coverPhotoPath,
    String? status,
    DateTime? startDate,
    DateTime? endDate,
    Map<String, String>? travelerPhones,
    String currency = 'INR',
  }) async {
    final tripId = _uuid.v4();
    final now = DateTime.now();

    await _db.transaction(() async {
      // 1. Insert Trip
      await _db.into(_db.trips).insert(
            TripsCompanion.insert(
              id: tripId,
              name: name.trim(),
              totalBudgetPaise: totalBudgetPaise,
              days: days,
              currency: Value(currency.toUpperCase()),
              createdAt: now,
              destination: Value(destination),
              coverPhotoPath: Value(coverPhotoPath),
              status: Value(status ?? 'active'),
              startDate: Value(startDate),
              endDate: Value(endDate),
            ),
          );

      // 2. Insert Travelers
      for (final travelerName in travelerNames) {
        final trimmedName = travelerName.trim();
        final travelerId = _uuid.v4();
        final phone = travelerPhones?[trimmedName]?.trim();
        await _db.into(_db.travelers).insert(
              TravelersCompanion.insert(
                id: travelerId,
                tripId: tripId,
                name: trimmedName,
                phone: Value(phone != null && phone.isNotEmpty ? phone : null),
              ),
            );
      }

      // 3. Insert Category Allocations
      final effectiveAllocations = allocations ?? TripCategory.defaultPercentages;
      for (final entry in effectiveAllocations.entries) {
        await _db.into(_db.categoryAllocations).insert(
              CategoryAllocationsCompanion.insert(
                tripId: tripId,
                category: entry.key,
                percent: entry.value,
              ),
            );
      }
    });

    return tripId;
  }

  @override
  Future<void> deleteTrip(String tripId) async {
    // Foreign keys with cascade delete are configured, so deleting the trip
    // deletes its travelers, category allocations, expenses, splits, itinerary, and comments.
    await (_db.delete(_db.trips)..where((t) => t.id.equals(tripId))).go();
    await _onTripMutated?.call(
      tripId: tripId,
      entityType: SyncEntityType.trip,
      entityId: tripId,
      isDelete: true,
    );
  }

  @override
  Future<void> updateCategoryAllocations(
    String tripId,
    Map<String, int> allocations,
  ) async {
    await _db.transaction(() async {
      await (_db.delete(_db.categoryAllocations)
            ..where((a) => a.tripId.equals(tripId)))
          .go();

      for (final entry in allocations.entries) {
        await _db.into(_db.categoryAllocations).insert(
              CategoryAllocationsCompanion.insert(
                tripId: tripId,
                category: entry.key,
                percent: entry.value,
              ),
            );
      }
    });
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
    await _onTripMutated?.call(
      tripId: tripId,
      entityType: SyncEntityType.categoryAllocation,
      entityId: '${tripId}_allocations',
      isDelete: false,
      data: {
        'categoryAllocations': Map<String, int>.from(allocations),
      },
    );
  }

  @override
  Future<void> updateTripDetails({
    required String tripId,
    required String name,
    required int totalBudgetPaise,
    required int days,
    String? destination,
    bool clearDestination = false,
    String? coverPhotoPath,
    bool clearCoverPhoto = false,
    String? status,
    DateTime? startDate,
    DateTime? endDate,
    bool clearDates = false,
    String? currency,
    String? emergencyNotes,
    bool clearEmergencyNotes = false,
  }) async {
    final trimmedEmergency = emergencyNotes?.trim();
    await (_db.update(_db.trips)..where((t) => t.id.equals(tripId))).write(
      TripsCompanion(
        name: Value(name.trim()),
        totalBudgetPaise: Value(totalBudgetPaise),
        days: Value(days),
        currency: currency != null
            ? Value(currency.trim().toUpperCase())
            : const Value.absent(),
        destination: clearDestination
            ? const Value(null)
            : (destination != null ? Value(destination.trim()) : const Value.absent()),
        coverPhotoPath: clearCoverPhoto
            ? const Value(null)
            : (coverPhotoPath != null ? Value(coverPhotoPath) : const Value.absent()),
        status: status != null ? Value(status) : const Value.absent(),
        startDate: clearDates
            ? const Value(null)
            : (startDate != null ? Value(startDate) : const Value.absent()),
        endDate: clearDates
            ? const Value(null)
            : (endDate != null ? Value(endDate) : const Value.absent()),
        emergencyNotes: clearEmergencyNotes
            ? const Value(null)
            : (trimmedEmergency != null
                ? Value(trimmedEmergency.isNotEmpty ? trimmedEmergency : null)
                : const Value.absent()),
      ),
    );
    if (_onTripMutated != null) {
      final updated = await (_db.select(_db.trips)
            ..where((t) => t.id.equals(tripId)))
          .getSingleOrNull();
      if (updated != null) {
        final allocRows = await (_db.select(_db.categoryAllocations)
              ..where((c) => c.tripId.equals(tripId)))
            .get();
        await _onTripMutated(
          tripId: tripId,
          entityType: SyncEntityType.trip,
          entityId: tripId,
          isDelete: false,
          data: {
            'name': updated.name,
            'totalBudgetPaise': updated.totalBudgetPaise,
            'days': updated.days,
            'currency': updated.currency,
            'createdAt': updated.createdAt.toUtc().toIso8601String(),
            if (updated.destination != null) 'destination': updated.destination,
            'status': updated.status,
            if (updated.startDate != null)
              'startDate': updated.startDate!.toUtc().toIso8601String(),
            if (updated.endDate != null)
              'endDate': updated.endDate!.toUtc().toIso8601String(),
            if (updated.emergencyNotes != null)
              'emergencyNotes': updated.emergencyNotes,
            'categoryAllocations': {
              for (final a in allocRows) a.category: a.percent,
            },
          },
        );
      }
    }
  }

  @override
  Future<String> addTraveler({
    required String tripId,
    required String name,
    String? upiVpa,
    String? avatarPath,
    String? phone,
  }) async {
    final travelerId = _uuid.v4();
    final effectiveVpa = upiVpa?.trim();
    final effectivePhone = phone?.trim();
    await _db.into(_db.travelers).insert(
          TravelersCompanion.insert(
            id: travelerId,
            tripId: tripId,
            name: name.trim(),
            upiVpa: Value(
              effectiveVpa != null && effectiveVpa.isNotEmpty
                  ? effectiveVpa
                  : null,
            ),
            avatarPath: Value(avatarPath),
            phone: Value(
              effectivePhone != null && effectivePhone.isNotEmpty
                  ? effectivePhone
                  : null,
            ),
          ),
        );
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
    await _onTripMutated?.call(
      tripId: tripId,
      entityType: SyncEntityType.traveler,
      entityId: travelerId,
      isDelete: false,
      data: {
        'name': name.trim(),
        if (effectiveVpa != null && effectiveVpa.isNotEmpty)
          'upiVpa': effectiveVpa,
        if (effectivePhone != null && effectivePhone.isNotEmpty)
          'phone': effectivePhone,
      },
    );
    return travelerId;
  }

  @override
  Future<void> updateTraveler({
    required String travelerId,
    required String name,
    String? upiVpa,
    String? avatarPath,
    bool clearAvatarPath = false,
    String? phone,
  }) async {
    final effectiveVpa = upiVpa?.trim();
    final effectivePhone = phone?.trim();
    await (_db.update(_db.travelers)..where((t) => t.id.equals(travelerId))).write(
      TravelersCompanion(
        name: Value(name.trim()),
        upiVpa: Value(
          effectiveVpa != null && effectiveVpa.isNotEmpty ? effectiveVpa : null,
        ),
        avatarPath: clearAvatarPath
            ? const Value(null)
            : (avatarPath != null ? Value(avatarPath) : const Value.absent()),
        phone: effectivePhone != null
            ? Value(effectivePhone.isNotEmpty ? effectivePhone : null)
            : const Value.absent(),
      ),
    );
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
    if (_onTripMutated != null) {
      final row = await (_db.select(_db.travelers)
            ..where((t) => t.id.equals(travelerId)))
          .getSingleOrNull();
      if (row != null) {
        await _onTripMutated(
          tripId: row.tripId,
          entityType: SyncEntityType.traveler,
          entityId: travelerId,
          isDelete: false,
          data: {
            'name': row.name,
            if (row.upiVpa != null) 'upiVpa': row.upiVpa,
            if (row.phone != null) 'phone': row.phone,
          },
        );
      }
    }
  }

  @override
  Future<bool> canDeleteTraveler(String travelerId) async {
    // Check if traveler paid for any expenses
    final paidExpenses = await (_db.select(_db.expenses)
          ..where((e) => e.paidBy.equals(travelerId)))
        .get();
    if (paidExpenses.isNotEmpty) return false;

    // Check if traveler is allocated a positive share in any split
    final splits = await (_db.select(_db.expenseSplits)
          ..where((s) =>
              s.travelerId.equals(travelerId) &
              s.sharePaise.isBiggerThanValue(0)))
        .get();
    if (splits.isNotEmpty) return false;

    return true;
  }

  @override
  Future<void> deleteTraveler(String travelerId) async {
    final canDelete = await canDeleteTraveler(travelerId);
    if (!canDelete) {
      throw StateError(
        'Cannot remove a traveler with logged expenses or split shares.',
      );
    }
    final existing = _onTripMutated != null
        ? await (_db.select(_db.travelers)
              ..where((t) => t.id.equals(travelerId)))
            .getSingleOrNull()
        : null;
    await (_db.delete(_db.travelers)..where((t) => t.id.equals(travelerId))).go();
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
    if (existing != null) {
      await _onTripMutated?.call(
        tripId: existing.tripId,
        entityType: SyncEntityType.traveler,
        entityId: travelerId,
        isDelete: true,
        data: {'name': existing.name},
      );
    }
  }

  Future<TripWithDetails> _loadTripDetails(Trip row) async {
    // Fetch travelers
    final travelerRows = await (_db.select(_db.travelers)
          ..where((t) => t.tripId.equals(row.id)))
        .get();

    final travelers = travelerRows
        .map((t) => Traveler(
              id: t.id,
              tripId: t.tripId,
              name: t.name,
              upiVpa: t.upiVpa,
              avatarPath: t.avatarPath,
              phone: t.phone,
            ))
        .toList();

    // Fetch allocations
    final allocationRows = await (_db.select(_db.categoryAllocations)
          ..where((a) => a.tripId.equals(row.id)))
        .get();

    final allocations = {
      for (final a in allocationRows) a.category: a.percent,
    };

    // Calculate total spent from confirmed expenses (exclude settlements)
    final expenseRows = await (_db.select(_db.expenses)
          ..where((e) =>
              e.tripId.equals(row.id) &
              e.confirmed.equals(true) &
              e.source.equals('settlement').not()))
        .get();

    final totalSpentPaise = expenseRows.fold<int>(
      0,
      (sum, e) => sum + e.amountPaise,
    );

    // Load itinerary summary
    final itineraryRows = await (_db.select(_db.itineraryItems)
          ..where((i) => i.tripId.equals(row.id))
          ..orderBy([
            (i) => OrderingTerm.asc(i.dayNumber),
            (i) => OrderingTerm.asc(i.startTimeMinutes),
            (i) => OrderingTerm.asc(i.sortOrder),
          ]))
        .get();

    final itineraryTotalCount = itineraryRows.length;
    final itineraryCompletedCount =
        itineraryRows.where((i) => i.isCompleted).length;
    String? nextItineraryTitle;
    for (final item in itineraryRows) {
      if (!item.isCompleted) {
        nextItineraryTitle = 'Day ${item.dayNumber}: ${item.title}';
        break;
      }
    }

    // Load gallery photo, place pin, and recurring expense counts
    final photoRows = await (_db.select(_db.tripPhotos)
          ..where((p) => p.tripId.equals(row.id)))
        .get();
    final placeRows = await (_db.select(_db.tripPlaces)
          ..where((p) => p.tripId.equals(row.id)))
        .get();
    final recurringRows = await (_db.select(_db.recurringExpenses)
          ..where((r) => r.tripId.equals(row.id) & r.isActive.equals(true)))
        .get();
    final checklistRows = await (_db.select(_db.tripChecklistItems)
          ..where((c) => c.tripId.equals(row.id)))
        .get();
    final bookingRows = await (_db.select(_db.tripBookings)
          ..where((b) => b.tripId.equals(row.id)))
        .get();

    return TripWithDetails(
      id: row.id,
      name: row.name,
      totalBudgetPaise: row.totalBudgetPaise,
      days: row.days,
      currency: row.currency,
      createdAt: row.createdAt,
      travelers: travelers,
      categoryAllocations: allocations,
      totalSpentPaise: totalSpentPaise,
      destination: row.destination,
      coverPhotoPath: row.coverPhotoPath,
      status: row.status,
      startDate: row.startDate,
      endDate: row.endDate,
      emergencyNotes: row.emergencyNotes,
      itineraryTotalCount: itineraryTotalCount,
      itineraryCompletedCount: itineraryCompletedCount,
      nextItineraryTitle: nextItineraryTitle,
      photoCount: photoRows.length,
      placeCount: placeRows.length,
      recurringCount: recurringRows.length,
      checklistTotalCount: checklistRows.length,
      checklistDoneCount: checklistRows.where((c) => c.isDone).length,
      bookingCount: bookingRows.length,
    );
  }
}
