import 'package:flutter/material.dart';

import '../../../../core/theme.dart';
import '../../../../core/widgets/motion.dart';
import '../../../trips/domain/trip_model.dart';

/// Hero budget card (spent vs. budget with animated counter and progress)
/// followed by compact stat tiles for budget, remaining, per person, per day.
class DashboardMetricCards extends StatelessWidget {
  final TripWithDetails trip;

  const DashboardMetricCards({super.key, required this.trip});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOverBudget = trip.remainingBudgetPaise < 0;
    final budget = trip.totalBudgetPaise > 0 ? trip.totalBudgetPaise : 1;
    final spentPaise = trip.totalBudgetPaise - trip.remainingBudgetPaise;
    final progress = spentPaise / budget;
    final remainingPct = ((trip.remainingBudgetPaise / budget) * 100)
        .toStringAsFixed(0);

    return Column(
      children: [
        _HeroBudgetCard(
          trip: trip,
          spentPaise: spentPaise,
          progress: progress,
          isOverBudget: isOverBudget,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _MetricCard(
                title: 'Total budget',
                paise: trip.totalBudgetPaise,
                currency: trip.currency,
                subtitle:
                    '${trip.travelers.length} travelers • ${trip.days} days',
                icon: Icons.account_balance_wallet_rounded,
                tint: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _MetricCard(
                title: isOverBudget ? 'Over by' : 'Remaining',
                paise: trip.remainingBudgetPaise.abs(),
                currency: trip.currency,
                subtitle: isOverBudget
                    ? 'Exceeded trip budget'
                    : '$remainingPct% available',
                icon: isOverBudget
                    ? Icons.local_fire_department_rounded
                    : Icons.savings_rounded,
                tint: isOverBudget
                    ? theme.colorScheme.error
                    : const Color(0xFF10B981),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _MetricCard(
                title: 'Per person',
                paise: trip.budgetPerPersonPaise,
                currency: trip.currency,
                subtitle: 'Target budget',
                icon: Icons.person_rounded,
                tint: AppTheme.brandCoral,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _MetricCard(
                title: 'Per day (group)',
                paise: trip.budgetPerDayPaise,
                currency: trip.currency,
                subtitle: 'Target per day',
                icon: Icons.calendar_month_rounded,
                tint: theme.colorScheme.tertiary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _HeroBudgetCard extends StatelessWidget {
  final TripWithDetails trip;
  final int spentPaise;
  final double progress;
  final bool isOverBudget;

  const _HeroBudgetCard({
    required this.trip,
    required this.spentPaise,
    required this.progress,
    required this.isOverBudget,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduced = Motion.reduced(context);
    const onHero = Colors.white;
    final clampedPct = (progress * 100).clamp(0, 999).toDouble();

    return AnimatedContainer(
      duration: reduced ? Duration.zero : Motion.medium,
      curve: Motion.emphasized,
      decoration: BoxDecoration(
        gradient: isOverBudget
            ? const LinearGradient(
                colors: [Color(0xFFE5484D), Color(0xFFFF8A4C)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : AppTheme.heroGradient,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        boxShadow: [
          BoxShadow(
            color:
                (isOverBudget ? const Color(0xFFE5484D) : AppTheme.brandViolet)
                    .withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        child: Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: -0.8, end: 1.8),
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 950),
                  curve: Motion.emphasized,
                  builder: (context, t, _) {
                    if (t >= 1.75) return const SizedBox.shrink();
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment(-1.0 + t * 1.4, -0.7),
                          end: Alignment(t * 1.4, 0.7),
                          colors: [
                            Colors.transparent,
                            onHero.withValues(alpha: 0.14),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.5, 1.0],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Spent so far',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: onHero.withValues(alpha: 0.85),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: onHero.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(begin: 0, end: clampedPct),
                          duration: reduced ? Duration.zero : Motion.long,
                          curve: Motion.emphasized,
                          builder: (context, pct, _) => Text(
                            '${pct.toStringAsFixed(0)}% used',
                            style: const TextStyle(
                              color: onHero,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AnimatedMoney(
                      paise: spentPaise,
                      currencyCode: trip.currency,
                      style: theme.textTheme.displaySmall?.copyWith(
                        color: onHero,
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  AnimatedProgressBar(
                    value: progress,
                    height: 10,
                    color: onHero,
                    backgroundColor: onHero.withValues(alpha: 0.22),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String title;
  final int paise;
  final String currency;
  final String subtitle;
  final IconData icon;
  final Color tint;

  const _MetricCard({
    required this.title,
    required this.paise,
    required this.currency,
    required this.subtitle,
    required this.icon,
    required this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduced = Motion.reduced(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AnimatedContainer(
                  duration: reduced ? Duration.zero : Motion.medium,
                  curve: Motion.emphasized,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: AnimatedSwitcher(
                    duration: reduced ? Duration.zero : Motion.short,
                    child: Icon(
                      icon,
                      key: ValueKey<IconData>(icon),
                      size: 15,
                      color: tint,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: AnimatedMoney(
                paise: paise,
                currencyCode: currency,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: tint == theme.colorScheme.error ? tint : null,
                ),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: AnimatedSwitcher(
                duration: reduced ? Duration.zero : Motion.short,
                child: Text(
                  subtitle,
                  key: ValueKey<String>(subtitle),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
