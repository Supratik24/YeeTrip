import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/repositories/booking_repository.dart';
import 'package:yeetrip/data/repositories/checklist_repository.dart';
import 'package:yeetrip/data/repositories/expense_comment_repository.dart';
import 'package:yeetrip/data/repositories/expense_repository.dart';
import 'package:yeetrip/data/repositories/itinerary_repository.dart';
import 'package:yeetrip/data/repositories/recurring_expense_repository.dart';
import 'package:yeetrip/data/repositories/trip_photo_repository.dart';
import 'package:yeetrip/data/repositories/trip_place_repository.dart';
import 'package:yeetrip/data/repositories/trip_repository.dart';
import 'package:yeetrip/features/expenses/domain/expense_model.dart';

void main() {
  test('AppDatabase upgrades cleanly from schema v1 to v7 preserving existing rows',
      () async {
    final db = AppDatabase.forTesting(
      NativeDatabase.memory(
        setup: (rawDb) {
          rawDb.execute('PRAGMA user_version = 1;');
          rawDb.execute('''
            CREATE TABLE trips (
              id TEXT NOT NULL PRIMARY KEY,
              name TEXT NOT NULL,
              total_budget_paise INTEGER NOT NULL,
              days INTEGER NOT NULL,
              currency TEXT NOT NULL DEFAULT 'INR',
              created_at INTEGER NOT NULL
            );
          ''');
          rawDb.execute('''
            CREATE TABLE travelers (
              id TEXT NOT NULL PRIMARY KEY,
              trip_id TEXT NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
              name TEXT NOT NULL,
              upi_vpa TEXT
            );
          ''');
          rawDb.execute('''
            CREATE TABLE category_allocations (
              trip_id TEXT NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
              category TEXT NOT NULL,
              percent INTEGER NOT NULL,
              PRIMARY KEY (trip_id, category)
            );
          ''');
          rawDb.execute('''
            CREATE TABLE expenses (
              id TEXT NOT NULL PRIMARY KEY,
              trip_id TEXT NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
              description TEXT NOT NULL,
              amount_paise INTEGER NOT NULL,
              category TEXT NOT NULL,
              paid_by TEXT NOT NULL REFERENCES travelers(id) ON DELETE CASCADE,
              source TEXT NOT NULL DEFAULT 'manual',
              upi_txn_id TEXT,
              confirmed INTEGER NOT NULL DEFAULT 1,
              created_at INTEGER NOT NULL
            );
          ''');
          rawDb.execute('''
            CREATE TABLE expense_splits (
              expense_id TEXT NOT NULL REFERENCES expenses(id) ON DELETE CASCADE,
              traveler_id TEXT NOT NULL REFERENCES travelers(id) ON DELETE CASCADE,
              share_paise INTEGER NOT NULL,
              PRIMARY KEY (expense_id, traveler_id)
            );
          ''');
          rawDb.execute(
            "INSERT INTO trips (id, name, total_budget_paise, days, currency, created_at) "
            "VALUES ('old-trip', 'Legacy Goa', 4000000, 4, 'INR', 1760000000);",
          );
          rawDb.execute(
            "INSERT INTO travelers (id, trip_id, name) VALUES ('old-trav', 'old-trip', 'Aarav');",
          );
          rawDb.execute(
            "INSERT INTO expenses (id, trip_id, description, amount_paise, category, paid_by, created_at) "
            "VALUES ('old-exp', 'old-trip', 'Old Dinner', 120000, 'Food', 'old-trav', 1760000100);",
          );
          rawDb.execute(
            "INSERT INTO expense_splits (expense_id, traveler_id, share_paise) "
            "VALUES ('old-exp', 'old-trav', 120000);",
          );
        },
      ),
    );

    final tripRepo = DriftTripRepository(db);
    final expenseRepo = DriftExpenseRepository(db);
    final itineraryRepo = DriftItineraryRepository(db);
    final commentRepo = DriftExpenseCommentRepository(db);
    final photoRepo = DriftTripPhotoRepository(db);
    final recurringRepo = DriftRecurringExpenseRepository(db);
    final placeRepo = DriftTripPlaceRepository(db);
    final checklistRepo = DriftChecklistRepository(db);
    final bookingRepo = DriftBookingRepository(db);

    final legacyTrip = await tripRepo.getTripById('old-trip');
    expect(legacyTrip, isNotNull);
    expect(legacyTrip!.name, equals('Legacy Goa'));

    final legacyExpenses = await expenseRepo.getExpenses('old-trip');
    expect(legacyExpenses.length, equals(1));
    expect(legacyExpenses.first.tags, isEmpty);

    // Ensure v4, v5 & v6 tables work cleanly on the upgraded database
    await itineraryRepo.addItem(
      tripId: 'old-trip',
      dayNumber: 1,
      title: 'Upgraded Activity',
    );
    await commentRepo.addComment(
      expenseId: 'old-exp',
      tripId: 'old-trip',
      authorName: 'Aarav',
      body: 'Upgraded Comment',
    );
    final photoId = await photoRepo.addPhoto(
      tripId: 'old-trip',
      imagePath: '/tmp/goa_sunset.jpg',
      caption: 'Sunset at Baga',
      dayNumber: 2,
      uploadedByName: 'Aarav',
    );
    final ruleId = await recurringRepo.createRuleAndLogDue(
      tripId: 'old-trip',
      description: 'Hotel Stay',
      amountPaise: 300000,
      category: 'Stay',
      paidBy: 'old-trav',
      splits: const [
        ExpenseSplitModel(
          expenseId: '',
          travelerId: 'old-trav',
          sharePaise: 300000,
        ),
      ],
      totalDays: 3,
      startDate: DateTime(2026, 12, 1),
      now: DateTime(2026, 12, 2), // Day 1 & Day 2 due immediately!
    );
    final placeId = await placeRepo.addPlace(
      tripId: 'old-trip',
      name: 'Baga Beach',
      latitude: 15.5553,
      longitude: 73.7517,
      dayNumber: 1,
    );

    final updatedTrip = await tripRepo.getTripById('old-trip');
    final updatedExpenses = await expenseRepo.getExpenses('old-trip');
    final photos = await photoRepo.getPhotos('old-trip');
    final places = await placeRepo.getPlaces('old-trip');
    expect(updatedTrip!.itineraryTotalCount, equals(1));
    expect(updatedTrip.photoCount, equals(1));
    expect(updatedTrip.placeCount, equals(1));
    expect(updatedTrip.recurringCount, equals(1));
    // 1 legacy expense + 2 due recurring days = 3 total expenses
    expect(updatedExpenses.length, equals(3));
    expect(photos.single.id, equals(photoId));
    expect(places.single.id, equals(placeId));

    // Re-running processDueOccurrences is strictly idempotent
    final dupCount = await recurringRepo.processDueOccurrences(
      'old-trip',
      now: DateTime(2026, 12, 2),
    );
    expect(dupCount, equals(0));
    expect(await recurringRepo.postNextOccurrenceNow(ruleId), isTrue);
    expect((await expenseRepo.getExpenses('old-trip')).length, equals(4));

    await photoRepo.deletePhoto(photoId);
    await placeRepo.deletePlace(placeId);
    expect((await photoRepo.getPhotos('old-trip')), isEmpty);
    expect((await placeRepo.getPlaces('old-trip')), isEmpty);

    // Ensure v7 schema columns & tables (emergencyNotes, isPersonal, checklists, bookings) work
    await tripRepo.updateTripDetails(
      tripId: 'old-trip',
      name: 'Legacy Goa',
      totalBudgetPaise: 4000000,
      days: 4,
      emergencyNotes: 'Stay front desk: +91 832 227 6000',
    );
    await expenseRepo.addExpense(
      tripId: 'old-trip',
      description: 'Solo Souvenir',
      amountPaise: 45000,
      category: 'Shopping',
      paidBy: 'old-trav',
      createdAt: DateTime(2026, 12, 3),
      splits: const [
        ExpenseSplitModel(
          expenseId: '',
          travelerId: 'old-trav',
          sharePaise: 45000,
        ),
      ],
      isPersonal: true,
    );
    final checkId = await checklistRepo.addItem(
      tripId: 'old-trip',
      title: 'Aadhaar ID',
      section: 'pre_trip',
      category: 'Docs',
      assignedTravelerId: 'old-trav',
    );
    await checklistRepo.toggleDone(checkId, true);
    await bookingRepo.addBooking(
      tripId: 'old-trip',
      title: '6E-214 BLR -> GOI',
      bookingType: 'flight',
      confirmationCode: 'PNR99X',
      dayNumber: 1,
    );

    final v7Trip = await tripRepo.getTripById('old-trip');
    expect(v7Trip!.emergencyNotes, contains('227 6000'));
    expect(v7Trip.checklistTotalCount, equals(1));
    expect(v7Trip.checklistDoneCount, equals(1));
    expect(v7Trip.bookingCount, equals(1));

    final allExps = await expenseRepo.getExpenses('old-trip');
    expect(allExps.any((e) => e.isPersonal), isTrue);

    await db.close();
  });
}
