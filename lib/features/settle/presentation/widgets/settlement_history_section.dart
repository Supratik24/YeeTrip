import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/money.dart';
import '../../../../data/providers.dart';
import '../../../expenses/domain/expense_model.dart';
import '../../../trips/domain/trip_model.dart';
import 'settlement_dialogs.dart';

/// Shows recorded settlements (full/partial, UTR, proof, and Undo option).
class SettlementHistorySection extends ConsumerWidget {
  final TripWithDetails trip;
  final List<ExpenseWithSplits> settlements;
  final Map<String, String> travelersMap;

  const SettlementHistorySection({
    super.key,
    required this.trip,
    required this.settlements,
    required this.travelersMap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (settlements.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dtFmt = DateFormat('dd MMM, hh:mm a');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Settlement history',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            Text(
              '${settlements.length} recorded',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...settlements.map((s) {
          final fromName = travelersMap[s.paidBy] ?? 'Someone';
          final receiverId = s.splits.isNotEmpty
              ? s.splits.first.travelerId
              : null;
          final toName = receiverId != null
              ? (travelersMap[receiverId] ?? 'Someone')
              : '';
          final label = toName.isNotEmpty
              ? '$fromName paid $toName'
              : s.description;

          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: CircleAvatar(
                radius: 18,
                backgroundColor: const Color(0xFF10B981)
                    .withValues(alpha: 0.14),
                child: const Icon(
                  Icons.check_rounded,
                  size: 18,
                  color: Color(0xFF059669),
                ),
              ),
              title: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    dtFmt.format(s.createdAt),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (s.upiTxnId != null && s.upiTxnId!.isNotEmpty)
                    Text(
                      'UTR/Ref: ${s.upiTxnId}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    Money.formatAmount(
                      s.amountPaise,
                      currencyCode: trip.currency,
                    ),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF059669),
                    ),
                  ),
                  if (s.receiptImagePath != null)
                    IconButton(
                      tooltip: 'View proof',
                      icon: const Icon(Icons.image_outlined, size: 18),
                      onPressed: () => SettlementDialogs.showProofImage(
                        context,
                        s.receiptImagePath!,
                      ),
                    ),
                  IconButton(
                    tooltip: 'Undo settlement',
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    onPressed: () => _confirmUndo(context, ref, s),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Future<void> _confirmUndo(
    BuildContext context,
    WidgetRef ref,
    ExpenseWithSplits settlement,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Undo settlement?'),
        content: Text(
          'Remove ${Money.formatAmount(settlement.amountPaise, currencyCode: trip.currency)} recorded settlement and restore the balance?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(expenseRepositoryProvider).deleteExpense(settlement.id);
    }
  }
}
