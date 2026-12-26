import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/categories.dart';
import '../../../data/local/app_database.dart' hide Traveler;
import '../domain/trip_model.dart';

/// Duplicates a trip's blueprint (budget splits, travelers, itinerary, places,
/// and unchecked checklist items) into a fresh active trip with zero expenses.
abstract final class TripCloneService {
  static Future<String> cloneTripAsTemplate({
    required AppDatabase db,
    required TripWithDetails source,
    String? newName,
    bool includeTravelers = true,
    bool includeItinerary = true,
    bool includePlaces = true,
    bool includeChecklist = true,
    Uuid uuid = const Uuid(),
  }) async {
    final newTripId = uuid.v4();
    final now = DateTime.now();
    final trimmedName = newName?.trim();
    final effectiveName = (trimmedName != null && trimmedName.isNotEmpty)
        ? trimmedName
        : '${source.name} (Copy)';

    await db.transaction(() async {
      await db.into(db.trips).insert(
            TripsCompanion.insert(
              id: newTripId,
              name: effectiveName,
              totalBudgetPaise: source.totalBudgetPaise,
              days: source.days,
              currency: Value(source.currency),
              createdAt: now,
              destination: Value(source.destination),
              status: const Value('active'),
              emergencyNotes: Value(source.emergencyNotes),
            ),
          );

      final oldToNewTravelerId = <String, String>{};
      if (includeTravelers && source.travelers.isNotEmpty) {
        for (final t in source.travelers) {
          final newTid = uuid.v4();
          oldToNewTravelerId[t.id] = newTid;
          await db.into(db.travelers).insert(
                TravelersCompanion.insert(
                  id: newTid,
                  tripId: newTripId,
                  name: t.name,
                  upiVpa: Value(t.upiVpa),
                  phone: Value(t.phone),
                ),
              );
        }
      } else {
        await db.into(db.travelers).insert(
              TravelersCompanion.insert(
                id: uuid.v4(),
                tripId: newTripId,
                name: 'You',
              ),
            );
      }

      final allocs = source.categoryAllocations.isNotEmpty
          ? source.categoryAllocations
          : TripCategory.defaultPercentages;
      for (final entry in allocs.entries) {
        await db.into(db.categoryAllocations).insert(
              CategoryAllocationsCompanion.insert(
                tripId: newTripId,
                category: entry.key,
                percent: entry.value,
              ),
            );
      }

      if (includeItinerary) {
        final items = await (db.select(db.itineraryItems)
              ..where((i) => i.tripId.equals(source.id)))
            .get();
        for (final item in items) {
          await db.into(db.itineraryItems).insert(
                ItineraryItemsCompanion.insert(
                  id: uuid.v4(),
                  tripId: newTripId,
                  dayNumber: item.dayNumber,
                  title: item.title,
                  location: Value(item.location),
                  timeSlot: Value(item.timeSlot),
                  startTimeMinutes: Value(item.startTimeMinutes),
                  category: Value(item.category),
                  estimatedCostPaise: Value(item.estimatedCostPaise),
                  notes: Value(item.notes),
                  isCompleted: const Value(false),
                  sortOrder: Value(item.sortOrder),
                  createdAt: now,
                ),
              );
        }
      }

      if (includePlaces) {
        final places = await (db.select(db.tripPlaces)
              ..where((p) => p.tripId.equals(source.id)))
            .get();
        for (final place in places) {
          await db.into(db.tripPlaces).insert(
                TripPlacesCompanion.insert(
                  id: uuid.v4(),
                  tripId: newTripId,
                  name: place.name,
                  category: Value(place.category),
                  latitude: place.latitude,
                  longitude: place.longitude,
                  addressNote: Value(place.addressNote),
                  dayNumber: Value(place.dayNumber),
                  visited: const Value(false),
                  createdAt: now,
                ),
              );
        }
      }

      if (includeChecklist) {
        final checklist = await (db.select(db.tripChecklistItems)
              ..where((c) => c.tripId.equals(source.id)))
            .get();
        for (final c in checklist) {
          final remappedOwner = c.assignedTravelerId != null
              ? oldToNewTravelerId[c.assignedTravelerId!]
              : null;
          await db.into(db.tripChecklistItems).insert(
                TripChecklistItemsCompanion.insert(
                  id: uuid.v4(),
                  tripId: newTripId,
                  title: c.title,
                  section: Value(c.section),
                  category: Value(c.category),
                  assignedTravelerId: Value(remappedOwner),
                  isShared: Value(c.isShared),
                  isDone: const Value(false),
                  sortOrder: Value(c.sortOrder),
                  createdAt: now,
                ),
              );
        }
      }
    });

    return newTripId;
  }
}
