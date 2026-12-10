import 'package:flutter/material.dart';

import '../../../core/money.dart';
import '../../../core/receipt_parser.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/expense_model.dart';

/// Stateless helper functions for tag cleanup and receipt snackbars.
abstract final class ExpenseFormHelpers {
  static String? normalizeCustomTag(String raw) {
    var tag = raw.trim();
    while (tag.startsWith('#')) {
      tag = tag.substring(1).trim();
    }
    return tag.isEmpty ? null : tag;
  }

  static void showReceiptAppliedSnack(
    BuildContext context,
    ReceiptData receipt,
    TripWithDetails trip,
    int nonTaxItemCount,
  ) {
    final itemMsg = nonTaxItemCount > 0
        ? ' • $nonTaxItemCount items ready to split'
        : '';
    final amtStr = receipt.amountPaise != null
        ? Money.formatAmount(receipt.amountPaise!, currencyCode: trip.currency)
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Applied receipt: ${receipt.merchantName ?? "Bill"} ($amtStr)$itemMsg',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }
}

/// Container holding per-traveler controllers initialized once per expense.
typedef TravelerSplitSetup = ({
  Set<String> equalIncluded,
  Map<String, TextEditingController> exact,
  Map<String, TextEditingController> percent,
  Map<String, int> weights,
});

extension ExpenseSplitSetupExt on TravelerSplitSetup {
  void populate({
    required List<Traveler> travelers,
    required ExpenseWithSplits? existing,
  }) {
    if (existing != null) {
      for (final split in existing.splits) {
        equalIncluded.add(split.travelerId);
      }
    } else {
      equalIncluded.addAll(travelers.map((t) => t.id));
    }

    for (final t in travelers) {
      exact.putIfAbsent(
        t.id,
        () => TextEditingController(
          text: existing != null
              ? Money.paiseToDecimalString(
                  existing.splits
                      .firstWhere(
                        (s) => s.travelerId == t.id,
                        orElse: () => ExpenseSplitModel(
                          expenseId: '',
                          travelerId: t.id,
                          sharePaise: 0,
                        ),
                      )
                      .sharePaise,
                )
              : '0',
        ),
      );
      final equalP = (100.0 / travelers.length).toStringAsFixed(1);
      percent.putIfAbsent(t.id, () => TextEditingController(text: equalP));
      weights.putIfAbsent(t.id, () => 1);
    }
  }
}
