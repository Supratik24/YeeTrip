import 'dart:convert';
import 'dart:io';

import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/core/sync/local_share_server.dart';
import 'package:yeetrip/core/sync/remote_sync_repository.dart';
import 'package:yeetrip/core/sync/rest_remote_sync_repository.dart';
import 'package:yeetrip/core/sync/sync_engine.dart';
import 'package:yeetrip/core/sync/sync_models.dart';
import 'package:yeetrip/core/sync/sync_room_storage.dart';
import 'package:yeetrip/data/local/app_database.dart';
import 'package:yeetrip/data/repositories/expense_comment_repository.dart';
import 'package:yeetrip/data/repositories/expense_repository.dart';
import 'package:yeetrip/data/repositories/itinerary_repository.dart';
import 'package:yeetrip/data/repositories/recurring_expense_repository.dart';
import 'package:yeetrip/data/repositories/trip_place_repository.dart';
import 'package:yeetrip/data/repositories/trip_repository.dart';
import 'package:yeetrip/features/expenses/domain/expense_model.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase dbA;
  late AppDatabase dbB;
  late MockRemoteSyncServer remoteServer;
  late SyncEngine engineA;
  late SyncEngine engineB;
  late DriftTripRepository tripRepoA;

  setUp(() {
    dbA = AppDatabase(NativeDatabase.memory());
    dbB = AppDatabase(NativeDatabase.memory());
    remoteServer = MockRemoteSyncServer();

    engineA = SyncEngine(db: dbA, remoteSync: remoteServer);
    engineB = SyncEngine(db: dbB, remoteSync: remoteServer);

    tripRepoA = DriftTripRepository(dbA);
  });

  tearDown(() async {
    await dbA.close();
    await dbB.close();
  });

  group('SyncEngine - Cloud Room & Multi-Device Sync Tests', () {
    test('generateInviteCode produces a secure high-entropy code', () {
      final code1 = remoteServer.generateInviteCode('Goa Beach');
      expect(code1, matches(RegExp(r'^GOA(-[2-9A-HJ-KMNP-Z]{4}){3}$')));

      final code2 = remoteServer.generateInviteCode('MUMBAI');
      expect(code2.startsWith('MUM-'), isTrue);
    });

    test('Device A creates trip, shares it to cloud, and Device B joins using invite code', () async {
      // 1. Device A creates trip locally
      final tripId = await tripRepoA.createTrip(
        name: 'Goa Trip 🌴',
        totalBudgetPaise: 5000000,
        days: 4,
        travelerNames: ['Aarav', 'Diya'],
      );

      // 2. Device A shares trip to cloud
      final roomA = await engineA.shareTrip(tripId);
      expect(roomA.inviteCode, isNotEmpty);
      expect(roomA.status, equals(SyncStatus.synced));

      // 3. Device B joins trip using Device A's invite code
      final tripOnB = await engineB.joinTripByCode(roomA.inviteCode);
      expect(tripOnB.id, equals(tripId));
      expect(tripOnB.name, equals('Goa Trip 🌴'));
      expect(tripOnB.totalBudgetPaise, equals(5000000));
      expect(tripOnB.days, equals(4));
      expect(tripOnB.travelers.length, equals(2));
      expect(tripOnB.travelers.map((t) => t.name), containsAll(['Aarav', 'Diya']));

      // Verify trip was persisted in Device B's local database
      final storedB = await (dbB.select(dbB.trips)..where((t) => t.id.equals(tripId))).getSingle();
      expect(storedB.name, equals('Goa Trip 🌴'));
    });

    test('Bidirectional syncing: Device B adds an expense and Device A pulls it', () async {
      // 1. Setup shared trip
      final tripId = await tripRepoA.createTrip(
        name: 'Manali Snow ❄️',
        totalBudgetPaise: 8000000,
        days: 5,
        travelerNames: ['Kabir', 'Rohan'],
      );

      final roomA = await engineA.shareTrip(tripId);
      final tripB = await engineB.joinTripByCode(roomA.inviteCode);
      final kabirId = tripB.travelers.firstWhere((t) => t.name == 'Kabir').id;

      // 2. Device B records a local expense and adds to sync queue
      const expenseId = 'exp-b-1';
      engineB.recordLocalExpenseChange(
        tripId: tripId,
        expenseId: expenseId,
        operation: SyncOperationType.create,
        data: {
          'description': 'Snow Boots Rental',
          'amountPaise': 240000,
          'category': 'Activities',
          'paidBy': kabirId,
          'source': 'manual',
          'confirmed': true,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'splits': [
            {'travelerId': kabirId, 'sharePaise': 240000},
          ],
        },
      );

      expect(engineB.queue.countForTrip(tripId), equals(1));

      // 3. Device B syncs to push the expense to cloud
      final reportB = await engineB.syncTrip(tripId);
      expect(reportB.success, isTrue);
      expect(reportB.itemsPushed, equals(1));
      expect(engineB.queue.countForTrip(tripId), equals(0));

      // 4. Device A syncs to pull Device B's expense
      final reportA = await engineA.syncTrip(tripId);
      expect(reportA.success, isTrue);
      expect(reportA.itemsPulled, greaterThanOrEqualTo(1));

      // 5. Verify Device A's local SQLite has the expense
      final expRow = await (dbA.select(dbA.expenses)..where((e) => e.id.equals(expenseId))).getSingle();
      expect(expRow.description, equals('Snow Boots Rental'));
      expect(expRow.amountPaise, equals(240000));
      expect(expRow.category, equals('Activities'));
    });

    test('Offline queuing: changes queued while offline are synced when back online', () async {
      final tripId = await tripRepoA.createTrip(
        name: 'Jaipur Forts 🏰',
        totalBudgetPaise: 4000000,
        days: 3,
        travelerNames: ['Aarav'],
      );
      await engineA.shareTrip(tripId);

      // Simulate network disconnected
      remoteServer.setOnline(false);

      final aarav = await (dbA.select(dbA.travelers)..where((t) => t.tripId.equals(tripId))).getSingle();

      // Queue an expense while offline
      engineA.recordLocalExpenseChange(
        tripId: tripId,
        expenseId: 'exp-offline-1',
        operation: SyncOperationType.create,
        data: {
          'description': 'Amber Fort Ticket',
          'amountPaise': 50000,
          'category': 'Activities',
          'paidBy': aarav.id,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'splits': [
            {'travelerId': aarav.id, 'sharePaise': 50000},
          ],
        },
      );

      expect(engineA.queue.countForTrip(tripId), equals(1));

      // Attempt sync while offline -> should report offline and keep queue intact
      final offlineReport = await engineA.syncTrip(tripId);
      expect(offlineReport.success, isFalse);
      expect(engineA.getSyncRoom(tripId)?.status, equals(SyncStatus.offline));
      expect(engineA.queue.countForTrip(tripId), equals(1));

      // Reconnect network
      remoteServer.setOnline(true);

      // Sync again -> flushes queue
      final onlineReport = await engineA.syncTrip(tripId);
      expect(onlineReport.success, isTrue);
      expect(onlineReport.itemsPushed, equals(1));
      expect(engineA.queue.countForTrip(tripId), equals(0));
      expect(engineA.getSyncRoom(tripId)?.status, equals(SyncStatus.synced));
    });

    test('Deletions propagate via tombstones', () async {
      final tripId = await tripRepoA.createTrip(
        name: 'Kerala Backwaters ⛵',
        totalBudgetPaise: 6000000,
        days: 4,
        travelerNames: ['Diya'],
      );
      final room = await engineA.shareTrip(tripId);
      final tripB = await engineB.joinTripByCode(room.inviteCode);

      // Device A creates an expense and syncs
      const expId = 'exp-boat-1';
      engineA.recordLocalExpenseChange(
        tripId: tripId,
        expenseId: expId,
        operation: SyncOperationType.create,
        data: {
          'description': 'Houseboat Ride',
          'amountPaise': 350000,
          'category': 'Stay',
          'paidBy': tripB.travelers.first.id,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'splits': <Map<String, dynamic>>[],
        },
      );
      await engineA.syncTrip(tripId);

      // Device B syncs and gets the expense
      await engineB.syncTrip(tripId);
      var bExpenses = await (dbB.select(dbB.expenses)..where((e) => e.id.equals(expId))).get();
      expect(bExpenses.length, equals(1));

      // Device A deletes the expense and syncs
      engineA.recordLocalExpenseChange(
        tripId: tripId,
        expenseId: expId,
        operation: SyncOperationType.delete,
        data: {},
      );
      await engineA.syncTrip(tripId);

      // Device B syncs -> tombstone deletes the expense from Device B's local SQLite
      await engineB.syncTrip(tripId);
      bExpenses = await (dbB.select(dbB.expenses)..where((e) => e.id.equals(expId))).get();
      expect(bExpenses.isEmpty, isTrue);
    });

    test('Bidirectional live LAN push & pull + repository mutation hook', () async {
      final storageHost = InMemorySyncRoomStorage();
      final storagePeer = InMemorySyncRoomStorage();
      final remoteHost = HybridRemoteSyncRepository(storage: storageHost);
      final remotePeer = HybridRemoteSyncRepository(storage: storagePeer);
      final hostEngine = SyncEngine(
        db: dbA,
        remoteSync: remoteHost,
        roomStorage: storageHost,
      );
      final peerEngine = SyncEngine(
        db: dbB,
        remoteSync: remotePeer,
        roomStorage: storagePeer,
      );

      final hostExpenseRepo = DriftExpenseRepository(
        dbA,
        null,
        ({
          required String tripId,
          required String expenseId,
          required bool isDelete,
          Map<String, dynamic>? data,
        }) {
          hostEngine.onLocalExpenseRepositoryChange(
            tripId: tripId,
            expenseId: expenseId,
            operation:
                isDelete ? SyncOperationType.delete : SyncOperationType.update,
            data: data ?? const {},
          );
        },
      );
      final peerExpenseRepo = DriftExpenseRepository(
        dbB,
        null,
        ({
          required String tripId,
          required String expenseId,
          required bool isDelete,
          Map<String, dynamic>? data,
        }) {
          peerEngine.onLocalExpenseRepositoryChange(
            tripId: tripId,
            expenseId: expenseId,
            operation:
                isDelete ? SyncOperationType.delete : SyncOperationType.update,
            data: data ?? const {},
          );
        },
      );

      final tripId = await tripRepoA.createTrip(
        name: 'Coorg Coffee',
        totalBudgetPaise: 3000000,
        days: 3,
        travelerNames: ['HostUser'],
      );
      final roomHost = await hostEngine.shareTrip(tripId);
      final snapHost = await hostEngine.buildTripSnapshot(
        tripId,
        inviteCode: roomHost.inviteCode,
      );

      final server = LocalShareServer();
      hostEngine.onLiveSnapshotUpdated = server.updateLiveSnapshot;
      final url = await server.start(
        snapHost,
        onSnapshotRequested: (id) =>
            hostEngine.buildTripSnapshot(id, inviteCode: roomHost.inviteCode),
        onPushItems: hostEngine.receiveLanPush,
      );
      if (url == null) {
        await server.stop();
        return; // Headless env without non-loopback NIC
      }
      addTearDown(server.stop);

      final peerAddress = '127.0.0.1:${server.port}/${server.secret}';
      final fetched = await LocalShareServer.fetchFromHost(peerAddress);
      final joinedTrip = await peerEngine.joinFromSnapshot(
        fetched,
        joiningTravelerName: 'FriendUser',
        joiningTravelerUpi: 'friend@upi',
      );
      await peerEngine.attachLanHost(joinedTrip.id, peerAddress);

      final hostUser = (await (dbA.select(dbA.travelers)
                ..where((t) => t.tripId.equals(tripId)))
              .get())
          .first;
      await hostExpenseRepo.addExpense(
        tripId: tripId,
        description: 'Host Filter Coffee',
        amountPaise: 15000,
        category: 'Food',
        paidBy: hostUser.id,
        createdAt: DateTime.now(),
        splits: [
          ExpenseSplitModel(
            expenseId: '',
            travelerId: hostUser.id,
            sharePaise: 15000,
          ),
        ],
      );

      // Give async repo hook a brief microtask to flush queue, then sync Peer -> receives Host expense
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final pullRes = await peerEngine.syncTrip(tripId);
      expect(pullRes.success, isTrue);

      final peerExpenses = await peerExpenseRepo.getExpenses(tripId);
      expect(
        peerExpenses.any((e) => e.description == 'Host Filter Coffee'),
        isTrue,
      );

      // Peer adds expense -> sync pushes to Host immediately
      await peerExpenseRepo.addExpense(
        tripId: tripId,
        description: 'Peer Homestay Advance',
        amountPaise: 120000,
        category: 'Stay',
        paidBy: hostUser.id,
        createdAt: DateTime.now(),
        splits: [
          ExpenseSplitModel(
            expenseId: '',
            travelerId: hostUser.id,
            sharePaise: 120000,
          ),
        ],
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await peerEngine.syncTrip(tripId);

      final hostExpenses = await hostExpenseRepo.getExpenses(tripId);
      expect(
        hostExpenses.any((e) => e.description == 'Peer Homestay Advance'),
        isTrue,
      );
    });

    test('Default cloud config is active unless explicitly disabled', () {
      final def = SharedPrefsSyncRoomStorage.defaultCloudConfig;
      expect(def.isConfigured, isTrue);
      expect(def.normalizedUrl, startsWith('https://'));

      const disabled = CloudBackendConfig(
        serverUrl: 'https://yeetrip-sync-default-rtdb.firebaseio.com',
        disabledExplicitly: true,
      );
      expect(disabled.isConfigured, isFalse);
      expect(disabled.normalizedUrl, isEmpty);
    });

    test('HybridRemoteSyncRepository attaches Firebase ID token as auth param and writes member UID', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? capturedAuthQuery;
      Map<String, dynamic>? capturedRoomBody;
      final roomStore = <String, dynamic>{};

      server.listen((req) async {
        capturedAuthQuery = req.uri.queryParameters['auth'];
        if (req.method == 'GET') {
          final code = req.uri.pathSegments[1].replaceAll('.json', '');
          if (!roomStore.containsKey(code)) {
            req.response
              ..statusCode = HttpStatus.notFound
              ..write('null');
          } else {
            req.response
              ..statusCode = HttpStatus.ok
              ..write(jsonEncode(roomStore[code]));
          }
        } else if (req.method == 'PUT') {
          final body = await utf8.decodeStream(req);
          final code = req.uri.pathSegments[1].replaceAll('.json', '');
          capturedRoomBody = jsonDecode(body) as Map<String, dynamic>;
          roomStore[code] = capturedRoomBody;
          req.response
            ..statusCode = HttpStatus.ok
            ..write(body);
        }
        await req.response.close();
      });

      final repo = HybridRemoteSyncRepository(
        storage: InMemorySyncRoomStorage(),
        initialConfig: CloudBackendConfig(
          serverUrl: 'http://127.0.0.1:${server.port}',
        ),
        authTokenProvider: ({bool forceRefresh = false}) async =>
            'firebase-live-jwt',
        currentUidProvider: () => 'uid-host-123',
      );

      final now = DateTime.utc(2026, 12, 8, 12, 0);
      final code = await repo.createSyncRoom(
        tripId: 'trip-auth-1',
        tripName: 'Ooty Hills',
        initialTripRecord: SyncEntityRecord(
          entityId: 'trip-auth-1',
          entityType: SyncEntityType.trip,
          tripId: 'trip-auth-1',
          version: 1,
          updatedAt: now,
          data: {
            'name': 'Ooty Hills',
            'totalBudgetPaise': 2000000,
            'days': 2,
            'currency': 'INR',
            'createdAt': now.toIso8601String(),
          },
        ),
        initialTravelers: [
          SyncEntityRecord(
            entityId: 'tr-1',
            entityType: SyncEntityType.traveler,
            tripId: 'trip-auth-1',
            version: 1,
            updatedAt: now,
            data: const {'name': 'Aarav'},
          ),
        ],
      );

      expect(code, isNotEmpty);
      expect(capturedAuthQuery, equals('firebase-live-jwt'));
      expect(capturedRoomBody?['members'], equals({'uid-host-123': true}));
    });

    test('repository hooks sync trip edits, allocations, itinerary, places, comments, and recurring rules and leaveRoom disconnects',
        () async {
      final wiredTripRepoA = DriftTripRepository(
        dbA,
        null,
        engineA.onLocalEntityRepositoryChange,
      );
      final wiredExpenseRepoA = DriftExpenseRepository(
        dbA,
        null,
        ({
          required String tripId,
          required String expenseId,
          required bool isDelete,
          Map<String, dynamic>? data,
        }) {
          unawaited(
            engineA.onLocalExpenseRepositoryChange(
              tripId: tripId,
              expenseId: expenseId,
              operation:
                  isDelete ? SyncOperationType.delete : SyncOperationType.update,
              data: data ?? const {},
            ),
          );
        },
      );
      final wiredItineraryRepoA = DriftItineraryRepository(
        dbA,
        null,
        engineA.onLocalEntityRepositoryChange,
      );
      final wiredPlaceRepoA = DriftTripPlaceRepository(
        dbA,
        null,
        engineA.onLocalEntityRepositoryChange,
      );
      final wiredCommentRepoA = DriftExpenseCommentRepository(
        dbA,
        null,
        engineA.onLocalEntityRepositoryChange,
      );
      final wiredRecurringRepoA = DriftRecurringExpenseRepository(
        dbA,
        null,
        null,
        engineA.onLocalEntityRepositoryChange,
      );

      final tripId = await wiredTripRepoA.createTrip(
        name: 'Coorg Mist',
        totalBudgetPaise: 2000000,
        days: 3,
        travelerNames: const ['Aarav', 'Diya'],
      );
      final room = await engineA.shareTrip(tripId);
      await engineB.joinTripByCode(room.inviteCode);

      final tripA = (await wiredTripRepoA.getTripById(tripId))!;
      final aarav = tripA.travelers.firstWhere((t) => t.name == 'Aarav');
      final diya = tripA.travelers.firstWhere((t) => t.name == 'Diya');

      await wiredTripRepoA.updateTripDetails(
        tripId: tripId,
        name: 'Coorg Coffee Escape',
        totalBudgetPaise: 2500000,
        days: 4,
      );
      await wiredTripRepoA.updateCategoryAllocations(tripId, const {
        'Stay': 45,
        'Food': 25,
        'Transport': 15,
        'Activities': 5,
        'Shopping': 5,
        'Buffer': 5,
      });
      await wiredTripRepoA.addTraveler(tripId: tripId, name: 'Kabir');
      await wiredItineraryRepoA.addItem(
        tripId: tripId,
        dayNumber: 1,
        title: 'Abbey Falls Visit',
        location: 'Madikeri',
      );
      await wiredPlaceRepoA.addPlace(
        tripId: tripId,
        name: 'Raja Seat',
        latitude: 12.4184,
        longitude: 75.7382,
      );
      final expId = await wiredExpenseRepoA.addExpense(
        tripId: tripId,
        description: 'Estate Homestay',
        amountPaise: 400000,
        category: 'Stay',
        paidBy: aarav.id,
        createdAt: DateTime(2026, 12, 10),
        splits: [
          ExpenseSplitModel(
            expenseId: '',
            travelerId: aarav.id,
            sharePaise: 200000,
          ),
          ExpenseSplitModel(
            expenseId: '',
            travelerId: diya.id,
            sharePaise: 200000,
          ),
        ],
      );
      await wiredCommentRepoA.addComment(
        expenseId: expId,
        tripId: tripId,
        authorName: 'Diya',
        body: 'Includes breakfast!',
      );
      await wiredRecurringRepoA.createRuleAndLogDue(
        tripId: tripId,
        description: 'Scooter Rental',
        amountPaise: 60000,
        category: 'Transport',
        paidBy: aarav.id,
        splits: [
          ExpenseSplitModel(
            expenseId: '',
            travelerId: aarav.id,
            sharePaise: 30000,
          ),
          ExpenseSplitModel(
            expenseId: '',
            travelerId: diya.id,
            sharePaise: 30000,
          ),
        ],
        totalDays: 3,
        startDate: DateTime(2026, 12, 10),
      );

      await engineA.syncTrip(tripId);
      final reportB = await engineB.syncTrip(tripId);
      expect(reportB.success, isTrue);

      final tripBRepo = DriftTripRepository(dbB);
      final tripB = await tripBRepo.getTripById(tripId);
      expect(tripB, isNotNull);
      expect(tripB!.name, equals('Coorg Coffee Escape'));
      expect(tripB.totalBudgetPaise, equals(2500000));
      expect(tripB.categoryAllocations['Stay'], equals(45));
      expect(tripB.travelers.map((t) => t.name), contains('Kabir'));

      final itineraryB = await DriftItineraryRepository(dbB).getItinerary(tripId);
      expect(itineraryB.map((i) => i.title), contains('Abbey Falls Visit'));

      final placesB = await DriftTripPlaceRepository(dbB).getPlaces(tripId);
      expect(placesB.map((p) => p.name), contains('Raja Seat'));

      final commentsB =
          await DriftExpenseCommentRepository(dbB).getCommentsForExpense(expId);
      expect(commentsB.map((c) => c.body), contains('Includes breakfast!'));

      final recurringB =
          await DriftRecurringExpenseRepository(dbB).getRules(tripId);
      expect(recurringB.map((r) => r.description), contains('Scooter Rental'));

      var leftNotified = false;
      engineB.onRoomLeft = (id) {
        if (id == tripId) leftNotified = true;
      };
      await engineB.leaveRoom(tripId);
      expect(leftNotified, isTrue);
      expect(engineB.getSyncRoom(tripId), isNull);
      expect(await tripBRepo.getTripById(tripId), isNotNull);
    });

    test('simultaneous expense entry on two devices preserves both entries and reconciles split changes',
        () async {
      final wiredTripRepoA = DriftTripRepository(
        dbA,
        null,
        engineA.onLocalEntityRepositoryChange,
      );
      DriftExpenseRepository wireExpenseRepo(AppDatabase db, SyncEngine eng) {
        return DriftExpenseRepository(
          db,
          null,
          ({
            required String tripId,
            required String expenseId,
            required bool isDelete,
            Map<String, dynamic>? data,
          }) {
            return eng.onLocalExpenseRepositoryChange(
              tripId: tripId,
              expenseId: expenseId,
              operation:
                  isDelete ? SyncOperationType.delete : SyncOperationType.update,
              data: data ?? const {},
            );
          },
        );
      }

      final expenseRepoA = wireExpenseRepo(dbA, engineA);
      final expenseRepoB = wireExpenseRepo(dbB, engineB);

      final tripId = await wiredTripRepoA.createTrip(
        name: 'Simultaneous Goa',
        totalBudgetPaise: 5000000,
        days: 3,
        travelerNames: const ['Aarav', 'Diya'],
      );
      final room = await engineA.shareTrip(tripId);
      final tripB = await engineB.joinTripByCode(room.inviteCode);
      final aaravId = tripB.travelers.firstWhere((t) => t.name == 'Aarav').id;
      final diyaId = tripB.travelers.firstWhere((t) => t.name == 'Diya').id;

      // Both phones enter different expenses at the exact same time
      late String expAId;
      late String expBId;
      await Future.wait([
        expenseRepoA
            .addExpense(
              tripId: tripId,
              description: 'Ferry Tickets',
              amountPaise: 100000,
              category: 'Transport',
              paidBy: aaravId,
              createdAt: DateTime.utc(2026, 12, 28, 10, 0),
              splits: [
                ExpenseSplitModel(
                  expenseId: '',
                  travelerId: aaravId,
                  sharePaise: 50000,
                ),
                ExpenseSplitModel(
                  expenseId: '',
                  travelerId: diyaId,
                  sharePaise: 50000,
                ),
              ],
            )
            .then((id) => expAId = id),
        expenseRepoB
            .addExpense(
              tripId: tripId,
              description: 'Beach Shack Lunch',
              amountPaise: 140000,
              category: 'Food',
              paidBy: diyaId,
              createdAt: DateTime.utc(2026, 12, 28, 10, 0),
              splits: [
                ExpenseSplitModel(
                  expenseId: '',
                  travelerId: aaravId,
                  sharePaise: 70000,
                ),
                ExpenseSplitModel(
                  expenseId: '',
                  travelerId: diyaId,
                  sharePaise: 70000,
                ),
              ],
            )
            .then((id) => expBId = id),
      ]);

      // Both sync concurrently, then do a final convergence pull
      await Future.wait([
        engineA.syncTrip(tripId),
        engineB.syncTrip(tripId),
      ]);
      await engineA.syncTrip(tripId);
      await engineB.syncTrip(tripId);

      final allA = await expenseRepoA.getExpenses(tripId);
      final allB = await expenseRepoB.getExpenses(tripId);
      expect(allA.length, equals(2));
      expect(allB.length, equals(2));
      expect(allA.map((e) => e.id), containsAll([expAId, expBId]));
      expect(allB.map((e) => e.id), containsAll([expAId, expBId]));

      // Now Phone A changes ONLY splits & tags on expAId without changing description/amount
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await expenseRepoA.updateExpense(
        expenseId: expAId,
        description: 'Ferry Tickets',
        amountPaise: 100000,
        category: 'Transport',
        paidBy: aaravId,
        createdAt: DateTime.utc(2026, 12, 28, 10, 0),
        tags: const ['ferry'],
        splits: [
          ExpenseSplitModel(
            expenseId: expAId,
            travelerId: aaravId,
            sharePaise: 30000,
          ),
          ExpenseSplitModel(
            expenseId: expAId,
            travelerId: diyaId,
            sharePaise: 70000,
          ),
        ],
      );
      await engineA.syncTrip(tripId);
      await engineB.syncTrip(tripId);

      final syncedOnB = (await expenseRepoB.getExpenses(tripId))
          .firstWhere((e) => e.id == expAId);
      expect(syncedOnB.tags, contains('ferry'));
      expect(
        syncedOnB.splits.firstWhere((s) => s.travelerId == diyaId).sharePaise,
        equals(70000),
      );
    });

    test('expense queued mid-flight automatically triggers a follow-up sync sweep',
        () async {
      final slowServer = _DelayedPushRemoteSyncServer(
        delay: const Duration(milliseconds: 40),
      );
      final slowEngine = SyncEngine(db: dbA, remoteSync: slowServer);
      final wiredTripRepo = DriftTripRepository(
        dbA,
        null,
        slowEngine.onLocalEntityRepositoryChange,
      );
      final wiredExpenseRepo = DriftExpenseRepository(
        dbA,
        null,
        ({
          required String tripId,
          required String expenseId,
          required bool isDelete,
          Map<String, dynamic>? data,
        }) {
          return slowEngine.onLocalExpenseRepositoryChange(
            tripId: tripId,
            expenseId: expenseId,
            operation:
                isDelete ? SyncOperationType.delete : SyncOperationType.update,
            data: data ?? const {},
          );
        },
      );

      final tripId = await wiredTripRepo.createTrip(
        name: 'Slow Net Trip',
        totalBudgetPaise: 3000000,
        days: 2,
        travelerNames: const ['Aarav'],
      );
      final room = await slowEngine.shareTrip(tripId);
      final aarav = (await (dbA.select(dbA.travelers)
            ..where((t) => t.tripId.equals(tripId)))
          .get())
          .first;

      await wiredExpenseRepo.addExpense(
        tripId: tripId,
        description: 'Entry 1',
        amountPaise: 10000,
        category: 'Food',
        paidBy: aarav.id,
        createdAt: DateTime.utc(2026, 12, 28, 11, 0),
        splits: [
          ExpenseSplitModel(
            expenseId: '',
            travelerId: aarav.id,
            sharePaise: 10000,
          ),
        ],
      );

      // Start sync for Entry 1, then immediately add Entry 2 while sync is in flight
      final firstSync = slowEngine.syncTrip(tripId);
      await wiredExpenseRepo.addExpense(
        tripId: tripId,
        description: 'Entry 2',
        amountPaise: 20000,
        category: 'Food',
        paidBy: aarav.id,
        createdAt: DateTime.utc(2026, 12, 28, 11, 1),
        splits: [
          ExpenseSplitModel(
            expenseId: '',
            travelerId: aarav.id,
            sharePaise: 20000,
          ),
        ],
      );

      await firstSync;
      await Future<void>.delayed(const Duration(milliseconds: 140));

      final remoteSnap = await slowServer.fetchTripByInviteCode(room.inviteCode);
      expect(remoteSnap!.expenses.length, equals(2));
      expect(slowEngine.queue.countForTrip(tripId), equals(0));
    });
  });
}

class _DelayedPushRemoteSyncServer extends MockRemoteSyncServer {
  final Duration delay;

  _DelayedPushRemoteSyncServer({required this.delay});

  @override
  Future<SyncReport> pushChanges({
    required String inviteCode,
    required List<SyncQueueItem> queueItems,
  }) async {
    await Future<void>.delayed(delay);
    return super.pushChanges(inviteCode: inviteCode, queueItems: queueItems);
  }
}
