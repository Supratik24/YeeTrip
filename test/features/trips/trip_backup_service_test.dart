import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/repositories/booking_repository.dart';
import 'package:yeetrip/data/repositories/checklist_repository.dart';
import 'package:yeetrip/data/repositories/expense_comment_repository.dart';
import 'package:yeetrip/data/repositories/itinerary_repository.dart';
import 'package:yeetrip/data/repositories/recurring_expense_repository.dart';
import 'package:yeetrip/data/repositories/trip_photo_repository.dart';
import 'package:yeetrip/data/repositories/trip_place_repository.dart';
import 'package:yeetrip/data/repositories/trip_repository.dart';
import 'package:yeetrip/features/bookings/domain/trip_booking_model.dart';
import 'package:yeetrip/features/checklists/domain/checklist_item_model.dart';
import 'package:yeetrip/features/expenses/domain/expense_comment_model.dart';
import 'package:yeetrip/features/expenses/domain/expense_model.dart';
import 'package:yeetrip/features/expenses/domain/recurring_expense_model.dart';
import 'package:yeetrip/features/gallery/domain/trip_photo_model.dart';
import 'package:yeetrip/features/itinerary/domain/itinerary_model.dart';
import 'package:yeetrip/features/places/domain/trip_place_model.dart';
import 'package:yeetrip/features/trips/domain/trip_model.dart';
import 'package:yeetrip/features/trips/services/trip_backup_service.dart';

void main() {
  late AppDatabase db;
  late DriftTripRepository tripRepo;
  late TripBackupService backupService;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tripRepo = DriftTripRepository(db);
    backupService = TripBackupService(db);
  });

  tearDown(() async {
    await db.close();
  });

  final testTrip = TripWithDetails(
    id: 'original-trip-id',
    name: 'Jaipur Heritage Tour 🏰',
    totalBudgetPaise: 8000000, // ₹80,000
    days: 4,
    currency: 'INR',
    createdAt: DateTime.utc(2026, 10, 15, 10, 30),
    travelers: const [
      Traveler(id: 't-1', tripId: 'original-trip-id', name: 'Aarav', upiVpa: 'aarav@okhdfc'),
      Traveler(id: 't-2', tripId: 'original-trip-id', name: 'Diya', upiVpa: 'diya@icici'),
    ],
    categoryAllocations: const {
      'Stay': 40,
      'Food': 25,
      'Transport': 15,
      'Activities': 10,
      'Shopping': 5,
      'Buffer': 5,
    },
    totalSpentPaise: 2500000,
  );

  final testExpenses = [
    ExpenseWithSplits(
      id: 'e-1',
      tripId: 'original-trip-id',
      description: 'Heritage Haveli Hotel',
      amountPaise: 2000000,
      category: 'Stay',
      paidBy: 't-1',
      source: 'manual',
      confirmed: true,
      createdAt: DateTime.utc(2026, 10, 15, 12, 0),
      splits: const [
        ExpenseSplitModel(expenseId: 'e-1', travelerId: 't-1', sharePaise: 1000000),
        ExpenseSplitModel(expenseId: 'e-1', travelerId: 't-2', sharePaise: 1000000),
      ],
    ),
    ExpenseWithSplits(
      id: 'e-2',
      tripId: 'original-trip-id',
      description: 'Amer Fort Guide',
      amountPaise: 500000,
      category: 'Activities',
      paidBy: 't-2',
      source: 'manual',
      confirmed: true,
      createdAt: DateTime.utc(2026, 10, 16, 9, 30),
      splits: const [
        ExpenseSplitModel(expenseId: 'e-2', travelerId: 't-1', sharePaise: 250000),
        ExpenseSplitModel(expenseId: 'e-2', travelerId: 't-2', sharePaise: 250000),
      ],
    ),
  ];

  group('TripBackupService Export Tests', () {
    test('exportTripToJson generates schema-compliant formatted JSON', () {
      final jsonStr = TripBackupService.exportTripToJson(
        trip: testTrip,
        expenses: testExpenses,
      );

      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      expect(decoded['version'], equals(1));
      expect(decoded['app'], equals('YeeTrip'));
      final tripJson = decoded['trip'] as Map<String, dynamic>;
      expect(tripJson['name'], equals('Jaipur Heritage Tour 🏰'));
      expect(tripJson['totalBudgetPaise'], equals(8000000));
      expect(tripJson['days'], equals(4));

      final travelers = tripJson['travelers'] as List<dynamic>;
      expect(travelers.length, equals(2));
      final firstTraveler = travelers[0] as Map<String, dynamic>;
      expect(firstTraveler['name'], equals('Aarav'));
      expect(firstTraveler['upiVpa'], equals('aarav@okhdfc'));

      final allocations =
          tripJson['categoryAllocations'] as Map<String, dynamic>;
      expect(allocations['Stay'], equals(40));

      final expenses = decoded['expenses'] as List<dynamic>;
      expect(expenses.length, equals(2));
      final firstExpense = expenses[0] as Map<String, dynamic>;
      expect(firstExpense['description'], equals('Heritage Haveli Hotel'));
      expect(firstExpense['amountPaise'], equals(2000000));
      expect((firstExpense['splits'] as List<dynamic>).length, equals(2));
    });
  });

  group('TripBackupService Restore Tests', () {
    test('successfully restores full trip with travelers, allocations, and expenses into database',
        () async {
      final jsonStr = TripBackupService.exportTripToJson(
        trip: testTrip,
        expenses: testExpenses,
      );

      final newTripId = await backupService.restoreTripFromJson(jsonStr);
      expect(newTripId, isNotEmpty);
      expect(newTripId, isNot(equals('original-trip-id'))); // Remapped to unique UUID

      // Verify loaded from DB via TripRepository
      final loaded = await tripRepo.getTripById(newTripId);
      expect(loaded, isNotNull);
      expect(loaded!.name, equals('Jaipur Heritage Tour 🏰'));
      expect(loaded.totalBudgetPaise, equals(8000000));
      expect(loaded.days, equals(4));
      expect(loaded.travelers.length, equals(2));

      final travelerNames = loaded.travelers.map((t) => t.name).toList();
      expect(travelerNames, containsAll(['Aarav', 'Diya']));

      final aarav = loaded.travelers.firstWhere((t) => t.name == 'Aarav');
      expect(aarav.upiVpa, equals('aarav@okhdfc'));

      // Check category allocations
      expect(loaded.categoryAllocations['Stay'], equals(40));
      expect(loaded.categoryAllocations['Food'], equals(25));

      // Check total spent calculated correctly from imported expenses
      expect(loaded.totalSpentPaise, equals(2500000));
    });

    test('rejects invalid JSON syntax', () async {
      expect(
        () => backupService.restoreTripFromJson('not a valid json {{{{'),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects unsupported backup version', () async {
      final invalid = {
        'version': 99,
        'app': 'YeeTrip',
        'trip': {
          'name': 'Test',
          'totalBudgetPaise': 500000,
          'days': 2,
          'travelers': [{'id': 't1', 'name': 'Bob'}],
        },
      };

      expect(
        () => backupService.restoreTripFromJson(jsonEncode(invalid)),
        throwsA(
          predicate<FormatException>((e) => e.message.contains('Unsupported backup version')),
        ),
      );
    });

    test('rejects allocations that do not sum to 100%', () async {
      final invalid = {
        'version': 1,
        'trip': {
          'name': 'Test',
          'totalBudgetPaise': 500000,
          'days': 2,
          'categoryAllocations': {
            'Stay': 40,
            'Food': 40, // Sum = 80%, not 100%
          },
          'travelers': [{'id': 't1', 'name': 'Bob'}],
        },
      };

      expect(
        () => backupService.restoreTripFromJson(jsonEncode(invalid)),
        throwsA(
          predicate<FormatException>(
            (e) => e.message.contains('Category allocations must sum to 100%'),
          ),
        ),
      );
    });

    test('rejects expenses where split shares do not match expense amount', () async {
      final invalid = {
        'version': 1,
        'trip': {
          'name': 'Test',
          'totalBudgetPaise': 500000,
          'days': 2,
          'travelers': [{'id': 't1', 'name': 'Bob'}],
        },
        'expenses': [
          {
            'description': 'Snacks',
            'amountPaise': 10000,
            'category': 'Food',
            'paidBy': 't1',
            'splits': [
              {'travelerId': 't1', 'sharePaise': 9000}, // Sum = 9000, expected 10000
            ],
          }
        ],
      };

      expect(
        () => backupService.restoreTripFromJson(jsonEncode(invalid)),
        throwsA(
          predicate<FormatException>((e) => e.message.contains('splits sum')),
        ),
      );
    });

    test('exports and restores photos, places, comments, recurring rules, checklists, bookings, and emergency notes cleanly',
        () async {
      final jsonStr = TripBackupService.exportTripToJson(
        trip: testTrip.copyWith(emergencyNotes: 'Stay reception +91 98290 11111'),
        expenses: [
          ...testExpenses,
          testExpenses.first.copyWith(
            id: 'e-personal',
            description: 'Solo Museum Book',
            isPersonal: true,
          ),
        ],
        itinerary: [
          ItineraryItemModel(
            id: 'it-1',
            tripId: 'original-trip-id',
            dayNumber: 1,
            title: 'Amer Fort Tour',
            createdAt: DateTime.utc(2026, 10, 15, 11, 0),
          ),
        ],
        photos: [
          TripPhotoModel(
            id: 'ph-1',
            tripId: 'original-trip-id',
            imagePath: '/docs/hawa_mahal.jpg',
            caption: 'Sunset facade',
            uploadedByName: 'Aarav',
            createdAt: DateTime.utc(2026, 10, 15, 17, 0),
          ),
        ],
        places: [
          TripPlaceModel(
            id: 'pl-1',
            tripId: 'original-trip-id',
            name: 'Hawa Mahal',
            latitude: 26.9239,
            longitude: 75.8267,
            createdAt: DateTime.utc(2026, 10, 15, 12, 0),
          ),
        ],
        comments: [
          ExpenseCommentModel(
            id: 'cm-1',
            expenseId: 'e-1',
            tripId: 'original-trip-id',
            authorTravelerId: 't-2',
            authorName: 'Diya',
            body: 'Split looks fair',
            createdAt: DateTime.utc(2026, 10, 16, 13, 0),
          ),
        ],
        recurringExpenses: [
          RecurringExpenseModel(
            id: 'rc-1',
            tripId: 'original-trip-id',
            description: 'Bike Hire',
            amountPaise: 50000,
            category: 'Transport',
            paidBy: 't-1',
            splits: const [
              ExpenseSplitModel(
                expenseId: '',
                travelerId: 't-1',
                sharePaise: 25000,
              ),
              ExpenseSplitModel(
                expenseId: '',
                travelerId: 't-2',
                sharePaise: 25000,
              ),
            ],
            totalDays: 3,
            startDate: DateTime.utc(2026, 10, 15),
            createdAt: DateTime.utc(2026, 10, 15, 9, 0),
          ),
        ],
        checklistItems: [
          ChecklistItemModel(
            id: 'cl-1',
            tripId: 'original-trip-id',
            title: 'Power bank',
            section: 'packing',
            category: 'Tech',
            assignedTravelerId: 't-1',
            isShared: true,
            isDone: true,
            createdAt: DateTime.utc(2026, 10, 14),
          ),
        ],
        bookings: [
          TripBookingModel(
            id: 'bk-1',
            tripId: 'original-trip-id',
            title: 'AI-455 DEL -> JAI',
            bookingType: 'flight',
            confirmationCode: 'XJ92K1',
            amountPaise: 540000,
            dayNumber: 1,
            createdAt: DateTime.utc(2026, 10, 14),
          ),
        ],
      );

      final restoredId = await backupService.restoreTripFromJson(jsonStr);
      final restoredItinerary =
          await DriftItineraryRepository(db).getItinerary(restoredId);
      final restoredPhotos =
          await DriftTripPhotoRepository(db).getPhotos(restoredId);
      final restoredPlaces =
          await DriftTripPlaceRepository(db).getPlaces(restoredId);
      final restoredRules =
          await DriftRecurringExpenseRepository(db).getRules(restoredId);
      final restoredChecklist =
          await DriftChecklistRepository(db).getItems(restoredId);
      final restoredBookings =
          await DriftBookingRepository(db).getBookings(restoredId);

      expect(restoredItinerary.single.title, equals('Amer Fort Tour'));
      expect(restoredPhotos.single.caption, equals('Sunset facade'));
      expect(restoredPlaces.single.name, equals('Hawa Mahal'));
      expect(restoredRules.single.description, equals('Bike Hire'));
      expect(restoredChecklist.single.title, equals('Power bank'));
      expect(restoredChecklist.single.isDone, isTrue);
      expect(restoredBookings.single.confirmationCode, equals('XJ92K1'));

      final loaded = await tripRepo.getTripById(restoredId);
      expect(loaded!.emergencyNotes, contains('98290 11111'));
      final restoredExpenses = await (db.select(db.expenses)
            ..where((e) => e.tripId.equals(restoredId)))
          .get();
      expect(restoredExpenses.any((e) => e.isPersonal), isTrue);
      final restoredExpense =
          restoredExpenses.firstWhere((e) => e.description == 'Heritage Haveli Hotel');
      final restoredComments = await DriftExpenseCommentRepository(db)
          .getCommentsForExpense(restoredExpense.id);
      expect(restoredComments.single.body, equals('Split looks fair'));
      expect(
        loaded.travelers.map((t) => t.id),
        contains(restoredComments.single.authorTravelerId),
      );
      expect(
        loaded.travelers.map((t) => t.id),
        contains(restoredChecklist.single.assignedTravelerId),
      );
    });
  });
}
