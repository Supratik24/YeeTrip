import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../../../../core/constants/categories.dart';
import '../../../../core/money.dart';
import '../../../../core/services/local_image_store.dart';
import '../../../../data/providers.dart';
import '../../../expenses/domain/expense_model.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/settle_calculator.dart';

/// Dialogs for recording full or partial settlements with UTR/reference & proof.
abstract final class SettlementDialogs {
  static Future<void> showRecordSettlementDialog(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    required SettlementPayment payment,
    required String fromName,
    required String toName,
    String? initialUtr,
  }) async {
    final amountCtrl = TextEditingController(
      text: Money.paiseToDecimalString(payment.amountPaise),
    );
    final utrCtrl = TextEditingController(text: initialUtr ?? '');
    final currSymbol = Money.symbolFor(trip.currency).trim();
    String? proofPath;
    String? validationError;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Mark as settled?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '$fromName paying $toName (owes ${Money.formatAmount(payment.amountPaise, currencyCode: trip.currency)})',
                  style: Theme.of(ctx).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('settlement_amount_field'),
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Amount ($currSymbol)',
                    helperText: 'Edit for a partial settlement',
                    errorText: validationError,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('settlement_utr_field'),
                  controller: utrCtrl,
                  decoration: const InputDecoration(
                    labelText: 'UTR / Note (optional)',
                    hintText: 'e.g. 431298765432 or Paid cash',
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await ImagePicker().pickImage(
                          source: ImageSource.gallery,
                          maxWidth: 1600,
                          maxHeight: 1600,
                          imageQuality: 85,
                        );
                        if (picked == null) return;
                        final saved = await LocalImageStore.persistImage(
                          picked.path,
                          folder: 'settlements',
                        );
                        setDialogState(() => proofPath = saved);
                      },
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(
                        proofPath == null
                            ? 'Attach Screenshot'
                            : 'Change Proof',
                      ),
                    ),
                    if (proofPath != null)
                      InputChip(
                        avatar: const Icon(
                          Icons.check_circle_outline,
                          size: 16,
                        ),
                        label: Text(
                          p.basename(proofPath!),
                          overflow: TextOverflow.ellipsis,
                        ),
                        onDeleted: () => setDialogState(() => proofPath = null),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm_settlement_btn'),
              onPressed: () {
                final paise = Money.decimalStringToPaise(amountCtrl.text);
                if (paise <= 0) {
                  setDialogState(
                    () => validationError = 'Enter a valid amount > 0',
                  );
                  return;
                }
                Navigator.of(ctx).pop(true);
              },
              child: const Text('Confirm'),
            ),
          ],
        ),
      ),
    );

    final enteredPaise = Money.decimalStringToPaise(amountCtrl.text);
    final rawUtr = utrCtrl.text.trim();
    amountCtrl.dispose();
    utrCtrl.dispose();

    if (confirmed != true || enteredPaise <= 0) return;

    await ref
        .read(expenseRepositoryProvider)
        .addExpense(
          tripId: trip.id,
          description: 'Settlement: $fromName → $toName',
          amountPaise: enteredPaise,
          category: TripCategory.buffer.key,
          paidBy: payment.fromTravelerId,
          source: 'settlement',
          upiTxnId: rawUtr.isNotEmpty ? rawUtr : null,
          notes: rawUtr.isNotEmpty ? 'Ref/UTR: $rawUtr' : null,
          receiptImagePath: proofPath,
          createdAt: DateTime.now(),
          splits: [
            ExpenseSplitModel(
              expenseId: '',
              travelerId: payment.toTravelerId,
              sharePaise: enteredPaise,
            ),
          ],
        );

    if (context.mounted) {
      final isPartial = enteredPaise < payment.amountPaise;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            '${isPartial ? "Recorded partial settlement" : "Recorded settlement"}: '
            '$fromName paid ${Money.formatAmount(enteredPaise, currencyCode: trip.currency)} to $toName',
          ),
        ),
      );
    }
  }

  static Future<void> showPostUpiPrompt(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    required SettlementPayment payment,
    required String fromName,
    required String toName,
  }) async {
    final markNow = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('UPI Payment Completed?'),
        content: Text(
          'Did $fromName pay ${Money.formatAmount(payment.amountPaise, currencyCode: trip.currency)} to $toName? Record it now to update balances.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Not yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Mark settled'),
          ),
        ],
      ),
    );
    if (markNow == true && context.mounted) {
      await showRecordSettlementDialog(
        context,
        ref,
        trip: trip,
        payment: payment,
        fromName: fromName,
        toName: toName,
      );
    }
  }

  static Future<void> showProofImage(
    BuildContext context,
    String filePath,
  ) async {
    final file = File(filePath);
    if (!await file.exists()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Proof screenshot not found on this device'),
          ),
        );
      }
      return;
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              title: const Text('Settlement Proof'),
              automaticallyImplyLeading: false,
              actions: [
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            InteractiveViewer(child: Image.file(file, fit: BoxFit.contain)),
          ],
        ),
      ),
    );
  }
}
