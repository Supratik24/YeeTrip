import 'package:flutter/material.dart';
import '../../../../core/widgets/motion.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/money.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/recurring_expense_model.dart';

/// Bottom sheet showing daily recurring expense rules for a trip with
/// progress indicators, manual "Log next day" action, pause/resume, and delete.
class RecurringRulesSheet extends ConsumerWidget {
  final TripWithDetails trip;

  const RecurringRulesSheet({
    super.key,
    required this.trip,
  });

  static Future<void> show(
    BuildContext context, {
    required TripWithDetails trip,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => RecurringRulesSheet(trip: trip),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rulesAsync = ref.watch(tripRecurringExpensesProvider(trip.id));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (ctx, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.symmetric(vertical: 10),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Icon(Icons.repeat_rounded, color: colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Recurring Daily Expenses',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final count = await ref
                            .read(recurringExpenseRepositoryProvider)
                            .processDueOccurrences(trip.id);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                count == 0
                                    ? 'All due recurring days already logged'
                                    : 'Logged $count due recurring expense(s)',
                              ),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.sync, size: 16),
                      label: const Text('Sync due'),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: rulesAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (err, _) => Center(child: Text('Error: $err')),
                  data: (rules) {
                    if (rules.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.repeat_on_outlined,
                                size: 48,
                                color: colorScheme.primary.withValues(alpha: 0.45),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'No recurring expenses yet',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'When adding a hotel, bike rental, or meal plan, enable "Repeat daily (N days)" to auto-log each day.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return ListView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.all(16),
                      itemCount: rules.length,
                      itemBuilder: staggered((context, idx) {
                        final rule = rules[idx];
                        return _RuleCard(trip: trip, rule: rule);
                      }),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RuleCard extends ConsumerWidget {
  final TripWithDetails trip;
  final RecurringExpenseModel rule;

  const _RuleCard({required this.trip, required this.rule});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final repo = ref.read(recurringExpenseRepositoryProvider);

    return Card(
      key: Key('recurring_rule_card_${rule.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rule.description,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${Money.formatAmount(rule.amountPaise, currencyCode: trip.currency)}/day • ${rule.category} • Starts ${DateFormat('d MMM').format(rule.startDate)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('${rule.generatedDaysCount}/${rule.totalDays} days'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: rule.totalDays > 0
                    ? (rule.generatedDaysCount / rule.totalDays).clamp(0.0, 1.0)
                    : 0,
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!rule.isCompleted)
                  TextButton.icon(
                    key: Key('log_next_day_${rule.id}'),
                    onPressed: () => repo.postNextOccurrenceNow(rule.id),
                    icon: const Icon(Icons.add_task, size: 16),
                    label: const Text('Log next day'),
                  ),
                TextButton(
                  onPressed: () =>
                      repo.setRuleActive(rule.id, !rule.isActive),
                  child: Text(rule.isActive ? 'Pause' : 'Resume'),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  tooltip: 'Remove rule',
                  onPressed: () => repo.deleteRule(rule.id),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
