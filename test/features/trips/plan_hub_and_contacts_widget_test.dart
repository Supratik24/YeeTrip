import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/data/providers.dart';
import 'package:yeetrip/features/bookings/domain/trip_booking_model.dart';
import 'package:yeetrip/features/bookings/presentation/screens/trip_bookings_screen.dart';
import 'package:yeetrip/features/checklists/domain/checklist_item_model.dart';
import 'package:yeetrip/features/checklists/presentation/screens/trip_checklist_screen.dart';
import 'package:yeetrip/features/trips/domain/trip_model.dart';
import 'package:yeetrip/features/trips/presentation/widgets/emergency_contacts_sheet.dart';

void main() {
  final sampleTrip = TripWithDetails(
    id: 'trip-plan-1',
    name: 'Andaman Escape',
    totalBudgetPaise: 9000000,
    days: 5,
    createdAt: DateTime.utc(2026, 12, 1),
    emergencyNotes: 'Ferry dock counter opens 7 AM',
    travelers: const [
      Traveler(
        id: 'tr-1',
        tripId: 'trip-plan-1',
        name: 'Aarav',
        phone: '+91 98765 43210',
      ),
      Traveler(id: 'tr-2', tripId: 'trip-plan-1', name: 'Diya'),
    ],
    checklistTotalCount: 2,
    checklistDoneCount: 1,
    bookingCount: 1,
  );

  testWidgets('TripChecklistScreen displays checklist items and shared badges',
      (WidgetTester tester) async {
    final items = [
      ChecklistItemModel(
        id: 'cl-1',
        tripId: 'trip-plan-1',
        title: 'Power bank',
        section: 'packing',
        category: 'Tech',
        assignedTravelerId: 'tr-1',
        isShared: true,
        isDone: true,
        createdAt: DateTime.utc(2026, 12, 1),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tripDetailsProvider('trip-plan-1')
              .overrideWith((ref) => Stream.value(sampleTrip)),
          tripChecklistProvider('trip-plan-1')
              .overrideWith((ref) => Stream.value(items)),
        ],
        child: const MaterialApp(
          home: TripChecklistScreen(tripId: 'trip-plan-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Packing & Pre-Trip'), findsOneWidget);
    expect(find.text('Power bank'), findsOneWidget);
    expect(find.text('Shared'), findsOneWidget);
    expect(find.text('Aarav'), findsOneWidget);
  });

  testWidgets('TripBookingsScreen displays PNR and reservation actions',
      (WidgetTester tester) async {
    final bookings = [
      TripBookingModel(
        id: 'bk-1',
        tripId: 'trip-plan-1',
        title: 'Vistara BLR -> IXZ',
        bookingType: 'flight',
        confirmationCode: 'IXZ991',
        providerName: 'Vistara',
        amountPaise: 1200000,
        dayNumber: 1,
        createdAt: DateTime.utc(2026, 12, 1),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tripDetailsProvider('trip-plan-1')
              .overrideWith((ref) => Stream.value(sampleTrip)),
          tripBookingsProvider('trip-plan-1')
              .overrideWith((ref) => Stream.value(bookings)),
        ],
        child: const MaterialApp(
          home: TripBookingsScreen(tripId: 'trip-plan-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bookings & PNRs'), findsOneWidget);
    expect(find.text('Vistara BLR -> IXZ'), findsOneWidget);
    expect(find.text('PNR / Ref: IXZ991'), findsOneWidget);
    expect(find.text('Log as Expense'), findsOneWidget);
    expect(find.text('Add to Itinerary'), findsOneWidget);
  });

  testWidgets('EmergencyContactsSheet shows India SOS pills, members, and notes',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tripDetailsProvider('trip-plan-1')
              .overrideWith((ref) => Stream.value(sampleTrip)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: EmergencyContactsSheet(trip: sampleTrip),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Group Contacts & Emergency Card'), findsOneWidget);
    expect(find.text('112 SOS'), findsOneWidget);
    expect(find.text('Aarav'), findsOneWidget);
    expect(find.text('+91 98765 43210'), findsOneWidget);
    expect(find.text('Ferry dock counter opens 7 AM'), findsOneWidget);
  });
}
