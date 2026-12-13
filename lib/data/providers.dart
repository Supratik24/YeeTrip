import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/sync/sync_models.dart';
import '../core/sync/sync_providers.dart';
import '../features/bookings/domain/trip_booking_model.dart';
import '../features/checklists/domain/checklist_item_model.dart';
import '../features/expenses/domain/expense_comment_model.dart';
import '../features/expenses/domain/expense_model.dart';
import '../features/expenses/domain/recurring_expense_model.dart';
import '../features/gallery/domain/trip_photo_model.dart';
import '../features/itinerary/domain/itinerary_model.dart';
import '../features/places/domain/trip_place_model.dart';
import '../features/trips/domain/trip_model.dart';
import '../features/trips/services/trip_backup_service.dart';
import 'local/app_database.dart';
import 'local/connection/connection.dart';
import 'repositories/booking_repository.dart';
import 'repositories/checklist_repository.dart';
import 'repositories/expense_comment_repository.dart';
import 'repositories/expense_repository.dart';
import 'repositories/itinerary_repository.dart';
import 'repositories/recurring_expense_repository.dart';
import 'repositories/trip_photo_repository.dart';
import 'repositories/trip_place_repository.dart';
import 'repositories/trip_repository.dart';

/// Database provider. Can be overridden in tests.
final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase(openAppConnection());
  ref.onDispose(() => db.close());
  return db;
});

/// TripRepository provider wired into [SyncEngine] for trip edits,
/// category budget allocations, travelers, and deletions.
final tripRepositoryProvider = Provider<TripRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftTripRepository(db, null, engine.onLocalEntityRepositoryChange);
});

/// ExpenseRepository provider wired cleanly into [SyncEngine] so local adds,
/// edits, deletions, and settlements automatically queue & sync on shared trips.
final expenseRepositoryProvider = Provider<ExpenseRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftExpenseRepository(
    db,
    null,
    ({
      required String tripId,
      required String expenseId,
      required bool isDelete,
      Map<String, dynamic>? data,
    }) {
      unawaited(
        engine.onLocalExpenseRepositoryChange(
          tripId: tripId,
          expenseId: expenseId,
          operation:
              isDelete ? SyncOperationType.delete : SyncOperationType.update,
          data: data ?? const {},
        ),
      );
    },
  );
});

/// ItineraryRepository provider wired into [SyncEngine].
final itineraryRepositoryProvider = Provider<ItineraryRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftItineraryRepository(db, null, engine.onLocalEntityRepositoryChange);
});

/// ExpenseCommentRepository provider wired into [SyncEngine].
final expenseCommentRepositoryProvider =
    Provider<ExpenseCommentRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftExpenseCommentRepository(
    db,
    null,
    engine.onLocalEntityRepositoryChange,
  );
});

/// TripPhotoRepository provider.
final tripPhotoRepositoryProvider = Provider<TripPhotoRepository>((ref) {
  final db = ref.watch(databaseProvider);
  return DriftTripPhotoRepository(db);
});

/// RecurringExpenseRepository provider wired into [SyncEngine].
final recurringExpenseRepositoryProvider =
    Provider<RecurringExpenseRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftRecurringExpenseRepository(
    db,
    null,
    ({
      required String tripId,
      required String expenseId,
      required bool isDelete,
      Map<String, dynamic>? data,
    }) {
      unawaited(
        engine.onLocalExpenseRepositoryChange(
          tripId: tripId,
          expenseId: expenseId,
          operation:
              isDelete ? SyncOperationType.delete : SyncOperationType.update,
          data: data ?? const {},
        ),
      );
    },
    engine.onLocalEntityRepositoryChange,
  );
});

/// TripPlaceRepository provider wired into [SyncEngine].
final tripPlaceRepositoryProvider = Provider<TripPlaceRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftTripPlaceRepository(db, null, engine.onLocalEntityRepositoryChange);
});

/// ChecklistRepository provider wired into [SyncEngine].
final checklistRepositoryProvider = Provider<ChecklistRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftChecklistRepository(db, null, engine.onLocalEntityRepositoryChange);
});

/// BookingRepository provider wired into [SyncEngine].
final bookingRepositoryProvider = Provider<BookingRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final engine = ref.watch(syncEngineProvider);
  return DriftBookingRepository(db, null, engine.onLocalEntityRepositoryChange);
});

/// TripBackupService provider.
final tripBackupServiceProvider = Provider<TripBackupService>((ref) {
  final db = ref.watch(databaseProvider);
  return TripBackupService(db);
});

/// Stream of all trips for the home screen.
final tripsStreamProvider = StreamProvider<List<TripWithDetails>>((ref) {
  final repo = ref.watch(tripRepositoryProvider);
  return repo.watchTrips();
});

/// Stream of a single trip with details.
final tripDetailsProvider =
    StreamProvider.family<TripWithDetails?, String>((ref, tripId) {
  final repo = ref.watch(tripRepositoryProvider);
  return repo.watchTripById(tripId);
});

/// Stream of expenses for a specific trip.
final tripExpensesProvider =
    StreamProvider.family<List<ExpenseWithSplits>, String>((ref, tripId) {
  final repo = ref.watch(expenseRepositoryProvider);
  return repo.watchExpenses(tripId);
});

/// Stream of day-by-day itinerary items for a specific trip.
final tripItineraryProvider =
    StreamProvider.family<List<ItineraryItemModel>, String>((ref, tripId) {
  final repo = ref.watch(itineraryRepositoryProvider);
  return repo.watchItinerary(tripId);
});

/// Stream of comments and disputes for a single expense.
final expenseCommentsProvider =
    StreamProvider.family<List<ExpenseCommentModel>, String>((ref, expenseId) {
  final repo = ref.watch(expenseCommentRepositoryProvider);
  return repo.watchCommentsForExpense(expenseId);
});

/// Stream of shared gallery photos for a specific trip.
final tripPhotosProvider =
    StreamProvider.family<List<TripPhotoModel>, String>((ref, tripId) {
  final repo = ref.watch(tripPhotoRepositoryProvider);
  return repo.watchPhotos(tripId);
});

/// Stream of recurring expense rules for a specific trip.
final tripRecurringExpensesProvider =
    StreamProvider.family<List<RecurringExpenseModel>, String>((ref, tripId) {
  final repo = ref.watch(recurringExpenseRepositoryProvider);
  return repo.watchRules(tripId);
});

/// Stream of offline saved place pins for a specific trip.
final tripPlacesProvider =
    StreamProvider.family<List<TripPlaceModel>, String>((ref, tripId) {
  final repo = ref.watch(tripPlaceRepositoryProvider);
  return repo.watchPlaces(tripId);
});

/// Stream of packing list and pre-trip checklist items for a specific trip.
final tripChecklistProvider =
    StreamProvider.family<List<ChecklistItemModel>, String>((ref, tripId) {
  final repo = ref.watch(checklistRepositoryProvider);
  return repo.watchItems(tripId);
});

/// Stream of travel bookings and PNRs for a specific trip.
final tripBookingsProvider =
    StreamProvider.family<List<TripBookingModel>, String>((ref, tripId) {
  final repo = ref.watch(bookingRepositoryProvider);
  return repo.watchBookings(tripId);
});
