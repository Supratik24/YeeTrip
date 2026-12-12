import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yeetrip/core/constants/budget_templates.dart';
import 'package:yeetrip/core/ml/spending_streak_calculator.dart';
import 'package:yeetrip/core/services/home_widget_service.dart';
import 'package:yeetrip/core/services/payment_listener_provider.dart';
import 'package:yeetrip/core/services/payment_notification_parser.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/providers.dart';
import 'package:yeetrip/data/repositories/expense_repository.dart';
import 'package:yeetrip/data/repositories/itinerary_repository.dart';
import 'package:yeetrip/data/repositories/trip_repository.dart';
import 'package:yeetrip/features/budget/presentation/screens/budget_sliders_screen.dart';
import 'package:yeetrip/features/dashboard/presentation/widgets/spending_streak_card.dart';
import 'package:yeetrip/features/expenses/domain/expense_model.dart';
import 'package:yeetrip/features/expenses/presentation/screens/add_edit_expense_screen.dart';
import 'package:yeetrip/features/expenses/presentation/screens/expense_list_screen.dart';
import 'package:yeetrip/features/places/domain/trip_place_model.dart';
import 'package:yeetrip/features/places/presentation/screens/trip_places_screen.dart';
import 'package:yeetrip/features/places/services/cached_tile_provider.dart';
import 'package:yeetrip/features/places/services/map_api_config.dart';
import 'package:yeetrip/features/places/services/place_lookup_service.dart';
import 'package:yeetrip/features/settings/presentation/screens/settings_screen.dart';
import 'package:yeetrip/features/settings/presentation/widgets/settings_labs_card.dart';
import 'package:yeetrip/features/trips/domain/trip_model.dart';
import 'package:yeetrip/features/trips/presentation/screens/trip_setup_screen.dart';
import 'package:yeetrip/features/trips/services/scheduled_backup_service.dart';

class _FakePaymentListenerService extends PaymentListenerService {
  bool? lastEnabled;

  @override
  Future<void> setNativeListeningEnabled(bool enabled) async {
    lastEnabled = enabled;
  }
}

class _FakeHomeWidgetClient implements HomeWidgetClient {
  HomeWidgetSnapshot? lastSnapshot;
  bool pinRequested = false;

  @override
  Future<bool> requestPinWidget() async {
    pinRequested = true;
    return true;
  }

  @override
  Future<bool> updateWidget(HomeWidgetSnapshot snapshot) async {
    lastSnapshot = snapshot;
    return true;
  }
}

class _InMemoryCloudBackupStorage implements CloudBackupStorage {
  String? savedFileName;
  String? savedJson;
  BackupCloudTarget? savedTarget;

  @override
  Future<String> writeSnapshot({
    required String fileName,
    required String jsonContent,
    BackupCloudTarget target = BackupCloudTarget.googleDrive,
  }) async {
    savedFileName = fileName;
    savedJson = jsonContent;
    savedTarget = target;
    return '/vault/$fileName';
  }
}

void main() {
  final tripStart = DateTime(2026, 12, 10);
  final sampleTrip = TripWithDetails(
    id: 'trip-p2',
    name: 'Himalayan Circuit',
    destination: 'Manali & Spiti',
    totalBudgetPaise: 4000000, // ₹40,000 -> ₹10,000/day
    days: 4,
    currency: 'INR',
    createdAt: tripStart,
    startDate: tripStart,
    endDate: DateTime(2026, 12, 13),
    travelers: const [
      Traveler(id: 't-1', tripId: 'trip-p2', name: 'Aarav'),
      Traveler(id: 't-2', tripId: 'trip-p2', name: 'Diya'),
    ],
    totalSpentPaise: 1500000,
    placeCount: 2,
    recurringCount: 1,
  );

  group('Budget Templates', () {
    test('all built-in presets sum strictly to 100%', () {
      for (final tpl in BudgetTemplate.all) {
        final sum = tpl.allocations.values.fold<int>(0, (s, v) => s + v);
        expect(sum, equals(100), reason: '${tpl.id} must sum to 100');
      }
      expect(
        BudgetTemplate.byId('himalayan_trek').allocations['Transport'],
        equals(30),
      );
    });

    testWidgets('TripSetupScreen & BudgetSlidersScreen render preset chips cleanly',
        (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: TripSetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final trekChip = find.byKey(const Key('budget_template_chip_himalayan_trek'));
      await tester.scrollUntilVisible(
        trekChip,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(trekChip);
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: BudgetSlidersScreen(trip: sampleTrip)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('slider_template_chip_goa_beach')), findsOneWidget);
    });
  });

  group('Spending Streak Gamification', () {
    test('SpendingStreakCalculator tracks consecutive under-budget days and badges', () {
      final expenses = [
        ExpenseWithSplits(
          id: 'e1',
          tripId: 'trip-p2',
          description: 'Day 1 stays',
          amountPaise: 500000, // under 10k target
          category: 'Stay',
          paidBy: 't-1',
          createdAt: tripStart,
        ),
        ExpenseWithSplits(
          id: 'e2',
          tripId: 'trip-p2',
          description: 'Day 2 food & fuel',
          amountPaise: 400000,
          category: 'Food',
          paidBy: 't-2',
          createdAt: tripStart.add(const Duration(days: 1)),
        ),
        ExpenseWithSplits(
          id: 'e3',
          tripId: 'trip-p2',
          description: 'Day 3 jeep & guides',
          amountPaise: 600000,
          category: 'Transport',
          paidBy: 't-1',
          createdAt: tripStart.add(const Duration(days: 2)),
        ),
      ];

      final report = SpendingStreakCalculator.calculate(
        trip: sampleTrip,
        expenses: expenses,
        now: tripStart.add(const Duration(days: 2)),
      );

      expect(report.currentStreakDays, equals(3));
      expect(report.longestStreakDays, equals(3));
      expect(
        report.badges.where((b) => b.unlocked).map((b) => b.id),
        containsAll(['first_day_saver', 'three_day_flame', 'zero_overspend']),
      );
    });

    testWidgets('SpendingStreakCard displays flame badge and day chips',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SpendingStreakCard(
              trip: sampleTrip,
              expenses: const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('spending_streak_card')), findsOneWidget);
      expect(find.textContaining('🔥'), findsOneWidget);
    });
  });

  group('Offline Place Pins', () {
    test('TripPlaceModel parses plain coords and Google Maps links', () {
      expect(
        TripPlaceModel.parseCoordinates('15.6054, 73.7366'),
        equals((15.6054, 73.7366)),
      );
      expect(
        TripPlaceModel.parseCoordinates(
          'https://www.google.com/maps/place/Chapora/@15.605412,73.736645,17z',
        ),
        equals((15.605412, 73.736645)),
      );
      expect(TripPlaceModel.parseCoordinates('not valid coords'), isNull);

      final place = TripPlaceModel(
        id: 'pl-1',
        tripId: 'trip-p2',
        name: 'Chapora Fort',
        latitude: 15.6054,
        longitude: 73.7366,
        createdAt: tripStart,
      );
      expect(place.hasExactCoordinates, isTrue);
      expect(place.googleMapsUri.toString(), contains('query=15.605400%2C73.736600'));

      final nameOnlyPlace = TripPlaceModel(
        id: 'pl-2',
        tripId: 'trip-p2',
        name: 'Baga Beach',
        addressNote: 'North Goa',
        createdAt: tripStart,
      );
      expect(nameOnlyPlace.hasExactCoordinates, isFalse);
      expect(
        nameOnlyPlace.buildGoogleMapsUri(destinationHint: 'Goa').toString(),
        contains('Baga+Beach'),
      );
      expect(
        TripPlaceModel.buildRouteUri([nameOnlyPlace, place], destinationHint: 'Goa')
            .toString(),
        contains('/maps/dir/'),
      );
    });

    testWidgets('TripPlacesScreen renders offline cluster preview & pin cards',
        (tester) async {
      final places = [
        TripPlaceModel(
          id: 'p1',
          tripId: 'trip-p2',
          name: 'Solang Ridge',
          latitude: 32.3168,
          longitude: 77.1573,
          category: 'Viewpoint',
          dayNumber: 1,
          createdAt: tripStart,
        ),
        TripPlaceModel(
          id: 'p2',
          tripId: 'trip-p2',
          name: 'Old Manali Cafe',
          latitude: 32.2564,
          longitude: 77.1818,
          category: 'Food',
          dayNumber: 2,
          visited: false,
          createdAt: tripStart.add(const Duration(days: 1)),
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripDetailsProvider('trip-p2')
                .overrideWith((_) => Stream.value(sampleTrip)),
            tripPlacesProvider('trip-p2')
                .overrideWith((_) => Stream.value(places)),
          ],
          child: const MaterialApp(
            home: TripPlacesScreen(tripId: 'trip-p2'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('offline_places_map_preview')), findsOneWidget);
      expect(find.byKey(const Key('missing_map_api_key_banner')), findsOneWidget);
      expect(find.textContaining('Solang Ridge'), findsOneWidget);
      expect(find.textContaining('Old Manali Cafe'), findsOneWidget);
    });

    testWidgets('TripPlacesScreen handles missing Geoapify key gracefully in empty state',
        (tester) async {
      MapApiConfig.setRuntimeOverride(null);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripDetailsProvider('trip-p2')
                .overrideWith((_) => Stream.value(sampleTrip)),
            tripPlacesProvider('trip-p2')
                .overrideWith((_) => Stream.value(const <TripPlaceModel>[])),
          ],
          child: const MaterialApp(
            home: TripPlacesScreen(tripId: 'trip-p2'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('missing_map_api_key_banner')), findsOneWidget);
      expect(find.textContaining('OpenStreetMap fallback'), findsOneWidget);
    });

    test('buildNavigationUri and buildRouteUri preserve 1->2->3->4 order', () {
      final stops = [
        TripPlaceModel(
          id: 'p1',
          tripId: 'trip-p2',
          name: 'Stop 1',
          latitude: 15.555300,
          longitude: 73.751700,
          createdAt: DateTime(2026, 12, 1, 9),
        ),
        TripPlaceModel(
          id: 'p2',
          tripId: 'trip-p2',
          name: 'Stop 2',
          latitude: 15.580100,
          longitude: 73.740200,
          createdAt: DateTime(2026, 12, 1, 10),
        ),
        TripPlaceModel(
          id: 'p3',
          tripId: 'trip-p2',
          name: 'Stop 3',
          latitude: 15.595000,
          longitude: 73.738000,
          createdAt: DateTime(2026, 12, 1, 11),
        ),
        TripPlaceModel(
          id: 'p4',
          tripId: 'trip-p2',
          name: 'Stop 4',
          latitude: 15.610000,
          longitude: 73.735000,
          createdAt: DateTime(2026, 12, 1, 12),
        ),
      ];

      final navUri = stops.first.buildNavigationUri();
      expect(navUri.path, equals('/maps/dir/'));
      expect(navUri.queryParameters['api'], equals('1'));
      expect(navUri.queryParameters['destination'], equals('15.555300,73.751700'));
      expect(navUri.queryParameters['travelmode'], equals('driving'));

      final routeFromGps = TripPlaceModel.buildRouteUri(
        stops,
        startFromCurrentLocation: true,
      )!;
      expect(routeFromGps.path, equals('/maps/dir/'));
      expect(routeFromGps.queryParameters.containsKey('origin'), isFalse);
      expect(
        routeFromGps.queryParameters['waypoints'],
        equals('15.555300,73.751700|15.580100,73.740200|15.595000,73.738000'),
      );
      expect(
        routeFromGps.queryParameters['destination'],
        equals('15.610000,73.735000'),
      );
      expect(routeFromGps.queryParameters['travelmode'], equals('driving'));

      final routeFromStop1 = TripPlaceModel.buildRouteUri(
        stops,
        startFromCurrentLocation: false,
      )!;
      expect(
        routeFromStop1.queryParameters['origin'],
        equals('15.555300,73.751700'),
      );
      expect(
        routeFromStop1.queryParameters['waypoints'],
        equals('15.580100,73.740200|15.595000,73.738000'),
      );
      expect(
        routeFromStop1.queryParameters['destination'],
        equals('15.610000,73.735000'),
      );
    });

    test('MapTileStyle and sanitizeCityHint resolve Geoapify endpoints cleanly',
        () {
      expect(
        MapTileStyle.voyager.primaryUrlTemplate('demo_key'),
        contains('maps.geoapify.com/v1/tile/osm-bright/'),
      );
      expect(
        MapTileStyle.dark.primaryUrlTemplate('demo_key'),
        contains('maps.geoapify.com/v1/tile/dark-matter-purple-roads/'),
      );
      expect(MapTileStyle.voyager.subdomainsFor('demo_key'), isEmpty);
      expect(MapTileStyle.voyager.subdomainsFor(null), isNotEmpty);
      expect(
        PlaceLookupService.sanitizeCityHint('Goa Trip 2026'),
        equals('Goa'),
      );
      expect(MapApiConfig.envGeoapifyApiKey, isEmpty);
      expect(
        MapTileStyle.voyager.primaryUrlTemplate(null),
        contains('basemaps.cartocdn.com'),
      );
      expect(
        MapTileStyle.dark.primaryUrlTemplate(''),
        contains('dark_all'),
      );
    });
  });

  group('Recurring Expenses UI', () {
    testWidgets('AddEditExpenseScreen toggles recurring daily options cleanly',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tripDetailsProvider('trip-p2')
                .overrideWith((_) => Stream.value(sampleTrip)),
            tripExpensesProvider('trip-p2')
                .overrideWith((_) => Stream.value(const <ExpenseWithSplits>[])),
          ],
          child: const MaterialApp(
            home: AddEditExpenseScreen(tripId: 'trip-p2'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggleChip = find.byKey(const Key('toggle_recurring_chip'));
      await tester.scrollUntilVisible(
        toggleChip,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(toggleChip);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('recurring_options_box')), findsOneWidget);
      expect(find.byKey(const Key('recurring_days_field')), findsOneWidget);
    });
  });

  group('Home Widget, Scheduled Backup & Payment Auto-Log', () {
    test('HomeWidgetSnapshot computes burn % and remaining days accurately', () {
      final snap = HomeWidgetSnapshot.fromTrip(
        sampleTrip,
        now: DateTime(2026, 12, 11),
      );
      expect(snap.tripName, equals('Himalayan Circuit'));
      expect(snap.percentUsed, equals(38)); // 1.5M / 4.0M = 37.5 -> 38%
      expect(snap.daysLeftLabel, equals('2 days left'));
      expect(snap.remainingFormatted, contains('25,000'));
    });

    test('PaymentNotificationParser parses GPay, PhonePe, Apple Pay and rejects credits/OTPs', () {
      final gpay = PaymentNotificationParser.parse(
        title: 'Google Pay',
        body: 'Paid ₹450.00 to Curlies Shack using HDFC Bank',
        packageName: 'com.google.android.apps.nbu.paisa.user',
      );
      expect(gpay, isNotNull);
      expect(gpay!.appName, equals('Google Pay'));
      expect(gpay.merchant, equals('Curlies Shack'));
      expect(gpay.amountPaise, equals(45000));

      final apple = PaymentNotificationParser.parse(
        title: 'Apple Pay',
        body: 'Payment of \$24.50 at Blue Tokai Cafe',
      );
      expect(apple, isNotNull);
      expect(apple!.currencyCode, equals('USD'));
      expect(apple.amountPaise, equals(2450));

      expect(
        PaymentNotificationParser.parse(
          body: 'Credited ₹500 to your account via UPI',
        ),
        isNull,
      );
      expect(
        PaymentNotificationParser.parse(
          body: 'Your OTP for transaction of ₹450 is 839201',
        ),
        isNull,
      );
    });

    test('ScheduledBackupService creates portable snapshot when due', () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final tripRepo = DriftTripRepository(db);
      final expenseRepo = DriftExpenseRepository(db);
      final itineraryRepo = DriftItineraryRepository(db);
      final id = await tripRepo.createTrip(
        name: 'Spiti Drive',
        totalBudgetPaise: 3000000,
        days: 5,
        travelerNames: const ['Aarav', 'Diya'],
      );
      final created = (await tripRepo.getTripById(id))!;

      final storage = _InMemoryCloudBackupStorage();
      final service = ScheduledBackupService(storage: storage);

      final updated = await service.runBackupNow(
        trip: created,
        expenseRepo: expenseRepo,
        itineraryRepo: itineraryRepo,
        currentPrefs: const ScheduledBackupPreferences(enabled: true),
      );

      expect(storage.savedFileName, contains('spiti_drive'));
      expect(storage.savedJson, contains('Spiti Drive'));
      expect(updated.lastSnapshotPath, startsWith('/vault/'));
      expect(updated.isDue(), isFalse);
    });

    testWidgets('ExpenseListScreen displays detected payment banner and Settings shows P2 cards',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final fakeWidgetClient = _FakeHomeWidgetClient();

      final container = ProviderContainer(
        overrides: [
          homeWidgetClientProvider.overrideWithValue(fakeWidgetClient),
          tripExpensesProvider('trip-p2')
              .overrideWith((_) => Stream.value(const <ExpenseWithSplits>[])),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(detectedPaymentsProvider.notifier)
          .ingestNotificationText(
            title: 'Google Pay',
            body: 'Paid ₹680.00 to Fisherman Wharf using ICICI',
            packageName: 'com.google.android.apps.nbu.paisa.user',
          );

      // Hidden by default until user enables Labs in Settings
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ExpenseListScreen(
              trip: sampleTrip.copyWith(recurringCount: 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('detected_payment_banner')), findsNothing);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: SettingsScreen(trip: sampleTrip),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('scheduled_backup_card')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('scheduled_backup_card')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('pin_home_widget_btn')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('home_widget_settings_card')), findsOneWidget);

      expect(
        find.byKey(const Key('payment_autolog_settings_card')),
        findsNothing,
      );

      await tester.scrollUntilVisible(
        find.byKey(const Key('labs_toggle_switch')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('labs_toggle_switch')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('payment_autolog_settings_card')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.byKey(const Key('payment_autolog_settings_card')),
        findsOneWidget,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ExpenseListScreen(
              trip: sampleTrip.copyWith(recurringCount: 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('detected_payment_banner')), findsOneWidget);
      expect(find.textContaining('Fisherman Wharf'), findsOneWidget);
    });

    test('ScheduledBackupService.runIfDue backs up due trips cleanly', () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final tripRepo = DriftTripRepository(db);
      final expenseRepo = DriftExpenseRepository(db);
      final itineraryRepo = DriftItineraryRepository(db);
      await tripRepo.createTrip(
        name: 'Auto Vault Trip',
        totalBudgetPaise: 1500000,
        days: 2,
        travelerNames: const ['Aarav'],
      );

      final storage = _InMemoryCloudBackupStorage();
      final service = ScheduledBackupService(storage: storage);

      final skipped = await service.runIfDue(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        itineraryRepo: itineraryRepo,
        currentPrefs: const ScheduledBackupPreferences(enabled: false),
      );
      expect(storage.savedFileName, isNull);
      expect(skipped.lastBackupAt, isNull);

      final ran = await service.runIfDue(
        tripRepo: tripRepo,
        expenseRepo: expenseRepo,
        itineraryRepo: itineraryRepo,
        currentPrefs: const ScheduledBackupPreferences(enabled: true),
      );
      expect(storage.savedFileName, contains('auto_vault_trip'));
      expect(ran.lastBackupAt, isNotNull);
    });

    testWidgets('Disabling Labs disables native payment listener auto-log flag',
        (tester) async {
      SharedPreferences.setMockInitialValues({'yeetrip_labs_enabled': true});
      final fakeListener = _FakePaymentListenerService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            paymentListenerServiceProvider.overrideWithValue(fakeListener),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SettingsLabsCard()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('labs_toggle_switch')));
      await tester.pumpAndSettle();

      expect(fakeListener.lastEnabled, isFalse);
    });
  });
}
