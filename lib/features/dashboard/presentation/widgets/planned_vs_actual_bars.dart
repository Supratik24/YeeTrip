import 'package:flutter/material.dart';

import '../../../../core/constants/categories.dart';
import '../../../../core/money.dart';
import '../../../../core/widgets/motion.dart';
import '../../../budget/domain/rebalance.dart';
import '../../../expenses/domain/expense_model.dart';
import '../../../trips/domain/trip_model.dart';

/// Displays planned vs actual spending per category.
/// The progress bar turns to the theme error color when over plan.
class PlannedVsActualBars extends StatelessWidget {
  final TripWithDetails trip;
  final List<ExpenseWithSplits> expenses;

  const PlannedVsActualBars({
    super.key,
    required this.trip,
    required this.expenses,
  });

  Map<String, int> _calculateSpentPerCategory() {
    final map = <String, int>{};
    for (final exp in expenses) {
      if (exp.confirmed && exp.source != 'settlement') {
        map[exp.category] = (map[exp.category] ?? 0) + exp.amountPaise;
      }
    }
    return map;
  }

  Color _categoryColor(String key) {
    switch (key.toLowerCase()) {
      case 'stay':
        return Colors.blue.shade600;
      case 'food':
        return Colors.orange.shade600;
      case 'transport':
        return Colors.green.shade600;
      case 'activities':
        return Colors.purple.shade600;
      case 'shopping':
        return Colors.pink.shade500;
      case 'buffer':
      default:
        return Colors.teal.shade600;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduced = Motion.reduced(context);
    final spentMap = _calculateSpentPerCategory();
    final allocations =
        BudgetRebalancer.normalizeAllocations(trip.categoryAllocations);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Planned vs actual spending',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 16),
            ...TripCategory.all.asMap().entries.map((entry) {
              final idx = entry.key;
              final cat = entry.value;
              final percent = allocations[cat.key] ?? 0;
              final plannedPaise = (trip.totalBudgetPaise * percent) ~/ 100;
              final actualPaise = spentMap[cat.key] ?? 0;

              final isOverPlan =
                  plannedPaise > 0 ? actualPaise > plannedPaise : actualPaise > 0;

              final ratio = plannedPaise > 0
                  ? actualPaise / plannedPaise
                  : (actualPaise > 0 ? 1.0 : 0.0);

              // Non-negotiable requirement: "bar turns to the error color when over plan"
              final barColor = isOverPlan
                  ? theme.colorScheme.error
                  : _categoryColor(cat.key);

              final diffPaise = (plannedPaise - actualPaise).abs();
              final barDuration = reduced
                  ? Duration.zero
                  : Duration(
                      milliseconds: Motion.long.inMilliseconds + idx * 55,
                    );

              return FadeSlideIn(
                index: idx,
                delay: const Duration(milliseconds: 80),
                duration: Motion.medium,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              cat.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          AnimatedDefaultTextStyle(
                            duration: reduced ? Duration.zero : Motion.short,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isOverPlan
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                            child: Text(
                              isOverPlan
                                  ? 'Over by ${Money.formatAmount(diffPaise, currencyCode: trip.currency)}'
                                  : '${Money.formatAmount(diffPaise, currencyCode: trip.currency)} left',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TweenAnimationBuilder<Color?>(
                        tween: ColorTween(end: barColor),
                        duration: reduced ? Duration.zero : Motion.medium,
                        curve: Motion.emphasized,
                        builder: (context, animatedColor, _) =>
                            AnimatedProgressBar(
                          value: ratio,
                          height: 8,
                          duration: barDuration,
                          color: animatedColor ?? barColor,
                          backgroundColor:
                              theme.colorScheme.surfaceContainerHighest,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Spent: ${Money.formatAmount(actualPaise, currencyCode: trip.currency)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Planned: ${Money.formatAmount(plannedPaise, currencyCode: trip.currency)} ($percent%)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
