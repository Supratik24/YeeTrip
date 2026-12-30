import 'package:flutter/material.dart';

import '../../../../core/ml/spending_streak_calculator.dart';
import '../../../../core/money.dart';
import '../../../../core/widgets/motion.dart';
import '../../../expenses/domain/expense_model.dart';
import '../../../trips/domain/trip_model.dart';

/// Gamified budget streak & milestone badges card for the trip Dashboard.
class SpendingStreakCard extends StatelessWidget {
  final TripWithDetails trip;
  final List<ExpenseWithSplits> expenses;

  const SpendingStreakCard({
    super.key,
    required this.trip,
    required this.expenses,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final reduced = Motion.reduced(context);
    final report = SpendingStreakCalculator.calculate(
      trip: trip,
      expenses: expenses,
    );

    final hasActiveStreak = report.currentStreakDays > 0;
    final unlockedBadges = report.badges.where((b) => b.unlocked).toList();

    return Card(
      key: const Key('spending_streak_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: reduced ? Duration.zero : Motion.medium,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: hasActiveStreak
                        ? Colors.orange.withValues(alpha: 0.16)
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.local_fire_department_rounded,
                    color: hasActiveStreak
                        ? Colors.deepOrange
                        : colorScheme.onSurfaceVariant,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Spending Streak',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        report.headline,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedContainer(
                  duration: reduced ? Duration.zero : Motion.medium,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: hasActiveStreak
                        ? colorScheme.primaryContainer
                        : colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: AnimatedSwitcher(
                    duration: reduced ? Duration.zero : Motion.short,
                    child: Text(
                      '🔥 ${report.currentStreakDays}d',
                      key: ValueKey<int>(report.currentStreakDays),
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: hasActiveStreak
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Day-by-day status dots
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: report.days.take(14).map((d) {
                final (bg, fg, icon) = switch (d.state) {
                  StreakDayState.underBudget => (
                      Colors.green.withValues(alpha: 0.16),
                      Colors.green.shade700,
                      Icons.check_circle,
                    ),
                  StreakDayState.overBudget => (
                      colorScheme.errorContainer,
                      colorScheme.error,
                      Icons.cancel,
                    ),
                  StreakDayState.upcoming => (
                      colorScheme.surfaceContainerHighest,
                      colorScheme.onSurfaceVariant,
                      Icons.radio_button_unchecked,
                    ),
                };

                return AnimatedContainer(
                  duration: reduced ? Duration.zero : Motion.medium,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 13, color: fg),
                      const SizedBox(width: 4),
                      Text(
                        'D${d.dayNumber}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: fg,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Best streak: ${report.longestStreakDays}d • ${report.daysUnderBudget}/${report.elapsedDaysCount} days on target',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (report.targetDailyPaise > 0)
                  Text(
                    report.todayRemainingPaise >= 0
                        ? '${Money.formatAmount(report.todayRemainingPaise, currencyCode: trip.currency)} left today'
                        : '${Money.formatAmount(report.todayRemainingPaise.abs(), currencyCode: trip.currency)} over today',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: report.todayRemainingPaise >= 0
                          ? colorScheme.primary
                          : colorScheme.error,
                    ),
                  ),
              ],
            ),
            if (unlockedBadges.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: unlockedBadges
                    .map(
                      (b) => Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(
                          Icons.emoji_events_outlined,
                          size: 14,
                          color: Colors.amber,
                        ),
                        label: Text(b.title),
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
