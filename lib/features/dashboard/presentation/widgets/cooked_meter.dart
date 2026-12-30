import 'package:flutter/material.dart';

import '../../../../core/money.dart';
import '../../../../core/widgets/motion.dart';

enum CookedStatus {
  chill,
  careful,
  slightlyCooked,
  fullyCooked,
}

/// "Cooked meter" displaying spent / total budget status.
class CookedMeterWidget extends StatelessWidget {
  final int totalSpentPaise;
  final int totalBudgetPaise;
  final String currencyCode;

  const CookedMeterWidget({
    super.key,
    required this.totalSpentPaise,
    required this.totalBudgetPaise,
    this.currencyCode = 'INR',
  });

  CookedStatus get status {
    if (totalBudgetPaise <= 0) return CookedStatus.chill;
    final ratio = totalSpentPaise / totalBudgetPaise;
    if (ratio < 0.50) return CookedStatus.chill;
    if (ratio <= 0.80) return CookedStatus.careful;
    if (ratio <= 1.00) return CookedStatus.slightlyCooked;
    return CookedStatus.fullyCooked;
  }

  String get label {
    switch (status) {
      case CookedStatus.chill:
        return 'Chill';
      case CookedStatus.careful:
        return 'Careful';
      case CookedStatus.slightlyCooked:
        return 'Slightly cooked';
      case CookedStatus.fullyCooked:
        return 'Fully cooked';
    }
  }

  String get description {
    switch (status) {
      case CookedStatus.chill:
        return 'Spending is comfortably under control.';
      case CookedStatus.careful:
        return 'Over halfway through budget. Watch discretionary expenses.';
      case CookedStatus.slightlyCooked:
        return 'Nearing the budget limit. Spend cautiously.';
      case CookedStatus.fullyCooked:
        return 'Budget limit exceeded! Time to cut back.';
    }
  }

  Color get color {
    switch (status) {
      case CookedStatus.chill:
        return const Color(0xFF10B981); // Emerald / Green
      case CookedStatus.careful:
        return const Color(0xFFF59E0B); // Amber / Yellow
      case CookedStatus.slightlyCooked:
        return const Color(0xFFF97316); // Orange
      case CookedStatus.fullyCooked:
        return const Color(0xFFEF4444); // Red
    }
  }

  IconData get icon {
    switch (status) {
      case CookedStatus.chill:
        return Icons.spa_outlined;
      case CookedStatus.careful:
        return Icons.warning_amber_rounded;
      case CookedStatus.slightlyCooked:
        return Icons.local_fire_department_outlined;
      case CookedStatus.fullyCooked:
        return Icons.whatshot_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduced = Motion.reduced(context);
    final ratio = totalBudgetPaise > 0
        ? totalSpentPaise / totalBudgetPaise
        : 0.0;
    final percentTarget = ratio * 100;

    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: reduced ? Duration.zero : Motion.medium,
      curve: Motion.emphasized,
      builder: (context, animatedColor, _) {
        final activeColor = animatedColor ?? color;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          AnimatedSwitcher(
                            duration: reduced ? Duration.zero : Motion.medium,
                            transitionBuilder: (child, anim) => ScaleTransition(
                              scale: anim,
                              child: FadeTransition(opacity: anim, child: child),
                            ),
                            child: Icon(
                              icon,
                              key: ValueKey<CookedStatus>(status),
                              color: activeColor,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Cooked meter',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedContainer(
                      duration: reduced ? Duration.zero : Motion.medium,
                      curve: Motion.emphasized,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: activeColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: AnimatedSwitcher(
                        duration: reduced ? Duration.zero : Motion.short,
                        child: Text(
                          label,
                          key: ValueKey<String>(label),
                          style: TextStyle(
                            color: activeColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                AnimatedProgressBar(
                  value: ratio,
                  height: 10,
                  color: activeColor,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: reduced ? Duration.zero : Motion.short,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            ...previousChildren,
                            ?currentChild,
                          ],
                        ),
                        child: Text(
                          description,
                          key: ValueKey<String>(description),
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0, end: percentTarget),
                      duration: reduced ? Duration.zero : Motion.long,
                      curve: Motion.emphasized,
                      builder: (context, pct, _) => Text(
                        '${pct.round()}% spent',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: activeColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${Money.formatAmount(totalSpentPaise, currencyCode: currencyCode)} of ${Money.formatAmount(totalBudgetPaise, currencyCode: currencyCode)}',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
