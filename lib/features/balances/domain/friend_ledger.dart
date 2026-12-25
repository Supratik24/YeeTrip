import '../../expenses/domain/expense_model.dart';
import '../../settle/domain/settle_calculator.dart';
import '../../trips/domain/trip_model.dart';

/// One trip's contribution to a friend's running balance.
class FriendTripBalance {
  final String tripId;
  final String tripName;
  final int netPaise;
  final bool isLocked;

  const FriendTripBalance({
    required this.tripId,
    required this.tripName,
    required this.netPaise,
    required this.isLocked,
  });
}

/// A person's running balance across every trip they appear in.
///
/// Positive [netPaise] means the group owes them; negative means they owe.
class FriendBalance {
  final String key;
  final String displayName;
  final String? phone;
  final String currency;
  final int netPaise;
  final List<FriendTripBalance> trips;

  const FriendBalance({
    required this.key,
    required this.displayName,
    required this.phone,
    required this.currency,
    required this.netPaise,
    required this.trips,
  });

  int get openTripCount => trips.where((t) => t.netPaise != 0).length;
}

/// Matches the same friend across trips (by phone number when known, else by
/// normalized name) and totals their balances, per currency.
abstract final class FriendLedger {
  static String personKey(Traveler t) {
    final digits = (t.phone ?? '').replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 10) {
      return 'tel:${digits.substring(digits.length - 10)}';
    }
    return 'name:${t.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ')}';
  }

  static List<FriendBalance> compute({
    required List<TripWithDetails> trips,
    required Map<String, List<ExpenseWithSplits>> expensesByTrip,
  }) {
    final byKey = <String, _Acc>{};

    for (final trip in trips) {
      final balances = SettleCalculator.calculateBalances(
        travelers: trip.travelers,
        expenses: expensesByTrip[trip.id] ?? const [],
      );
      for (final b in balances) {
        final traveler = trip.travelers.firstWhere((t) => t.id == b.travelerId);
        final key = '${personKey(traveler)}|${trip.currency}';
        final acc = byKey.putIfAbsent(
          key,
          () => _Acc(
            key: key,
            name: traveler.name.trim(),
            phone: traveler.phone,
            currency: trip.currency,
          ),
        );
        acc.phone ??= traveler.phone;
        acc.net += b.netBalancePaise;
        acc.trips.add(
          FriendTripBalance(
            tripId: trip.id,
            tripName: trip.name,
            netPaise: b.netBalancePaise,
            isLocked: trip.isLocked,
          ),
        );
      }
    }

    final result =
        byKey.values
            .map(
              (a) => FriendBalance(
                key: a.key,
                displayName: a.name,
                phone: a.phone,
                currency: a.currency,
                netPaise: a.net,
                trips: a.trips
                  ..sort(
                    (x, y) => y.netPaise.abs().compareTo(x.netPaise.abs()),
                  ),
              ),
            )
            .toList()
          ..sort((x, y) {
            final byAbs = y.netPaise.abs().compareTo(x.netPaise.abs());
            return byAbs != 0 ? byAbs : x.displayName.compareTo(y.displayName);
          });
    return result;
  }
}

class _Acc {
  final String key;
  final String name;
  String? phone;
  final String currency;
  int net = 0;
  final List<FriendTripBalance> trips = [];

  _Acc({
    required this.key,
    required this.name,
    required this.phone,
    required this.currency,
  });
}
