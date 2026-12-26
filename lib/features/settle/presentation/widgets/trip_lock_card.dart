import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/motion.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';

/// Lets the group freeze a finished, fully-settled trip so expenses become
/// read-only, and unlock it again if something needs fixing.
class TripLockCard extends ConsumerWidget {
  final TripWithDetails trip;
  final bool allSettled;
  final bool hasExpenses;

  const TripLockCard({
    super.key,
    required this.trip,
    required this.allSettled,
    required this.hasExpenses,
  });

  Future<void> _setLocked(
    BuildContext context,
    WidgetRef ref, {
    required bool locked,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(locked ? Icons.lock_rounded : Icons.lock_open_rounded),
        title: Text(locked ? 'Lock this trip?' : 'Unlock this trip?'),
        content: Text(
          locked
              ? 'Expenses become read-only for everyone in the group. You can unlock it later.'
              : 'Expenses can be added, edited and deleted again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(locked ? 'Lock trip' : 'Unlock'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(tripRepositoryProvider)
        .updateTripDetails(
          tripId: trip.id,
          name: trip.name,
          totalBudgetPaise: trip.totalBudgetPaise,
          days: trip.days,
          status: locked ? 'locked' : 'completed',
        );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            locked ? '🔒 ${trip.name} is locked' : '🔓 ${trip.name} unlocked',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final Widget child;
    if (trip.isLocked) {
      child = Card(
        key: const ValueKey('locked'),
        color: scheme.secondaryContainer,
        child: ListTile(
          leading: Icon(Icons.lock_rounded, color: scheme.onSecondaryContainer),
          title: const Text('Trip locked'),
          subtitle: const Text('Expenses are read-only.'),
          trailing: TextButton(
            key: const Key('unlock_trip_button'),
            onPressed: () => _setLocked(context, ref, locked: false),
            child: const Text('Unlock'),
          ),
        ),
      );
    } else if (allSettled && hasExpenses) {
      child = Card(
        key: const ValueKey('lockable'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Text('🎉', style: TextStyle(fontSize: 28)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Everyone is square!',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Lock the trip to keep the books final.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                key: const Key('lock_trip_button'),
                onPressed: () => _setLocked(context, ref, locked: true),
                icon: const Icon(Icons.lock_outline_rounded, size: 18),
                label: const Text('Lock'),
              ),
            ],
          ),
        ),
      );
    } else {
      child = const SizedBox.shrink(key: ValueKey('none'));
    }

    return AnimatedSwitcher(
      duration: Motion.medium,
      switchInCurve: Motion.emphasized,
      transitionBuilder: (c, a) => SizeTransition(
        sizeFactor: a,
        child: FadeTransition(opacity: a, child: c),
      ),
      child: child,
    );
  }
}
