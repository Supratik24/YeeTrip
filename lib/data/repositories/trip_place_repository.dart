import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../features/places/domain/trip_place_model.dart';
import '../local/app_database.dart';

/// Interface for managing offline saved trip place pins.
abstract class TripPlaceRepository {
  Future<List<TripPlaceModel>> getPlaces(String tripId);
  Stream<List<TripPlaceModel>> watchPlaces(String tripId);
  Future<String> addPlace({
    required String tripId,
    required String name,
    required double latitude,
    required double longitude,
    String category = 'Spot',
    String? addressNote,
    int dayNumber = 1,
    bool visited = true,
    DateTime? createdAt,
  });
  Future<void> updatePlaceCoordinates({
    required String placeId,
    required double latitude,
    required double longitude,
    String? addressNote,
  });
  Future<void> toggleVisited(String placeId, bool visited);
  Future<void> deletePlace(String placeId);
}

/// Drift SQLite implementation of [TripPlaceRepository].
class DriftTripPlaceRepository implements TripPlaceRepository {
  final AppDatabase _db;
  final Uuid _uuid;

  DriftTripPlaceRepository(this._db, [Uuid? uuid]) : _uuid = uuid ?? const Uuid();

  TripPlaceModel _mapRow(TripPlace row) {
    return TripPlaceModel(
      id: row.id,
      tripId: row.tripId,
      name: row.name,
      category: row.category,
      latitude: row.latitude,
      longitude: row.longitude,
      addressNote: row.addressNote,
      dayNumber: row.dayNumber,
      visited: row.visited,
      createdAt: row.createdAt,
    );
  }

  void _notifyTripsChanged() {
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
  }

  @override
  Future<List<TripPlaceModel>> getPlaces(String tripId) async {
    final rows = await (_db.select(_db.tripPlaces)
          ..where((p) => p.tripId.equals(tripId))
          ..orderBy([
            (p) => OrderingTerm.asc(p.dayNumber),
            (p) => OrderingTerm.asc(p.createdAt),
          ]))
        .get();
    return rows.map(_mapRow).toList();
  }

  @override
  Stream<List<TripPlaceModel>> watchPlaces(String tripId) {
    return (_db.select(_db.tripPlaces)
          ..where((p) => p.tripId.equals(tripId))
          ..orderBy([
            (p) => OrderingTerm.asc(p.dayNumber),
            (p) => OrderingTerm.asc(p.createdAt),
          ]))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  @override
  Future<String> addPlace({
    required String tripId,
    required String name,
    required double latitude,
    required double longitude,
    String category = 'Spot',
    String? addressNote,
    int dayNumber = 1,
    bool visited = true,
    DateTime? createdAt,
  }) async {
    final id = _uuid.v4();
    final trimmedNote = addressNote?.trim();
    await _db.into(_db.tripPlaces).insert(
          TripPlacesCompanion.insert(
            id: id,
            tripId: tripId,
            name: name.trim(),
            category: Value(category),
            latitude: latitude,
            longitude: longitude,
            addressNote: Value(
              trimmedNote != null && trimmedNote.isNotEmpty ? trimmedNote : null,
            ),
            dayNumber: Value(dayNumber < 1 ? 1 : dayNumber),
            visited: Value(visited),
            createdAt: createdAt ?? DateTime.now(),
          ),
        );
    _notifyTripsChanged();
    return id;
  }

  @override
  Future<void> updatePlaceCoordinates({
    required String placeId,
    required double latitude,
    required double longitude,
    String? addressNote,
  }) async {
    await (_db.update(_db.tripPlaces)..where((p) => p.id.equals(placeId))).write(
      TripPlacesCompanion(
        latitude: Value(latitude),
        longitude: Value(longitude),
        addressNote: addressNote != null && addressNote.trim().isNotEmpty
            ? Value(addressNote.trim())
            : const Value.absent(),
      ),
    );
  }

  @override
  Future<void> toggleVisited(String placeId, bool visited) async {
    await (_db.update(_db.tripPlaces)..where((p) => p.id.equals(placeId)))
        .write(TripPlacesCompanion(visited: Value(visited)));
  }

  @override
  Future<void> deletePlace(String placeId) async {
    await (_db.delete(_db.tripPlaces)..where((p) => p.id.equals(placeId))).go();
    _notifyTripsChanged();
  }
}
