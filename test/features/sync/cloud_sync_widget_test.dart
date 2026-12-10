import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/core/auth/auth_providers.dart';
import 'package:yeetrip/core/auth/auth_service.dart';
import 'package:yeetrip/core/auth/auth_storage.dart';
import 'package:yeetrip/core/sync/remote_sync_repository.dart';
import 'package:yeetrip/core/sync/sync_engine.dart';
import 'package:yeetrip/core/sync/sync_models.dart';
import 'package:yeetrip/core/sync/sync_providers.dart';
import 'package:yeetrip/core/sync/sync_room_storage.dart';
import 'package:yeetrip/core/sync/trip_invite_codec.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/providers.dart';
import 'package:yeetrip/features/sync/presentation/widgets/cloud_sync_sheet.dart';
import 'package:yeetrip/features/sync/presentation/widgets/join_trip_dialog.dart';
import 'package:yeetrip/features/sync/presentation/widgets/qr_scanner_dialog.dart';
import 'package:yeetrip/features/trips/domain/trip_model.dart';
import 'package:yeetrip/features/settings/presentation/screens/settings_screen.dart';
import 'package:yeetrip/features/trips/presentation/screens/trip_list_screen.dart';

class _TestAuthBackend implements AuthBackend {
  AuthUserSnapshot? _user;

  @override
  AuthUserSnapshot? get currentUser => _user;

  @override
  Future<AuthUserSnapshot> createUserWithEmailAndPassword({
    required String email,
    required String password,
    String? displayName,
  }) async {
    _user = AuthUserSnapshot(
      uid: 'uid_${email.hashCode}',
      displayName: displayName,
      email: email,
      createdAt: DateTime.utc(2026, 12, 8),
    );
    return _user!;
  }

  @override
  Future<String?> getIdToken({bool forceRefresh = false}) async =>
      _user != null ? 'test-id-token' : null;

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {}

  @override
  Future<AuthUserSnapshot> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async =>
      createUserWithEmailAndPassword(email: email, password: password);

  @override
  Future<AuthUserSnapshot> signInWithGoogleCredential({
    required String idToken,
    String? accessToken,
    String? displayName,
  }) async =>
      throw UnimplementedError();

  @override
  Future<AuthUserSnapshot> signInWithPhoneCredential({
    required String verificationId,
    required String smsCode,
    String? displayName,
  }) async =>
      throw UnimplementedError();

  @override
  Future<PhoneBackendOutcome> verifyPhoneNumber({
    required String phoneNumber,
    int? forceResendingToken,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> signOut() async {
    _user = null;
  }

  @override
  Future<void> updateDisplayName(String displayName) async {}
}

class _FakeSyncEngine extends SyncEngine {
  final Map<String, TripSyncRoom> mockRooms = {};
  final _roomController = StreamController<TripSyncRoom?>.broadcast();
  TripWithDetails? joinResult;

  _FakeSyncEngine({
    required super.db,
    required super.remoteSync,
  });

  @override
  TripSyncRoom? getSyncRoom(String tripId) => mockRooms[tripId];

  @override
  Stream<TripSyncRoom?> watchSyncRoom(String tripId) async* {
    yield mockRooms[tripId];
    yield* _roomController.stream;
  }

  @override
  Future<TripSyncRoom> shareTrip(String tripId) async {
    final room = TripSyncRoom(
      tripId: tripId,
      inviteCode: 'GOA-782',
      createdAt: DateTime.now().toUtc(),
      status: SyncStatus.synced,
    );
    mockRooms[tripId] = room;
    _roomController.add(room);
    return room;
  }

  @override
  Future<TripWithDetails> joinTripByCode(String inviteCode) async {
    if (inviteCode != 'GOA-782' && inviteCode != 'MUM-104') {
      throw Exception('Trip with invite code "$inviteCode" was not found.');
    }
    return joinResult ??
        TripWithDetails(
          id: 'trip-joined',
          name: 'Joined Goa Trip',
          totalBudgetPaise: 5000000,
          days: 4,
          createdAt: DateTime.now(),
          travelers: const [Traveler(id: 't-1', tripId: 'trip-joined', name: 'Aarav')],
          categoryAllocations: const {'Stay': 100},
          totalSpentPaise: 0,
        );
  }

  @override
  Future<SyncReport> syncTrip(String tripId) async {
    return SyncReport(
      success: true,
      message: 'Sync completed: 0 pushed, 0 pulled',
      timestamp: DateTime.now().toUtc(),
    );
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  final trip = TripWithDetails(
    id: 'trip-1',
    name: 'Goa Weekend 🌴',
    totalBudgetPaise: 5000000,
    days: 4,
    currency: 'INR',
    createdAt: DateTime.now(),
    travelers: const [
      Traveler(id: 't-1', tripId: 'trip-1', name: 'Aarav'),
    ],
    categoryAllocations: const {
      'Stay': 30,
      'Food': 25,
      'Transport': 20,
      'Activities': 15,
      'Shopping': 5,
      'Buffer': 5,
    },
    totalSpentPaise: 100000,
  );

  group('JoinTripDialog UI Tests', () {
    testWidgets('Validates input, displays error for invalid code, and joins successfully for valid code',
        (tester) async {
      final fakeEngine = _FakeSyncEngine(
        db: AppDatabase(),
        remoteSync: MockRemoteSyncServer(),
      );

      final authStorage = InMemoryAuthStorage();
      final authService = AuthService(
        backend: _TestAuthBackend(),
        storage: authStorage,
      );
      await authService.createAccountWithEmailPassword(
        email: 'tester@gmail.com',
        password: 'password123',
        displayName: 'Tester',
      );
      await authService.updateProfile(defaultUpiVpa: 'tester@okhdfcbank');

      final testDb = AppDatabase(NativeDatabase.memory());
      addTearDown(() => testDb.close());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(testDb),
            syncEngineProvider.overrideWithValue(fakeEngine),
            authServiceProvider.overrideWithValue(authService),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: JoinTripDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Join Trip'), findsWidgets);
      expect(find.byKey(const Key('invite_code_input')), findsOneWidget);
      expect(find.byKey(const Key('scan_invite_qr_btn')), findsOneWidget);

      expect(QrScannerDialog.extractInviteCode('yeetrip://join?code=GOA-782'), 'GOA-782');
      expect(QrScannerDialog.extractInviteCode('goa782'), 'GOA-782');

      // 1. Submit with empty code -> shows validation error
      await tester.tap(find.byKey(const Key('submit_join_trip_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Please enter an invite code'), findsOneWidget);

      // 2. Submit with invalid format -> shows format error
      await tester.enterText(find.byKey(const Key('invite_code_input')), 'INVALID');
      await tester.tap(find.byKey(const Key('submit_join_trip_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Code must be in ABC-123 format'), findsOneWidget);

      // 3. Submit with valid code 'GOA-782'
      await tester.enterText(find.byKey(const Key('invite_code_input')), 'GOA-782');
      await tester.tap(find.byKey(const Key('submit_join_trip_btn')));
      await tester.pumpAndSettle();

      // Dialog dismissed on success
      expect(find.byKey(const Key('invite_code_input')), findsNothing);
    });

    testWidgets('Prompts for authentication when guest attempts to join', (tester) async {
      final fakeEngine = _FakeSyncEngine(
        db: AppDatabase(),
        remoteSync: MockRemoteSyncServer(),
      );

      final authStorage = InMemoryAuthStorage();
      final authService = AuthService(storage: authStorage); // Guest mode

      final testDb = AppDatabase(NativeDatabase.memory());
      addTearDown(() => testDb.close());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(testDb),
            syncEngineProvider.overrideWithValue(fakeEngine),
            authServiceProvider.overrideWithValue(authService),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: JoinTripDialog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('invite_code_input')), 'GOA-782');
      await tester.tap(find.byKey(const Key('submit_join_trip_btn')));
      await tester.pumpAndSettle();

      // Auth modal bottom sheet is displayed
      expect(find.text('Account & Cloud Profile'), findsOneWidget);
    });
  });

  group('CloudSyncSheet UI Tests', () {
    testWidgets('Shows local-only state initially and enables cloud collaboration on tap',
        (tester) async {
      final fakeEngine = _FakeSyncEngine(
        db: AppDatabase(),
        remoteSync: MockRemoteSyncServer(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syncEngineProvider.overrideWithValue(fakeEngine),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: CloudSyncSheet(trip: trip),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cloud Sync & Collaboration'), findsOneWidget);
      expect(find.text('Currently Local Only'), findsOneWidget);
      expect(find.byKey(const Key('enable_cloud_sync_btn')), findsOneWidget);

      // Tap enable cloud collaboration
      await tester.tap(find.byKey(const Key('enable_cloud_sync_btn')));
      await tester.pumpAndSettle();

      // Should now display invite code 'GOA-782', QR code, and Sync Now button
      expect(find.text('GOA-782'), findsOneWidget);
      expect(find.byKey(const Key('trip_share_qr_code')), findsOneWidget);
      expect(find.byKey(const Key('copy_invite_code_btn')), findsOneWidget);
      expect(find.byKey(const Key('share_invite_code_btn')), findsOneWidget);
      expect(find.byKey(const Key('sync_now_btn')), findsOneWidget);
      expect(find.text('All changes synced to cloud'), findsOneWidget);

      // Tap Sync Now
      await tester.tap(find.byKey(const Key('sync_now_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Sync completed: 0 pushed, 0 pulled'), findsOneWidget);
    });
  });

  group('TripListScreen & SettingsScreen Cloud Sync Integration Tests', () {
    testWidgets('TripListScreen renders join trip button in AppBar and opens dialog',
        (tester) async {
      final authStorage = InMemoryAuthStorage();
      final authService = AuthService(
        backend: _TestAuthBackend(),
        storage: authStorage,
      );
      await authService.createAccountWithEmailPassword(
        email: 'tester@gmail.com',
        password: 'password123',
        displayName: 'Tester',
      );
      await authService.updateProfile(defaultUpiVpa: 'tester@okhdfcbank');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(authService),
            tripsStreamProvider.overrideWith((ref) => Stream.value([trip])),
          ],
          child: const MaterialApp(
            home: TripListScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final joinBtn = find.byKey(const Key('join_trip_code_btn'));
      expect(joinBtn, findsOneWidget);

      await tester.tap(joinBtn);
      await tester.pumpAndSettle();

      expect(find.byType(JoinTripDialog), findsOneWidget);
    });

    testWidgets('SettingsScreen renders Cloud Sync & Collaboration Card and opens sheet',
        (tester) async {
      final fakeEngine = _FakeSyncEngine(
        db: AppDatabase(),
        remoteSync: MockRemoteSyncServer(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syncEngineProvider.overrideWithValue(fakeEngine),
            tripExpensesProvider(trip.id).overrideWith((ref) => Stream.value([])),
          ],
          child: MaterialApp(
            home: SettingsScreen(trip: trip),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cloud_sync_card')), findsOneWidget);
      expect(find.text('Cloud Sync & Collaboration'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();

      final openSheetBtn = find.byKey(const Key('open_cloud_sync_sheet_btn'));
      expect(openSheetBtn, findsOneWidget);

      await tester.tap(openSheetBtn);
      await tester.pumpAndSettle();

      expect(find.byType(CloudSyncSheet), findsOneWidget);
    });

    testWidgets('JoinTripDialog imports full offline yeetrip://join?code=...&p=... invite link',
        (tester) async {
      final storage = InMemorySyncRoomStorage();
      final testDb = AppDatabase(NativeDatabase.memory());
      addTearDown(() => testDb.close());

      final authStorage = InMemoryAuthStorage();
      final authService = AuthService(
        backend: _TestAuthBackend(),
        storage: authStorage,
      );
      await authService.createAccountWithEmailPassword(
        email: 'rohan@gmail.com',
        password: 'password123',
        displayName: 'Rohan',
      );
      await authService.updateProfile(defaultUpiVpa: 'rohan@okhdfcbank');

      final createdAt = DateTime.utc(2026, 12, 1, 9, 0);
      final snapshot = RemoteTripSnapshot(
        inviteCode: 'SPITI-2',
        trip: SyncEntityRecord(
          entityId: 'trip-spiti-99',
          entityType: SyncEntityType.trip,
          tripId: 'trip-spiti-99',
          version: 1,
          updatedAt: createdAt,
          data: {
            'name': 'Spiti Roadtrip',
            'totalBudgetPaise': 4500000,
            'days': 6,
            'currency': 'INR',
            'createdAt': createdAt.toIso8601String(),
            'categoryAllocations': const {
              'Stay': 30,
              'Food': 25,
              'Transport': 25,
              'Activities': 10,
              'Shopping': 5,
              'Buffer': 5,
            },
          },
        ),
        travelers: [
          SyncEntityRecord(
            entityId: 'tr-host-1',
            entityType: SyncEntityType.traveler,
            tripId: 'trip-spiti-99',
            version: 1,
            updatedAt: createdAt,
            data: const {'name': 'Aarav', 'upiVpa': 'aarav@upi'},
          ),
        ],
        expenses: const [],
      );
      // Adjust inviteCode to strict ABC-123 format for codec
      final validSnapshot = RemoteTripSnapshot(
        inviteCode: 'SPI-202',
        trip: snapshot.trip,
        travelers: snapshot.travelers,
        expenses: snapshot.expenses,
      );
      final link = TripInviteCodec.encodeFullUri(validSnapshot);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(testDb),
            syncRoomStorageProvider.overrideWithValue(storage),
            authServiceProvider.overrideWithValue(authService),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: JoinTripDialog(initialInviteInput: link),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('embedded_invite_preview')), findsOneWidget);
      expect(find.textContaining('Spiti Roadtrip'), findsOneWidget);

      await tester.tap(find.byKey(const Key('submit_join_trip_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('invite_code_input')), findsNothing);
      final joinedTrip = await (testDb.select(testDb.trips)
            ..where((t) => t.id.equals('trip-spiti-99')))
          .getSingleOrNull();
      expect(joinedTrip, isNotNull);
      expect(joinedTrip!.name, 'Spiti Roadtrip');
    });
  });
}
