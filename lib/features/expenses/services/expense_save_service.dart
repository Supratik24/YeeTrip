import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/money.dart';
import '../../../core/notifications/notification_providers.dart';
import '../../../core/services/local_image_store.dart';
import '../../../data/providers.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/expense_model.dart';

/// Persistence, notification alerts, deletion confirmation, and bill attachment helper.
abstract final class ExpenseSaveService {
  static Future<void> saveExpense(
    WidgetRef ref, {
    required String tripId,
    required String? expenseId,
    required TripWithDetails trip,
    required String description,
    required int amountPaise,
    required String category,
    required String paidBy,
    required DateTime selectedDate,
    required List<ExpenseSplitModel> splits,
    required String? receiptImagePath,
    required bool clearReceiptImage,
    required String notesText,
    required List<String> selectedTags,
    required bool useForeignCurrency,
    required String foreignCurrencyCode,
    required String foreignAmountText,
    required String exchangeRateText,
    bool isPersonal = false,
    required bool isRecurringDaily,
    required String recurringDaysText,
    required bool generateAllRecurringNow,
  }) async {
    if (trip.isLocked) {
      throw ArgumentError(
        'This trip is locked. Unlock it from Settle up to make changes.',
      );
    }
    String? origCurr;
    int? origAmt;
    double? exRate;
    if (useForeignCurrency && foreignCurrencyCode != trip.currency) {
      final rawForeign = foreignAmountText.trim();
      final parsedRate = double.tryParse(exchangeRateText.trim());
      if (rawForeign.isNotEmpty && parsedRate != null && parsedRate > 0) {
        origCurr = foreignCurrencyCode;
        origAmt = Money.decimalStringToPaise(rawForeign);
        exRate = parsedRate;
      }
    }

    final expenseRepo = ref.read(expenseRepositoryProvider);

    if (expenseId == null) {
      if (isRecurringDaily) {
        final repeatDays =
            (int.tryParse(recurringDaysText.trim()) ?? 3).clamp(2, 60);
        await ref.read(recurringExpenseRepositoryProvider).createRuleAndLogDue(
              tripId: tripId,
              description: description,
              amountPaise: amountPaise,
              category: category,
              paidBy: paidBy,
              splits: splits,
              totalDays: repeatDays,
              startDate: selectedDate,
              notes: notesText.isNotEmpty ? notesText : null,
              tags: List<String>.from(selectedTags),
              generateAllUpfront: generateAllRecurringNow,
            );
      } else {
        await expenseRepo.addExpense(
          tripId: tripId,
          description: description,
          amountPaise: amountPaise,
          category: category,
          paidBy: paidBy,
          createdAt: selectedDate,
          splits: splits,
          receiptImagePath: receiptImagePath,
          notes: notesText.isNotEmpty ? notesText : null,
          tags: List<String>.from(selectedTags),
          originalCurrency: origCurr,
          originalAmountPaise: origAmt,
          exchangeRate: exRate,
          isPersonal: isPersonal,
        );
      }

      // Fire instant budget threshold alert if enabled and budget crosses 80% / 100%
      final prefs = ref.read(notificationPreferencesProvider);
      if (prefs.budgetBurnAlerts && trip.totalBudgetPaise > 0) {
        final prevSpent = trip.totalSpentPaise;
        final nextSpent = prevSpent + amountPaise;
        final prevRatio = prevSpent / trip.totalBudgetPaise;
        final nextRatio = nextSpent / trip.totalBudgetPaise;
        if (nextRatio > 1.0 && prevRatio <= 1.0) {
          await ref.read(tripNotificationServiceProvider).sendInstantAlert(
                title: 'Budget exceeded in ${trip.name}',
                body:
                    'Total spent reached ${Money.formatAmount(nextSpent, currencyCode: trip.currency)} against ${Money.formatAmount(trip.totalBudgetPaise, currencyCode: trip.currency)} budget.',
                payload: '/trips/${trip.id}',
              );
        } else if (nextRatio >= 0.8 && prevRatio < 0.8) {
          await ref.read(tripNotificationServiceProvider).sendInstantAlert(
                title: '80% budget alert • ${trip.name}',
                body:
                    '${Money.formatAmount(trip.totalBudgetPaise - nextSpent, currencyCode: trip.currency)} remaining across ${trip.days} days.',
                payload: '/trips/${trip.id}',
              );
        }
      }
    } else {
      await expenseRepo.updateExpense(
        expenseId: expenseId,
        description: description,
        amountPaise: amountPaise,
        category: category,
        paidBy: paidBy,
        createdAt: selectedDate,
        splits: splits,
        receiptImagePath: receiptImagePath,
        clearReceiptImage: clearReceiptImage && receiptImagePath == null,
        notes: notesText,
        clearNotes: notesText.isEmpty,
        tags: List<String>.from(selectedTags),
        originalCurrency: origCurr,
        originalAmountPaise: origAmt,
        exchangeRate: exRate,
        clearOriginalCurrency: origCurr == null,
        isPersonal: isPersonal,
      );
    }
  }

  static Future<bool> confirmAndDeleteExpense(
    BuildContext context,
    WidgetRef ref, {
    required String expenseId,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete expense?'),
        content: const Text('This will permanently delete this expense.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(expenseRepositoryProvider).deleteExpense(expenseId);
      return true;
    }
    return false;
  }

  static Future<String?> pickAndPersistBillPhoto(ImageSource source) async {
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: source,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 88,
    );
    if (file == null) return null;
    return LocalImageStore.persistImage(file.path, folder: 'receipts');
  }
}
