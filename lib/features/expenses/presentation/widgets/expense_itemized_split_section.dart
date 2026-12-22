import 'package:flutter/material.dart';

import '../../../../core/app_logger.dart';
import '../../../../core/money.dart';
import '../../../../core/receipt_parser.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/split_calculator.dart';

class ExpenseItemizedSplitSection extends StatelessWidget {
  final TripWithDetails trip;
  final List<Traveler> travelers;
  final List<ReceiptLineItem> lineItems;
  final Map<String, Set<String>> itemAssignees;
  final String amountText;
  final VoidCallback onAddItem;
  final VoidCallback onScanReceipt;
  final ValueChanged<ReceiptLineItem> onToggleAssignAll;
  final ValueChanged<ReceiptLineItem> onRemoveItem;
  final void Function(String itemId, String travelerId, bool selected)
      onToggleItemAssignee;

  /// Adds a tax/fee line item (GST, service charge, tip) computed from the
  /// current item subtotal. Fees are shared in proportion to what each
  /// person ordered.
  final ValueChanged<ReceiptLineItem>? onAddCharge;

  const ExpenseItemizedSplitSection({
    super.key,
    required this.trip,
    required this.travelers,
    required this.lineItems,
    required this.itemAssignees,
    required this.amountText,
    required this.onAddItem,
    required this.onScanReceipt,
    required this.onToggleAssignAll,
    required this.onRemoveItem,
    required this.onToggleItemAssignee,
    this.onAddCharge,
  });

  static const List<(String label, double percent)> quickCharges = [
    ('GST 5%', 5),
    ('GST 18%', 18),
    ('Service 10%', 10),
    ('Tip 5%', 5),
  ];

  Widget _buildChargeChips(BuildContext context, List<ReceiptLineItem> items) {
    final subtotal = items.fold<int>(0, (s, i) => s + i.amountPaise);
    if (onAddCharge == null || subtotal <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final (label, percent) in quickCharges)
            ActionChip(
              key: Key('quick_charge_$label'),
              avatar: const Icon(Icons.add_rounded, size: 16),
              label: Text(label),
              onPressed: () => onAddCharge!(
                ReceiptLineItem(
                  id: 'fee_${DateTime.now().microsecondsSinceEpoch}',
                  name: label,
                  amountPaise: (subtotal * percent / 100).round(),
                  isTaxOrFee: true,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nonTaxItems = lineItems.where((i) => !i.isTaxOrFee).toList();
    final taxItems = lineItems.where((i) => i.isTaxOrFee).toList();

    int totalPaise = 0;
    try {
      if (amountText.trim().isNotEmpty) {
        totalPaise = Money.decimalStringToPaise(amountText);
      }
    } catch (e, st) {
      AppLogger.logError('Failed to parse itemized total amount', e, st);
    }
    if (totalPaise <= 0) {
      totalPaise = lineItems.fold<int>(0, (s, i) => s + i.amountPaise);
    }

    Map<String, int>? previewShares;
    if (nonTaxItems.isNotEmpty && totalPaise > 0) {
      try {
        previewShares = SplitCalculator.calculateItemizedSplit(
          totalPaise: totalPaise,
          items: lineItems,
          itemAssignees: itemAssignees,
          allTravelerIds: travelers.map((t) => t.id).toList(),
        );
      } catch (e, st) {
        AppLogger.logError('Itemized preview split calculation skipped', e, st);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Assign each bill item to who shared it. Taxes/fees split proportionally.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              key: const Key('add_line_item_btn'),
              onPressed: onAddItem,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add item'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _buildChargeChips(context, nonTaxItems),
        if (nonTaxItems.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  Text(
                    'No bill items yet. Scan a receipt or tap "Add item" to split dish-by-dish.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: onScanReceipt,
                    icon: const Icon(Icons.document_scanner_outlined, size: 18),
                    label: const Text('Scan Receipt to Extract Items'),
                  ),
                ],
              ),
            ),
          ),
        ...nonTaxItems.map((item) {
          final assigned = itemAssignees[item.id] ?? <String>{};
          final allSelected = travelers.every((t) => assigned.contains(t.id));

          return Card(
            key: Key('item_split_card_${item.id}'),
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.quantity > 1
                              ? '${item.quantity}x ${item.name}'
                              : item.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          Money.formatAmount(
                            item.amountPaise,
                            currencyCode: trip.currency,
                          ),
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          allSelected
                              ? Icons.select_all
                              : Icons.group_outlined,
                          size: 18,
                        ),
                        tooltip: allSelected ? 'Clear selection' : 'Assign all',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => onToggleAssignAll(item),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        tooltip: 'Remove item',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => onRemoveItem(item),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: travelers.map((t) {
                      final selected = assigned.contains(t.id);
                      return FilterChip(
                        key: Key('item_chip_${item.id}_${t.id}'),
                        label: Text(t.name),
                        selected: selected,
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) =>
                            onToggleItemAssignee(item.id, t.id, v),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          );
        }),
        if (taxItems.isNotEmpty) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Taxes & Fees (auto-distributed proportionally)',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                ...taxItems.map(
                  (tax) => Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          tax.name,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        Money.formatAmount(
                          tax.amountPaise,
                          currencyCode: trip.currency,
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (previewShares != null) ...[
          Container(
            key: const Key('itemized_preview_totals'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Calculated Split Preview',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: travelers.map((t) {
                    final amt = previewShares![t.id] ?? 0;
                    return Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${t.name}: ${Money.formatAmount(amt, currencyCode: trip.currency)}',
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
