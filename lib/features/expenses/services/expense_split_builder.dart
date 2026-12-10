import '../../../core/money.dart';
import '../../../core/receipt_parser.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/expense_model.dart';
import '../domain/split_calculator.dart';

/// Stateless calculation helper for all supported expense split modes.
abstract final class ExpenseSplitBuilder {
  static List<ExpenseSplitModel> calculateSplits({
    required SplitMode splitMode,
    required int totalPaise,
    required String expenseId,
    required List<Traveler> travelers,
    required Set<String> equalIncludedTravelers,
    required Map<String, String> exactAmountsText,
    required Map<String, String> percentAmountsText,
    required Map<String, int> sharesWeights,
    required List<ReceiptLineItem> lineItems,
    required Map<String, Set<String>> itemAssignees,
    String currencyCode = 'INR',
  }) {
    switch (splitMode) {
      case SplitMode.equal:
        if (equalIncludedTravelers.isEmpty) {
          throw ArgumentError('Select at least one person to split with');
        }
        final splitMap = SplitCalculator.calculateEqualSplit(
          totalPaise: totalPaise,
          travelerIds: equalIncludedTravelers.toList(),
        );
        return splitMap.entries
            .map(
              (e) => ExpenseSplitModel(
                expenseId: expenseId,
                travelerId: e.key,
                sharePaise: e.value,
              ),
            )
            .toList();

      case SplitMode.exact:
        final exactMap = <String, int>{};
        for (final entry in exactAmountsText.entries) {
          final text = entry.value.trim();
          exactMap[entry.key] =
              text.isEmpty ? 0 : Money.decimalStringToPaise(text);
        }
        final validationErr = SplitCalculator.validateExactSplit(
          totalPaise: totalPaise,
          exactSharesPaise: exactMap,
          currencyCode: currencyCode,
        );
        if (validationErr != null) {
          throw ArgumentError(validationErr);
        }
        return exactMap.entries
            .where((e) => e.value > 0)
            .map(
              (e) => ExpenseSplitModel(
                expenseId: expenseId,
                travelerId: e.key,
                sharePaise: e.value,
              ),
            )
            .toList();

      case SplitMode.percentage:
        final percentMap = <String, double>{};
        for (final entry in percentAmountsText.entries) {
          percentMap[entry.key] = double.tryParse(entry.value.trim()) ?? 0;
        }
        final sumP = percentMap.values.fold<double>(0, (s, v) => s + v);
        if ((sumP - 100.0).abs() > 0.01) {
          throw ArgumentError(
            'Percentages sum to ${sumP.toStringAsFixed(1)}%, but must equal 100%',
          );
        }
        final splitMap = SplitCalculator.calculatePercentageSplit(
          totalPaise: totalPaise,
          percentages: percentMap,
        );
        return splitMap.entries
            .where((e) => e.value > 0)
            .map(
              (e) => ExpenseSplitModel(
                expenseId: expenseId,
                travelerId: e.key,
                sharePaise: e.value,
              ),
            )
            .toList();

      case SplitMode.shares:
        final splitMap = SplitCalculator.calculateSharesSplit(
          totalPaise: totalPaise,
          weights: sharesWeights,
        );
        return splitMap.entries
            .where((e) => e.value > 0)
            .map(
              (e) => ExpenseSplitModel(
                expenseId: expenseId,
                travelerId: e.key,
                sharePaise: e.value,
              ),
            )
            .toList();

      case SplitMode.itemized:
        final splitMap = SplitCalculator.calculateItemizedSplit(
          totalPaise: totalPaise,
          items: lineItems,
          itemAssignees: itemAssignees,
          allTravelerIds: travelers.map((t) => t.id).toList(),
        );
        return splitMap.entries
            .where((e) => e.value > 0)
            .map(
              (e) => ExpenseSplitModel(
                expenseId: expenseId,
                travelerId: e.key,
                sharePaise: e.value,
              ),
            )
            .toList();
    }
  }
}
