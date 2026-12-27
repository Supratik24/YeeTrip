import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/core/sync/conflict_resolver.dart';
import 'package:yeetrip/core/sync/invite_code.dart';
import 'package:yeetrip/core/sync/sync_clock.dart';

void main() {
  group('ConflictResolver.mergeFields', () {
    final base = <String, dynamic>{
      'description': 'Dinner',
      'amountPaise': 120000,
      'category': 'Food',
      'splits': [
        {'travelerId': 'a', 'sharePaise': 60000},
        {'travelerId': 'b', 'sharePaise': 60000},
      ],
    };

    test('keeps edits to different fields from both sides', () {
      final local = {...base, 'description': 'Dinner at Thalassa'};
      final remote = {...base, 'amountPaise': 150000};
      final merged = ConflictResolver.mergeFields(
        base: base,
        local: local,
        remote: remote,
        winner: ConflictWinner.remote,
      );
      expect(merged['description'], 'Dinner at Thalassa');
      expect(merged['amountPaise'], 150000);
    });

    test('winner decides when both sides edit the same field', () {
      final local = {...base, 'category': 'Activities'};
      final remote = {...base, 'category': 'Shopping'};
      expect(
        ConflictResolver.mergeFields(
          base: base,
          local: local,
          remote: remote,
          winner: ConflictWinner.local,
        )['category'],
        'Activities',
      );
      expect(
        ConflictResolver.mergeFields(
          base: base,
          local: local,
          remote: remote,
          winner: ConflictWinner.remote,
        )['category'],
        'Shopping',
      );
    });

    test('compares nested lists by value', () {
      final local = Map<String, dynamic>.from(base)
        ..['splits'] = [
          {'travelerId': 'a', 'sharePaise': 60000},
          {'travelerId': 'b', 'sharePaise': 60000},
        ];
      final remote = {
        ...base,
        'splits': [
          {'travelerId': 'a', 'sharePaise': 120000},
        ],
      };
      final merged = ConflictResolver.mergeFields(
        base: base,
        local: local,
        remote: remote,
        winner: ConflictWinner.local,
      );
      expect(merged['splits'], remote['splits']);
    });
  });

  group('SyncClock', () {
    test('never goes backwards when the wall clock does', () {
      var wall = DateTime.utc(2026, 1, 1, 12);
      final clock = SyncClock(wallClock: () => wall);
      final t1 = clock.now();
      wall = DateTime.utc(2026, 1, 1, 11);
      final t2 = clock.now();
      expect(t2.isAfter(t1), isTrue);
    });

    test('edits after observing a remote change are stamped later', () {
      final wall = DateTime.utc(2026, 1, 1, 12);
      final clock = SyncClock(wallClock: () => wall);
      final remote = wall.add(const Duration(minutes: 2));
      clock.observe(remote);
      expect(clock.now().isAfter(remote), isTrue);
    });

    test('ignores and clamps implausible future timestamps', () {
      final wall = DateTime.utc(2026, 1, 1, 12);
      final clock = SyncClock(wallClock: () => wall);
      final farFuture = wall.add(const Duration(days: 3));
      clock.observe(farFuture);
      expect(clock.now().isBefore(farFuture), isTrue);
      expect(clock.clampForCompare(farFuture), wall.add(SyncClock.maxDrift));
    });
  });

  group('InviteCode', () {
    test('normalizes secure and legacy codes', () {
      expect(InviteCode.normalize('goa 7k2m 9xq4 ht3p'), 'GOA-7K2M-9XQ4-HT3P');
      expect(InviteCode.normalize('goa782'), 'GOA-782');
      expect(InviteCode.normalize('GOA-7K2M-9XQ4-HT3O'), isNull);
    });
  });
}
