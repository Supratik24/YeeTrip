import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/sync/sync_checklist_booking_helper.dart';
import '../../core/sync/sync_models.dart';
import '../../features/bookings/domain/trip_booking_model.dart';
import '../local/app_database.dart';

/// Interface for managing trip bookings, PNRs, and ticket attachments.
abstract class BookingRepository {
  Future<List<TripBookingModel>> getBookings(String tripId);
  Stream<List<TripBookingModel>> watchBookings(String tripId);
  Future<String> addBooking({
    required String tripId,
    required String title,
    String bookingType = 'flight',
    String? confirmationCode,
    String? providerName,
    String? location,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? cancellationDeadline,
    int amountPaise = 0,
    String? attachmentPath,
    String? notes,
    int dayNumber = 1,
  });
  Future<void> updateBooking({
    required String bookingId,
    required String title,
    required String bookingType,
    String? confirmationCode,
    String? providerName,
    String? location,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? cancellationDeadline,
    bool clearDates = false,
    required int amountPaise,
    String? attachmentPath,
    bool clearAttachment = false,
    String? notes,
    required int dayNumber,
  });
  Future<void> deleteBooking(String bookingId);
}

/// Drift SQLite implementation of [BookingRepository].
class DriftBookingRepository implements BookingRepository {
  final AppDatabase _db;
  final Uuid _uuid;
  final SyncEntityMutationHook? _onMutated;

  DriftBookingRepository(
    this._db, [
    Uuid? uuid,
    this._onMutated,
  ]) : _uuid = uuid ?? const Uuid();

  TripBookingModel _mapRow(TripBooking row) {
    return TripBookingModel(
      id: row.id,
      tripId: row.tripId,
      title: row.title,
      bookingType: row.bookingType,
      confirmationCode: row.confirmationCode,
      providerName: row.providerName,
      location: row.location,
      startAt: row.startAt,
      endAt: row.endAt,
      cancellationDeadline: row.cancellationDeadline,
      amountPaise: row.amountPaise,
      attachmentPath: row.attachmentPath,
      notes: row.notes,
      dayNumber: row.dayNumber,
      createdAt: row.createdAt,
    );
  }

  void _notifyTripsChanged() {
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
  }

  Future<void> _notifySync(String bookingId) async {
    final hook = _onMutated;
    if (hook == null) return;
    final row = await (_db.select(_db.tripBookings)
          ..where((b) => b.id.equals(bookingId)))
        .getSingleOrNull();
    if (row == null) return;
    await hook(
      tripId: row.tripId,
      entityType: SyncEntityType.tripBooking,
      entityId: row.id,
      isDelete: false,
      data: SyncChecklistBookingHelper.bookingRowToMap(row),
    );
  }

  String? _trimmedOrNull(String? val) {
    final t = val?.trim();
    return (t != null && t.isNotEmpty) ? t : null;
  }

  @override
  Future<List<TripBookingModel>> getBookings(String tripId) async {
    final rows = await (_db.select(_db.tripBookings)
          ..where((b) => b.tripId.equals(tripId))
          ..orderBy([
            (b) => OrderingTerm.asc(b.dayNumber),
            (b) => OrderingTerm.asc(b.startAt),
            (b) => OrderingTerm.asc(b.createdAt),
          ]))
        .get();
    return rows.map(_mapRow).toList();
  }

  @override
  Stream<List<TripBookingModel>> watchBookings(String tripId) {
    return (_db.select(_db.tripBookings)
          ..where((b) => b.tripId.equals(tripId))
          ..orderBy([
            (b) => OrderingTerm.asc(b.dayNumber),
            (b) => OrderingTerm.asc(b.startAt),
            (b) => OrderingTerm.asc(b.createdAt),
          ]))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  @override
  Future<String> addBooking({
    required String tripId,
    required String title,
    String bookingType = 'flight',
    String? confirmationCode,
    String? providerName,
    String? location,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? cancellationDeadline,
    int amountPaise = 0,
    String? attachmentPath,
    String? notes,
    int dayNumber = 1,
  }) async {
    final id = _uuid.v4();
    await _db.into(_db.tripBookings).insert(
          TripBookingsCompanion.insert(
            id: id,
            tripId: tripId,
            title: title.trim(),
            bookingType: Value(bookingType),
            confirmationCode: Value(_trimmedOrNull(confirmationCode)?.toUpperCase()),
            providerName: Value(_trimmedOrNull(providerName)),
            location: Value(_trimmedOrNull(location)),
            startAt: Value(startAt),
            endAt: Value(endAt),
            cancellationDeadline: Value(cancellationDeadline),
            amountPaise: Value(amountPaise < 0 ? 0 : amountPaise),
            attachmentPath: Value(_trimmedOrNull(attachmentPath)),
            notes: Value(_trimmedOrNull(notes)),
            dayNumber: Value(dayNumber < 1 ? 1 : dayNumber),
            createdAt: DateTime.now(),
          ),
        );
    _notifyTripsChanged();
    await _notifySync(id);
    return id;
  }

  @override
  Future<void> updateBooking({
    required String bookingId,
    required String title,
    required String bookingType,
    String? confirmationCode,
    String? providerName,
    String? location,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? cancellationDeadline,
    bool clearDates = false,
    required int amountPaise,
    String? attachmentPath,
    bool clearAttachment = false,
    String? notes,
    required int dayNumber,
  }) async {
    await (_db.update(_db.tripBookings)..where((b) => b.id.equals(bookingId)))
        .write(
      TripBookingsCompanion(
        title: Value(title.trim()),
        bookingType: Value(bookingType),
        confirmationCode: Value(_trimmedOrNull(confirmationCode)?.toUpperCase()),
        providerName: Value(_trimmedOrNull(providerName)),
        location: Value(_trimmedOrNull(location)),
        startAt: clearDates ? const Value(null) : Value(startAt),
        endAt: clearDates ? const Value(null) : Value(endAt),
        cancellationDeadline:
            clearDates ? const Value(null) : Value(cancellationDeadline),
        amountPaise: Value(amountPaise < 0 ? 0 : amountPaise),
        attachmentPath: clearAttachment
            ? const Value(null)
            : (attachmentPath != null
                ? Value(attachmentPath)
                : const Value.absent()),
        notes: Value(_trimmedOrNull(notes)),
        dayNumber: Value(dayNumber < 1 ? 1 : dayNumber),
      ),
    );
    _notifyTripsChanged();
    await _notifySync(bookingId);
  }

  @override
  Future<void> deleteBooking(String bookingId) async {
    final existing = _onMutated != null
        ? await (_db.select(_db.tripBookings)
              ..where((b) => b.id.equals(bookingId)))
            .getSingleOrNull()
        : null;
    await (_db.delete(_db.tripBookings)..where((b) => b.id.equals(bookingId)))
        .go();
    _notifyTripsChanged();
    if (existing != null) {
      await _onMutated?.call(
        tripId: existing.tripId,
        entityType: SyncEntityType.tripBooking,
        entityId: bookingId,
        isDelete: true,
      );
    }
  }
}
