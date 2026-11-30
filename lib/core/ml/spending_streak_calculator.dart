import 'dart:math';

import '../../features/expenses/domain/expense_model.dart';
import '../../features/trips/domain/trip_model.dart';

/// Status of an individual trip day relative to its daily budget target.
enum StreakDayState {
  underBudget,
  overBudget,
  upcoming,
}

/// Day-level status used to render the streak timeline.
class StreakDayEntry {
  final int dayNumber;
  final int spentPaise;
  final int targetPaise;
  final StreakDayState state;

  const StreakDayEntry({
    required this.dayNumber,
    required this.spentPaise,
    required this.targetPaise,
    required this.state,
  });
}

/// Unlockable budget discipline badge.
class StreakBadge {
  final String id;
  final String title;
  final String subtitle;
  final bool unlocked;

  const StreakBadge({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.unlocked,
  });
}

/// Complete gamification & streak report for a trip.
class SpendingStreakReport {
  final int currentStreakDays;
  final int longestStreakDays;
  final int daysUnderBudget;
  final int elapsedDaysCount;
  final int targetDailyPaise;
  final int todaySpentPaise;
  final int todayRemainingPaise;
  final List<StreakDayEntry> days;
  final List<StreakBadge> badges;
  final String headline;

  const SpendingStreakReport({
    required this.currentStreakDays,
    required this.longestStreakDays,
    required this.daysUnderBudget,
    required this.elapsedDaysCount,
    required this.targetDailyPaise,
    required this.todaySpentPaise,
    required this.todayRemainingPaise,
    required this.days,
    required this.badges,
    required this.headline,
  });
}

/// Pure Dart gamification engine rewarding consecutive days spent within the daily target.
class SpendingStreakCalculator {
  SpendingStreakCalculator._();

  static SpendingStreakReport calculate({
    required TripWithDetails trip,
    required List<ExpenseWithSplits> expenses,
    DateTime? now,
  }) {
    final totalDays = max(1, trip.days);
    final rawAnchor = trip.startDate ?? trip.createdAt;
    final anchorDay = DateTime(rawAnchor.year, rawAnchor.month, rawAnchor.day);
    final ref = now ?? DateTime.now();
    final refDay = DateTime(ref.year, ref.month, ref.day);
    final targetDaily = trip.budgetPerDayPaise;

    final buckets = List<int>.filled(totalDays, 0);
    var highestExpenseDay = 1;

    for (final exp in expenses) {
      if (!exp.confirmed || exp.source == 'settlement') continue;
      final d = DateTime(exp.createdAt.year, exp.createdAt.month, exp.createdAt.day);
      final idx = d.difference(anchorDay).inDays.clamp(0, totalDays - 1);
      buckets[idx] += exp.amountPaise;
      if (idx + 1 > highestExpenseDay) {
        highestExpenseDay = idx + 1;
      }
    }

    final timeElapsed = (refDay.difference(anchorDay).inDays + 1).clamp(1, totalDays);
    final elapsedDays = max(timeElapsed, highestExpenseDay).clamp(1, totalDays);

    final dayEntries = <StreakDayEntry>[];
    for (int i = 0; i < totalDays; i++) {
      final dayNum = i + 1;
      final spent = buckets[i];
      final state = dayNum > elapsedDays
          ? StreakDayState.upcoming
          : (targetDaily > 0 && spent <= targetDaily
              ? StreakDayState.underBudget
              : StreakDayState.overBudget);
      dayEntries.add(
        StreakDayEntry(
          dayNumber: dayNum,
          spentPaise: spent,
          targetPaise: targetDaily,
          state: state,
        ),
      );
    }

    var currentStreak = 0;
    for (int i = elapsedDays - 1; i >= 0; i--) {
      if (dayEntries[i].state == StreakDayState.underBudget) {
        currentStreak++;
      } else {
        break;
      }
    }

    var longestStreak = 0;
    var running = 0;
    var underCount = 0;
    for (int i = 0; i < elapsedDays; i++) {
      if (dayEntries[i].state == StreakDayState.underBudget) {
        underCount++;
        running++;
        if (running > longestStreak) longestStreak = running;
      } else {
        running = 0;
      }
    }

    final todayIdx = elapsedDays - 1;
    final todaySpent = buckets[todayIdx];
    final todayRemaining = targetDaily - todaySpent;

    final badges = <StreakBadge>[
      StreakBadge(
        id: 'first_day_saver',
        title: 'Day Saver',
        subtitle: '1+ day within daily budget',
        unlocked: underCount >= 1,
      ),
      StreakBadge(
        id: 'three_day_flame',
        title: '3-Day Flame',
        subtitle: '3+ consecutive days under budget',
        unlocked: longestStreak >= 3,
      ),
      StreakBadge(
        id: 'zero_overspend',
        title: 'Clean Slate',
        subtitle: 'All elapsed days on budget',
        unlocked: elapsedDays >= 2 && underCount == elapsedDays,
      ),
      StreakBadge(
        id: 'budget_mvp',
        title: 'Trip MVP',
        subtitle: 'Completed trip within total budget',
        unlocked: trip.isCompleted && trip.remainingBudgetPaise >= 0,
      ),
    ];

    final String headline;
    if (currentStreak >= 3) {
      headline = 'On fire! $currentStreak days straight under daily budget.';
    } else if (currentStreak > 0) {
      headline = '$currentStreak-day budget streak active — keep it going!';
    } else {
      headline = 'Streak reset on Day $elapsedDays. Stay under target tomorrow!';
    }

    return SpendingStreakReport(
      currentStreakDays: currentStreak,
      longestStreakDays: longestStreak,
      daysUnderBudget: underCount,
      elapsedDaysCount: elapsedDays,
      targetDailyPaise: targetDaily,
      todaySpentPaise: todaySpent,
      todayRemainingPaise: todayRemaining,
      days: dayEntries,
      badges: badges,
      headline: headline,
    );
  }
}
