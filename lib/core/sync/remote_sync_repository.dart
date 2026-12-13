import 'dart:math';

import 'conflict_resolver.dart';
import 'sync_models.dart';

/// Data bundle for a full trip snapshot from the remote server.
class RemoteTripSnapshot {
  final String inviteCode;
  final SyncEntityRecord trip;
  final List<SyncEntityRecord> travelers;
  final List<SyncEntityRecord> expenses;
  final List<SyncEntityRecord> itineraryItems;
  final List<SyncEntityRecord> places;
  final List<SyncEntityRecord> comments;
  final List<SyncEntityRecord> recurringRules;
  final List<SyncEntityRecord> checklistItems;
  final List<SyncEntityRecord> bookings;

  const RemoteTripSnapshot({
    required this.inviteCode,
    required this.trip,
    required this.travelers,
    required this.expenses,
    this.itineraryItems = const [],
    this.places = const [],
    this.comments = const [],
    this.recurringRules = const [],
    this.checklistItems = const [],
    this.bookings = const [],
  });
}

/// Abstract contract for remote cloud sync.
/// Can be backed by Supabase, Firebase Firestore, WebSockets, or custom backend.
abstract class RemoteSyncRepository {
  bool get isOnline;
  void setOnline(bool online);

  Future<String> createSyncRoom({
    required String tripId,
    required String tripName,
    required SyncEntityRecord initialTripRecord,
    required List<SyncEntityRecord> initialTravelers,
    List<SyncEntityRecord> initialExpenses = const [],
    List<SyncEntityRecord> initialItineraryItems = const [],
    List<SyncEntityRecord> initialPlaces = const [],
    List<SyncEntityRecord> initialComments = const [],
    List<SyncEntityRecord> initialRecurringRules = const [],
    List<SyncEntityRecord> initialChecklistItems = const [],
    List<SyncEntityRecord> initialBookings = const [],
  });

  Future<RemoteTripSnapshot?> fetchTripByInviteCode(String inviteCode);

  Future<SyncReport> pushChanges({
    required String inviteCode,
    required List<SyncQueueItem> queueItems,
  });

  Future<List<SyncEntityRecord>> pullChanges({
    required String inviteCode,
    DateTime? since,
  });
}

/// In-memory cloud simulation server with real-time multi-device support,
/// deterministic conflict resolution, and offline toggle.
class MockRemoteSyncServer implements RemoteSyncRepository {
  bool _isOnline = true;
  final Map<String, _MockCloudRoom> _roomsByCode = {};
  final Map<String, String> _codeByTripId = {};
  final ConflictResolver _resolver;
  final Random _random;

  MockRemoteSyncServer({
    ConflictResolver? resolver,
    Random? random,
  })  : _resolver = resolver ?? const ConflictResolver(),
        _random = random ?? Random(42);

  @override
  bool get isOnline => _isOnline;

  @override
  void setOnline(bool online) {
    _isOnline = online;
  }

  /// Formats 6-character room code (e.g. "GOA-782" or "MUM-419").
  String generateInviteCode(String tripName) {
    final cleanName = tripName.replaceAll(RegExp(r'[^a-zA-Z]'), '').toUpperCase();
    final prefix = cleanName.length >= 3
        ? cleanName.substring(0, 3)
        : cleanName.padRight(3, 'X');
    final num = (_random.nextInt(900) + 100).toString();
    return '$prefix-$num';
  }

  @override
  Future<String> createSyncRoom({
    required String tripId,
    required String tripName,
    required SyncEntityRecord initialTripRecord,
    required List<SyncEntityRecord> initialTravelers,
    List<SyncEntityRecord> initialExpenses = const [],
    List<SyncEntityRecord> initialItineraryItems = const [],
    List<SyncEntityRecord> initialPlaces = const [],
    List<SyncEntityRecord> initialComments = const [],
    List<SyncEntityRecord> initialRecurringRules = const [],
    List<SyncEntityRecord> initialChecklistItems = const [],
    List<SyncEntityRecord> initialBookings = const [],
  }) async {
    if (!_isOnline) {
      throw Exception('Cannot create cloud room: device is offline');
    }

    if (_codeByTripId.containsKey(tripId)) {
      final code = _codeByTripId[tripId]!;
      return code;
    }

    String code;
    do {
      code = generateInviteCode(tripName);
    } while (_roomsByCode.containsKey(code));

    final room = _MockCloudRoom(
      inviteCode: code,
      tripId: tripId,
      tripRecord: initialTripRecord,
    );

    for (final t in initialTravelers) {
      room.travelers[t.entityId] = t;
    }
    for (final e in initialExpenses) {
      room.expenses[e.entityId] = e;
    }
    for (final i in initialItineraryItems) {
      room.itineraryItems[i.entityId] = i;
    }
    for (final p in initialPlaces) {
      room.places[p.entityId] = p;
    }
    for (final c in initialComments) {
      room.comments[c.entityId] = c;
    }
    for (final r in initialRecurringRules) {
      room.recurringRules[r.entityId] = r;
    }
    for (final c in initialChecklistItems) {
      room.checklistItems[c.entityId] = c;
    }
    for (final b in initialBookings) {
      room.bookings[b.entityId] = b;
    }

    _roomsByCode[code] = room;
    _codeByTripId[tripId] = code;

    return code;
  }

  @override
  Future<RemoteTripSnapshot?> fetchTripByInviteCode(String inviteCode) async {
    if (!_isOnline) {
      throw Exception('Cannot connect to cloud: device is offline');
    }

    final normalizedCode = inviteCode.trim().toUpperCase();
    final room = _roomsByCode[normalizedCode];
    if (room == null) return null;

    return RemoteTripSnapshot(
      inviteCode: normalizedCode,
      trip: room.tripRecord,
      travelers: room.travelers.values.where((t) => !t.isDeleted).toList(),
      expenses: room.expenses.values.where((e) => !e.isDeleted).toList(),
      itineraryItems:
          room.itineraryItems.values.where((i) => !i.isDeleted).toList(),
      places: room.places.values.where((p) => !p.isDeleted).toList(),
      comments: room.comments.values.where((c) => !c.isDeleted).toList(),
      recurringRules:
          room.recurringRules.values.where((r) => !r.isDeleted).toList(),
      checklistItems:
          room.checklistItems.values.where((c) => !c.isDeleted).toList(),
      bookings:
          room.bookings.values.where((b) => !b.isDeleted).toList(),
    );
  }

  bool _applyEntityToMap(
    Map<String, SyncEntityRecord> store,
    SyncQueueItem item,
    SyncEntityRecord incomingRecord,
  ) {
    final existing = store[item.entityId];
    if (existing == null) {
      store[item.entityId] = incomingRecord;
      return true;
    }
    if (item.operation == SyncOperationType.delete) {
      store[item.entityId] = existing.copyWith(
        isDeleted: true,
        version: existing.version + 1,
        updatedAt: item.updatedAt,
      );
      return true;
    }
    final winner = _resolver.resolveWinner(
      local: existing,
      remote: incomingRecord,
    );
    if (winner == ConflictWinner.remote) {
      store[item.entityId] = incomingRecord;
      return true;
    }
    return false;
  }

  @override
  Future<SyncReport> pushChanges({
    required String inviteCode,
    required List<SyncQueueItem> queueItems,
  }) async {
    if (!_isOnline) {
      return SyncReport.offline();
    }

    final normalizedCode = inviteCode.trim().toUpperCase();
    final room = _roomsByCode[normalizedCode];
    if (room == null) {
      return SyncReport(
        success: false,
        message: 'Cloud room not found for code $inviteCode',
        timestamp: DateTime.now().toUtc(),
      );
    }

    int applied = 0;
    int conflicts = 0;

    for (final item in queueItems) {
      final incomingRecord = SyncEntityRecord(
        entityId: item.entityId,
        entityType: item.entityType,
        tripId: item.tripId,
        version: item.version,
        updatedAt: item.updatedAt,
        isDeleted: item.operation == SyncOperationType.delete,
        data: item.payload,
      );

      switch (item.entityType) {
        case SyncEntityType.trip:
          final existing = room.tripRecord;
          final winner = _resolver.resolveWinner(
            local: existing,
            remote: incomingRecord,
          );
          if (winner == ConflictWinner.remote) {
            room.tripRecord = incomingRecord;
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.traveler:
          if (_applyEntityToMap(room.travelers, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.expense:
          if (_applyEntityToMap(room.expenses, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.categoryAllocation:
          final allocs = item.payload['categoryAllocations'];
          if (allocs is Map) {
            final winner = _resolver.resolveWinner(
              local: room.tripRecord,
              remote: incomingRecord,
            );
            if (winner == ConflictWinner.remote) {
              room.tripRecord = room.tripRecord.copyWith(
                updatedAt: item.updatedAt,
                data: {
                  ...room.tripRecord.data,
                  'categoryAllocations': Map<String, dynamic>.from(allocs),
                },
              );
              applied++;
            } else {
              conflicts++;
            }
          } else {
            applied++;
          }
          break;

        case SyncEntityType.itineraryItem:
          if (_applyEntityToMap(room.itineraryItems, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.tripPlace:
          if (_applyEntityToMap(room.places, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.expenseComment:
          if (_applyEntityToMap(room.comments, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.recurringRule:
          if (_applyEntityToMap(room.recurringRules, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.checklistItem:
          if (_applyEntityToMap(room.checklistItems, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;

        case SyncEntityType.tripBooking:
          if (_applyEntityToMap(room.bookings, item, incomingRecord)) {
            applied++;
          } else {
            conflicts++;
          }
          break;
      }
    }

    return SyncReport(
      success: true,
      message: 'Pushed $applied changes ($conflicts conflicts)',
      itemsPushed: applied,
      conflictsResolved: conflicts,
      timestamp: DateTime.now().toUtc(),
    );
  }

  @override
  Future<List<SyncEntityRecord>> pullChanges({
    required String inviteCode,
    DateTime? since,
  }) async {
    if (!_isOnline) {
      throw Exception('Cannot pull changes: device is offline');
    }

    final normalizedCode = inviteCode.trim().toUpperCase();
    final room = _roomsByCode[normalizedCode];
    if (room == null) return [];

    final List<SyncEntityRecord> changes = [];

    if (since == null || !room.tripRecord.updatedAt.isBefore(since)) {
      changes.add(room.tripRecord);
    }

    final collections = [
      room.travelers.values,
      room.expenses.values,
      room.itineraryItems.values,
      room.places.values,
      room.comments.values,
      room.recurringRules.values,
      room.checklistItems.values,
      room.bookings.values,
    ];
    for (final col in collections) {
      for (final rec in col) {
        if (since == null || !rec.updatedAt.isBefore(since)) {
          changes.add(rec);
        }
      }
    }

    return changes;
  }
}

class _MockCloudRoom {
  final String inviteCode;
  final String tripId;
  SyncEntityRecord tripRecord;
  final Map<String, SyncEntityRecord> travelers = {};
  final Map<String, SyncEntityRecord> expenses = {};
  final Map<String, SyncEntityRecord> itineraryItems = {};
  final Map<String, SyncEntityRecord> places = {};
  final Map<String, SyncEntityRecord> comments = {};
  final Map<String, SyncEntityRecord> recurringRules = {};
  final Map<String, SyncEntityRecord> checklistItems = {};
  final Map<String, SyncEntityRecord> bookings = {};

  _MockCloudRoom({
    required this.inviteCode,
    required this.tripId,
    required this.tripRecord,
  });
}
