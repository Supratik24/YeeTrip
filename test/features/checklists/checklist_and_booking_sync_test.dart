import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/core/sync/remote_sync_repository.dart';
import 'package:yeetrip/core/sync/sync_engine.dart';
import 'package:yeetrip/core/sync/sync_room_storage.dart';
import 'package:yeetrip/data/local/app_database.dart' hide Traveler;
import 'package:yeetrip/data/repositories/booking_repository.dart';
import 'package:yeetrip/data/repositories/checklist_repository.dart';
import 'package:yeetrip/data/repositories/trip_repository.dart';
import 'package:yeetrip/features/checklists/domain/checklist_item_model.dart';

void main() {
  group('Checklists & Bookings + Sync Integration', () {
    test('checklist templates deduplicate items & syncEngine pushes checklists and bookings across devices',
        () async {
      final dbA = AppDatabase.forTesting(NativeDatabase.memory());
      final dbB = AppDatabase.forTesting(NativeDatabase.memory());
      final cloud = MockRemoteSyncServer();

      final engineA = SyncEngine(
        db: dbA,
        remoteSync: cloud,
        roomStorage: InMemorySyncRoomStorage(),
      );
      final engineB = SyncEngine(
        db: dbB,
        remoteSync: cloud,
        roomStorage: InMemorySyncRoomStorage(),
      );

      final tripRepoA = DriftTripRepository(dbA, null, engineA.onLocalEntityRepositoryChange);
      final checklistRepoA =
          DriftChecklistRepository(dbA, null, engineA.onLocalEntityRepositoryChange);
      final bookingRepoA =
          DriftBookingRepository(dbA, null, engineA.onLocalEntityRepositoryChange);

      final tripId = await tripRepoA.createTrip(
        name: 'Spiti Valley',
        totalBudgetPaise: 6000000,
        days: 6,
        travelerNames: const ['Aarav', 'Diya'],
      );

      final added1 = await checklistRepoA.addTemplateItems(
        tripId,
        ChecklistTemplates.presets['Hills & Trek']!,
      );
      final added2 = await checklistRepoA.addTemplateItems(
        tripId,
        ChecklistTemplates.presets['Hills & Trek']!,
      );
      expect(added1, equals(4));
      expect(added2, equals(0));

      final bookingId = await bookingRepoA.addBooking(
        tripId: tripId,
        title: 'Manali Volvo Overnight',
        bookingType: 'bus',
        confirmationCode: 'vLv882x',
        dayNumber: 1,
      );

      final room = await engineA.shareTrip(tripId);
      final joinedTrip = await engineB.joinTripByCode(room.inviteCode);
      expect(joinedTrip.id, equals(tripId));

      final checklistB = await DriftChecklistRepository(dbB).getItems(tripId);
      final bookingsB = await DriftBookingRepository(dbB).getBookings(tripId);
      expect(checklistB.length, equals(4));
      expect(bookingsB.single.id, equals(bookingId));
      expect(bookingsB.single.confirmationCode, equals('VLV882X'));

      await dbA.close();
      await dbB.close();
    });
  });
}
