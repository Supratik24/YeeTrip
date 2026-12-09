import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/core/sync/remote_sync_repository.dart';
import 'package:yeetrip/core/sync/rest_remote_sync_repository.dart';
import 'package:yeetrip/core/sync/sync_engine.dart';
import 'package:yeetrip/core/sync/sync_models.dart';
import 'package:yeetrip/core/sync/sync_room_storage.dart';
import 'package:yeetrip/core/sync/trip_invite_codec.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/repositories/expense_repository.dart';
import 'package:yeetrip/data/repositories/trip_repository.dart';
import 'package:yeetrip/features/expenses/domain/expense_model.dart';
import 'package:yeetrip/features/sync/presentation/widgets/qr_scanner_dialog.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('TripInviteCodec & Cross-Device Offline Join Tests', () {
    test('encodes and decodes portable yeetrip://join invite link cleanly', () {
      final createdAt = DateTime.utc(2026, 12, 1, 10, 30);
      final snapshot = RemoteTripSnapshot(
        inviteCode: 'GOA-782',
        trip: SyncEntityRecord(
          entityId: 'trip-1',
          entityType: SyncEntityType.trip,
          tripId: 'trip-1',
          version: 1,
          updatedAt: createdAt,
          data: {
            'name': 'Goa Getaway',
            'totalBudgetPaise': 5000000,
            'days': 4,
            'currency': 'INR',
            'destination': 'North Goa',
            'status': 'active',
            'createdAt': createdAt.toIso8601String(),
            'categoryAllocations': {
              'Stay': 30,
              'Food': 25,
              'Transport': 20,
              'Activities': 15,
              'Shopping': 5,
              'Buffer': 5,
            },
          },
        ),
        travelers: [
          SyncEntityRecord(
            entityId: 'tr-1',
            entityType: SyncEntityType.traveler,
            tripId: 'trip-1',
            version: 1,
            updatedAt: createdAt,
            data: {'name': 'Aarav', 'upiVpa': 'aarav@okhdfcbank'},
          ),
          SyncEntityRecord(
            entityId: 'tr-2',
            entityType: SyncEntityType.traveler,
            tripId: 'trip-1',
            version: 1,
            updatedAt: createdAt,
            data: {'name': 'Diya'},
          ),
        ],
        expenses: [
          SyncEntityRecord(
            entityId: 'exp-1',
            entityType: SyncEntityType.expense,
            tripId: 'trip-1',
            version: 1,
            updatedAt: createdAt,
            data: {
              'description': 'Beach Shack Dinner',
              'amountPaise': 240000,
              'category': 'Food',
              'paidBy': 'tr-1',
              'source': 'manual',
              'confirmed': true,
              'notes': 'Sunset tables',
              'tags': ['dinner'],
              'createdAt': createdAt.toIso8601String(),
              'splits': [
                {'travelerId': 'tr-1', 'sharePaise': 120000},
                {'travelerId': 'tr-2', 'sharePaise': 120000},
              ],
            },
          ),
        ],
      );

      final uri = TripInviteCodec.encodeFullUri(snapshot);
      expect(uri, startsWith('yeetrip://join?code=GOA-782&p='));

      final whatsappShare =
          'Join our trip on YeeTrip!\nInvite Code: GOA-782\nLink:\n$uri';
      final parsed = TripInviteCodec.extract(whatsappShare);

      expect(parsed, isNotNull);
      expect(parsed!.inviteCode, 'GOA-782');
      expect(parsed.hasEmbeddedSnapshot, isTrue);
      expect(parsed.snapshot!.trip.data['name'], 'Goa Getaway');
      expect(parsed.snapshot!.trip.data['destination'], 'North Goa');
      expect(parsed.snapshot!.travelers.length, 2);
      expect(parsed.snapshot!.expenses.length, 1);

      expect(QrScannerDialog.extractInviteCode(uri), 'GOA-782');
      expect(QrScannerDialog.extractQrPayload(uri), uri);

      final token = TripInviteCodec.encodeToken(snapshot);
      final parsedToken = TripInviteCodec.extract(token);
      expect(parsedToken?.hasEmbeddedSnapshot, isTrue);
      expect(parsedToken?.inviteCode, 'GOA-782');

      expect(TripInviteCodec.extract('INVALID'), isNull);
    });

    test('two separate devices with independent storage can share & join offline',
        () async {
      final dbA = AppDatabase(NativeDatabase.memory());
      final dbB = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });

      final storageA = InMemorySyncRoomStorage();
      final storageB = InMemorySyncRoomStorage();
      final remoteA = HybridRemoteSyncRepository(storage: storageA);
      final remoteB = HybridRemoteSyncRepository(storage: storageB);

      final engineA = SyncEngine(
        db: dbA,
        remoteSync: remoteA,
        roomStorage: storageA,
      );
      final engineB = SyncEngine(
        db: dbB,
        remoteSync: remoteB,
        roomStorage: storageB,
      );

      final tripRepoA = DriftTripRepository(dbA);
      final expenseRepoA = DriftExpenseRepository(dbA);
      final tripId = await tripRepoA.createTrip(
        name: 'Coorg Coffee Estates',
        destination: 'Madikeri',
        totalBudgetPaise: 3000000,
        days: 3,
        travelerNames: ['Aarav', 'Diya'],
      );
      final tripA = await tripRepoA.getTripById(tripId);
      await expenseRepoA.addExpense(
        tripId: tripId,
        description: 'Homestay Booking',
        amountPaise: 600000,
        category: 'Stay',
        paidBy: tripA!.travelers.first.id,
        createdAt: DateTime(2026, 12, 1),
        splits: [
          ExpenseSplitModel(
            expenseId: '',
            travelerId: tripA.travelers[0].id,
            sharePaise: 300000,
          ),
          ExpenseSplitModel(
            expenseId: '',
            travelerId: tripA.travelers[1].id,
            sharePaise: 300000,
          ),
        ],
      );

      final roomA = await engineA.shareTrip(tripId);

      // Simulate fresh listener subscribing AFTER room creation (replays persisted room)
      final engineA2 = SyncEngine(
        db: dbA,
        remoteSync: remoteA,
        roomStorage: storageA,
      );
      final replayedRoom = await engineA2.watchSyncRoom(tripId).first;
      expect(replayedRoom, isNotNull);
      expect(replayedRoom!.inviteCode, roomA.inviteCode);

      // Device A builds portable QR/Link
      final hostSnapshot = await engineA.buildTripSnapshot(
        tripId,
        inviteCode: roomA.inviteCode,
      );
      final qrUri = TripInviteCodec.encodeQrUri(hostSnapshot).uri;

      // Without embedded payload, Device B cannot resolve bare 6-char code offline
      await expectLater(
        () => engineB.joinTripByCode(roomA.inviteCode),
        throwsA(isA<TripInviteNotFoundException>()),
      );

      // With QR / Invite Link on Device B, join works completely offline & adds joining friend!
      final parsedOnB = TripInviteCodec.extract(qrUri)!;
      final joinedOnB = await engineB.joinFromSnapshot(
        parsedOnB.snapshot!,
        joiningTravelerName: 'Rohan',
        joiningTravelerUpi: 'rohan@okaxis',
      );

      expect(joinedOnB.id, tripId);
      expect(joinedOnB.name, 'Coorg Coffee Estates');
      expect(joinedOnB.destination, 'Madikeri');
      expect(joinedOnB.totalSpentPaise, 600000);
      expect(joinedOnB.travelers.map((t) => t.name),
          containsAll(['Aarav', 'Diya', 'Rohan']));
      final rohan = joinedOnB.travelers.firstWhere((t) => t.name == 'Rohan');
      expect(rohan.upiVpa, 'rohan@okaxis');

      // Compact QR omits expense list cleanly for faster camera scan
      final compactQr = TripInviteCodec.encodeQrUri(
        hostSnapshot,
        includeExpenses: false,
      );
      expect(compactQr.includedExpenseCount, 0);
      expect(compactQr.uri.length, lessThan(qrUri.length));

      // Clickable Wi-Fi LAN HTTP link & deep link with host param parse cleanly
      final lanParsed =
          TripInviteCodec.extract('http://192.168.1.40:45231/join');
      expect(lanParsed?.hasLanHost, isTrue);
      expect(lanParsed?.lanHost, '192.168.1.40:45231');

      const secret = 'AbCdEfGhIjKlMnOpQrStUvWx';
      final lanWithSecretParsed = TripInviteCodec.extract(
        'Join on Wi-Fi: http://192.168.1.40:45231/$secret/join Invite Code: COO-980',
      );
      expect(lanWithSecretParsed?.hasLanHost, isTrue);
      expect(lanWithSecretParsed?.inviteCode, 'COO-980');
      expect(lanWithSecretParsed?.lanHost, '192.168.1.40:45231/$secret');

      final lanTripWithSecretParsed = TripInviteCodec.extract(
        'http://192.168.1.40:45231/$secret/trip',
      );
      expect(lanTripWithSecretParsed?.lanHost, '192.168.1.40:45231/$secret');

      final deepLanParsed = TripInviteCodec.extract(
        'yeetrip://join?code=COO-980&host=192.168.1.40:45231',
      );
      expect(deepLanParsed?.inviteCode, 'COO-980');
      expect(deepLanParsed?.lanHost, '192.168.1.40:45231');

      final encodedWithSecretQr = TripInviteCodec.encodeQrUri(
        hostSnapshot,
        lanHost: '192.168.1.40:45231/$secret',
      );
      final decodedSecretQr = TripInviteCodec.extract(encodedWithSecretQr.uri);
      expect(decodedSecretQr?.lanHost, '192.168.1.40:45231/$secret');
      expect(decodedSecretQr?.inviteCode, roomA.inviteCode);
    });
  });
}
