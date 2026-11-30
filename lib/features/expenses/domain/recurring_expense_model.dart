import 'expense_model.dart';

/// Pure domain model for a daily recurring expense rule (e.g., Hotel ₹3,000/day for 4 days).
class RecurringExpenseModel {
  final String id;
  final String tripId;
  final String description;
  final int amountPaise;
  final String category;
  final String paidBy;
  final List<ExpenseSplitModel> splits;
  final int totalDays;
  final int generatedDaysCount;
  final DateTime startDate;
  final String? notes;
  final List<String> tags;
  final bool isActive;
  final DateTime createdAt;

  const RecurringExpenseModel({
    required this.id,
    required this.tripId,
    required this.description,
    required this.amountPaise,
    required this.category,
    required this.paidBy,
    required this.splits,
    required this.totalDays,
    this.generatedDaysCount = 0,
    required this.startDate,
    this.notes,
    this.tags = const [],
    this.isActive = true,
    required this.createdAt,
  });

  bool get isCompleted => generatedDaysCount >= totalDays;

  int get remainingDays =>
      (totalDays - generatedDaysCount).clamp(0, totalDays);

  /// Calculates how many total days (`1..totalDays`) are due up to [asOf].
  int dueDaysCount(DateTime asOf) {
    if (!isActive || totalDays <= 0) return generatedDaysCount;
    final startDay = DateTime(startDate.year, startDate.month, startDate.day);
    final refDay = DateTime(asOf.year, asOf.month, asOf.day);
    final elapsed = refDay.difference(startDay).inDays + 1;
    if (elapsed <= 0) return 0;
    return elapsed.clamp(0, totalDays);
  }

  RecurringExpenseModel copyWith({
    int? generatedDaysCount,
    bool? isActive,
  }) {
    return RecurringExpenseModel(
      id: id,
      tripId: tripId,
      description: description,
      amountPaise: amountPaise,
      category: category,
      paidBy: paidBy,
      splits: splits,
      totalDays: totalDays,
      generatedDaysCount: generatedDaysCount ?? this.generatedDaysCount,
      startDate: startDate,
      notes: notes,
      tags: tags,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt,
    );
  }
}
