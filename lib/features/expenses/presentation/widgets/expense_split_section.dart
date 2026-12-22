import 'package:flutter/material.dart';

import '../../../../core/receipt_parser.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/expense_model.dart';
import 'expense_itemized_split_section.dart';

class ExpenseSplitMethodHeader extends StatelessWidget {
  final SplitMode splitMode;
  final String? splitError;
  final ValueChanged<SplitMode> onModeChanged;

  const ExpenseSplitMethodHeader({
    super.key,
    required this.splitMode,
    required this.splitError,
    required this.onModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Split method',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        SegmentedButton<SplitMode>(
          key: const Key('split_mode_segmented_button'),
          showSelectedIcon: false,
          style: const ButtonStyle(
            visualDensity: VisualDensity.compact,
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 6),
            ),
          ),
          segments: const [
            ButtonSegment(
              value: SplitMode.equal,
              label: FittedBox(fit: BoxFit.scaleDown, child: Text('Equal')),
            ),
            ButtonSegment(
              value: SplitMode.exact,
              label: FittedBox(fit: BoxFit.scaleDown, child: Text('Exact')),
            ),
            ButtonSegment(
              value: SplitMode.percentage,
              label: FittedBox(fit: BoxFit.scaleDown, child: Text('%')),
            ),
            ButtonSegment(
              value: SplitMode.shares,
              label: FittedBox(fit: BoxFit.scaleDown, child: Text('Shares')),
            ),
            ButtonSegment(
              value: SplitMode.itemized,
              label: FittedBox(fit: BoxFit.scaleDown, child: Text('Items')),
            ),
          ],
          selected: {splitMode},
          onSelectionChanged: (set) => onModeChanged(set.first),
        ),
        const SizedBox(height: 16),
        if (splitError != null)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline,
                  color: theme.colorScheme.error,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    splitError!,
                    style: TextStyle(
                      color: theme.colorScheme.onErrorContainer,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class ExpenseSplitInputsSection extends StatelessWidget {
  final SplitMode splitMode;
  final TripWithDetails trip;
  final List<Traveler> travelers;
  final String currencySymbol;
  final Set<String> equalIncludedTravelers;
  final Map<String, TextEditingController> exactControllers;
  final Map<String, TextEditingController> percentControllers;
  final Map<String, int> sharesWeights;
  final List<ReceiptLineItem> lineItems;
  final Map<String, Set<String>> itemAssignees;
  final String amountText;
  final void Function(String travelerId, bool? val) onEqualChanged;
  final void Function(String travelerId, int nextWeight) onShareWeightChanged;
  final VoidCallback onAddItem;
  final VoidCallback onScanReceipt;
  final ValueChanged<ReceiptLineItem> onToggleAssignAll;
  final ValueChanged<ReceiptLineItem> onRemoveItem;
  final ValueChanged<ReceiptLineItem>? onAddCharge;
  final void Function(String itemId, String travelerId, bool selected)
      onToggleItemAssignee;

  const ExpenseSplitInputsSection({
    super.key,
    required this.splitMode,
    required this.trip,
    required this.travelers,
    required this.currencySymbol,
    required this.equalIncludedTravelers,
    required this.exactControllers,
    required this.percentControllers,
    required this.sharesWeights,
    required this.lineItems,
    required this.itemAssignees,
    required this.amountText,
    required this.onEqualChanged,
    required this.onShareWeightChanged,
    required this.onAddItem,
    required this.onScanReceipt,
    required this.onToggleAssignAll,
    required this.onRemoveItem,
    this.onAddCharge,
    required this.onToggleItemAssignee,
  });

  @override
  Widget build(BuildContext context) {
    switch (splitMode) {
      case SplitMode.equal:
        return Column(
          children: travelers.map((t) {
            final isIncluded = equalIncludedTravelers.contains(t.id);
            return CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t.name),
              value: isIncluded,
              onChanged: (val) => onEqualChanged(t.id, val),
            );
          }).toList(),
        );

      case SplitMode.exact:
        return Column(
          children: travelers.map((t) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(t.name, style: const TextStyle(fontSize: 14)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: exactControllers[t.id],
                      decoration: InputDecoration(
                        prefixText: '$currencySymbol ',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        );

      case SplitMode.percentage:
        return Column(
          children: travelers.map((t) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(t.name, style: const TextStyle(fontSize: 14)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: percentControllers[t.id],
                      decoration: const InputDecoration(
                        suffixText: '%',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        );

      case SplitMode.shares:
        return Column(
          children: travelers.map((t) {
            final weight = sharesWeights[t.id] ?? 1;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(t.name, style: const TextStyle(fontSize: 14)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: weight > 1
                        ? () => onShareWeightChanged(t.id, weight - 1)
                        : null,
                  ),
                  Text(
                    '$weight',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline),
                    onPressed: () => onShareWeightChanged(t.id, weight + 1),
                  ),
                ],
              ),
            );
          }).toList(),
        );

      case SplitMode.itemized:
        return ExpenseItemizedSplitSection(
          trip: trip,
          travelers: travelers,
          lineItems: lineItems,
          itemAssignees: itemAssignees,
          amountText: amountText,
          onAddItem: onAddItem,
          onScanReceipt: onScanReceipt,
          onToggleAssignAll: onToggleAssignAll,
          onRemoveItem: onRemoveItem,
          onAddCharge: onAddCharge,
          onToggleItemAssignee: onToggleItemAssignee,
        );
    }
  }
}
