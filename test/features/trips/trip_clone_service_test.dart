import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/repositories/booking_repository.dart';
import 'package:yeetrip/data/repositories/checklist_repository.dart';
import 'package:yeetrip/data/repositories/expense_repository.dart';
import 'package:yeetrip/data/repositories/itinerary_repository.dart';
import 'package:yeetrip/data/repositories/trip_place_repository.dart';
import 'package:yeetrip/data/repositories/trip_repository.dart';
import 'package:yeetrip/features/expenses/domain/expense_model.dart';
import 'package:yeetrip/features/trips/services/trip_clone_service.dart';

void main() {
  test('TripCloneService clones blueprint (itinerary, places, unchecked checklist) without old expenses or bookings',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final tripRepo = DriftTripRepository(db);
    final expenseRepo = DriftExpenseRepository(db);
    final itineraryRepo = DriftItineraryRepository(db);
    final placeRepo = DriftTripPlaceRepository(db);
    final checklistRepo = DriftChecklistRepository(db);
    final bookingRepo = DriftBookingRepository(db);

    final srcId = await tripRepo.createTrip(
      name: 'Goa Summer',
      totalBudgetPaise: 5000000,
      days: 4,
      destination: 'Goa',
      travelerNames: const ['Aarav', 'Diya'],
    );
    await tripRepo.updateTripDetails(
      tripId: srcId,
      name: 'Goa Summer',
      totalBudgetPaise: 5000000,
      days: 4,
      status: 'completed',
      emergencyNotes: 'Host contact: +91 98765 00000',
    );
    final srcTrip = (await tripRepo.getTripById(srcId))!;

    await expenseRepo.addExpense(
      tripId: srcId,
      description: 'Hotel Deposit',
      amountPaise: 1200000,
      category: 'Stay',
      paidBy: srcTrip.travelers.first.id,
      createdAt: DateTime.utc(2026, 12, 1),
      splits: [
        ExpenseSplitModel(
          expenseId: '',
          travelerId: srcTrip.travelers.first.id,
          sharePaise: 600000,
        ),
        ExpenseSplitModel(
          expenseId: '',
          travelerId: srcTrip.travelers.last.id,
          sharePaise: 600000,
        ),
      ],
    );
    final itId = await itineraryRepo.addItem(
      tripId: srcId,
      dayNumber: 1,
      title: 'Chapora Fort Sunset',
    );
    await itineraryRepo.toggleCompleted(itId, true);
    await placeRepo.addPlace(
      tripId: srcId,
      name: 'Chapora Fort',
      latitude: 15.605,
      longitude: 73.736,
      visited: true,
    );
    final checkId = await checklistRepo.addItem(
      tripId: srcId,
      title: 'Sunscreen SPF 50',
      assignedTravelerId: srcTrip.travelers.first.id,
      isShared: true,
    );
    await checklistRepo.toggleDone(checkId, true);
    await bookingRepo.addBooking(
      tripId: srcId,
      title: 'Old Flight PNR',
      confirmationCode: 'OLD123',
    );

    final clonedId = await TripCloneService.cloneTripAsTemplate(
      db: db,
      source: (await tripRepo.getTripById(srcId))!,
      newName: 'Goa Monsoon 2027',
    );

    final clonedTrip = (await tripRepo.getTripById(clonedId))!;
    expect(clonedTrip.name, equals('Goa Monsoon 2027'));
    expect(clonedTrip.status, equals('active'));
    expect(clonedTrip.totalSpentPaise, equals(0));
    expect(clonedTrip.emergencyNotes, contains('98765'));
    expect(clonedTrip.travelers.length, equals(2));

    final clonedItinerary = await itineraryRepo.getItinerary(clonedId);
    expect(clonedItinerary.single.title, equals('Chapora Fort Sunset'));
    expect(clonedItinerary.single.isCompleted, isFalse);

    final clonedPlaces = await placeRepo.getPlaces(clonedId);
    expect(clonedPlaces.single.name, equals('Chapora Fort'));
    expect(clonedPlaces.single.visited, isFalse);

    final clonedChecklist = await checklistRepo.getItems(clonedId);
    expect(clonedChecklist.single.title, equals('Sunscreen SPF 50'));
    expect(clonedChecklist.single.isDone, isFalse);
    expect(
      clonedChecklist.single.assignedTravelerId,
      isNot(equals(srcTrip.travelers.first.id)),
    );

    expect(await expenseRepo.getExpenses(clonedId), isEmpty);
    expect(await bookingRepo.getBookings(clonedId), isEmpty);

    await db.close();
  });
}
