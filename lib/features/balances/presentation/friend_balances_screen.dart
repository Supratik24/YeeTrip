import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/money.dart';
import '../../../core/widgets/motion.dart';
import '../../../core/widgets/responsive_center.dart';
import '../../../core/widgets/traveler_avatar.dart';
import '../../../data/providers.dart';
import '../../expenses/domain/expense_model.dart';
import '../domain/friend_ledger.dart';

/// Running balances per friend across all trips.
final friendBalancesProvider = FutureProvider.autoDispose<List<FriendBalance>>((
  ref,
) async {
  final trips = await ref.watch(tripsStreamProvider.future);
  final expensesByTrip = <String, List<ExpenseWithSplits>>{};
  for (final trip in trips) {
    // Re-run whenever any trip's expenses change.
    expensesByTrip[trip.id] = await ref.watch(
      tripExpensesProvider(trip.id).future,
    );
  }
  return FriendLedger.compute(trips: trips, expensesByTrip: expensesByTrip);
});

class FriendBalancesScreen extends ConsumerWidget {
  const FriendBalancesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(friendBalancesProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Friends & balances')),
      body: async.when(
        loading: () => const SkeletonList(count: 6),
        error: (e, _) => Center(child: Text('Could not load balances: $e')),
        data: (people) {
          final open = people.where((p) => p.netPaise != 0).toList();
          final square = people.where((p) => p.netPaise == 0).toList();
          if (people.isEmpty) {
            return const _EmptyState();
          }
          return ResponsiveCenter(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                FadeSlideIn(
                  child: Text(
                    'Running totals across all your trips. Matched by phone number, or by name when no number is saved.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (open.isEmpty) const FadeSlideIn(child: _AllSquareBanner()),
                for (var i = 0; i < open.length; i++)
                  FadeSlideIn(
                    index: i + 1,
                    child: _FriendTile(person: open[i]),
                  ),
                if (square.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text(
                    'All square',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < square.length; i++)
                    FadeSlideIn(
                      index: open.length + i + 1,
                      child: _FriendTile(person: square[i]),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FriendTile extends StatelessWidget {
  final FriendBalance person;

  const _FriendTile({required this.person});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final net = person.netPaise;
    final color = net > 0
        ? const Color(0xFF10B981)
        : (net < 0 ? scheme.error : scheme.onSurfaceVariant);
    final label = net > 0 ? 'is owed' : (net < 0 ? 'owes' : 'settled');

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          leading: TravelerAvatar(name: person.displayName, radius: 20),
          title: Text(
            person.displayName,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            '${person.trips.length} ${person.trips.length == 1 ? 'trip' : 'trips'}'
            '${person.openTripCount > 0 ? ' • ${person.openTripCount} open' : ''}',
          ),
          trailing: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AnimatedMoney(
                paise: net.abs(),
                currencyCode: person.currency,
                prefix: net > 0 ? '+' : (net < 0 ? '−' : ''),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  color: color,
                ),
              ),
              Text(label, style: TextStyle(fontSize: 11, color: color)),
            ],
          ),
          children: [
            for (final t in person.trips)
              ListTile(
                dense: true,
                leading: Icon(
                  t.isLocked ? Icons.lock_rounded : Icons.luggage_rounded,
                  size: 18,
                ),
                title: Text(t.tripName),
                trailing: Text(
                  t.netPaise == 0
                      ? 'settled'
                      : '${t.netPaise > 0 ? '+' : '−'}${Money.formatAmount(t.netPaise.abs(), currencyCode: person.currency)}',
                  style: TextStyle(
                    color: t.netPaise > 0
                        ? const Color(0xFF10B981)
                        : (t.netPaise < 0
                              ? scheme.error
                              : scheme.onSurfaceVariant),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () => context.push('/trips/${t.tripId}'),
              ),
          ],
        ),
      ),
    );
  }
}

class _AllSquareBanner extends StatelessWidget {
  const _AllSquareBanner();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.secondaryContainer,
      child: const Padding(
        padding: EdgeInsets.all(18),
        child: Row(
          children: [
            Text('🤝', style: TextStyle(fontSize: 28)),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Everyone is square across all trips.',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: FadeSlideIn(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('👥', style: TextStyle(fontSize: 48)),
              const SizedBox(height: 12),
              Text('No friends yet', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Create a trip with your group to start tracking who owes whom.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
