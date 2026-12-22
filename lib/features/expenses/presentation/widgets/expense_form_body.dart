import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/money.dart';
import '../../../../core/receipt_parser.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/expense_model.dart';
import '../../services/expense_form_controller.dart';
import 'expense_foreign_currency_section.dart';
import 'expense_primary_fields_section.dart';
import 'expense_receipt_section.dart';
import 'expense_split_section.dart';
import 'expense_tags_and_recurring_section.dart';

class ExpenseFormBody extends StatelessWidget {
  final ExpenseFormController ctrl;
  final String? expenseId;
  final TripWithDetails trip;
  final List<Traveler> travelers;
  final ExpenseWithSplits? existingExpense;
  final VoidCallback onScanReceipt;
  final VoidCallback onAcceptPrediction;
  final VoidCallback onPickDate;
  final ValueChanged<String> onCategoryChanged;
  final ValueChanged<String> onPaidByChanged;
  final ValueChanged<bool> onToggleForeignCurrency;
  final ValueChanged<String> onForeignCurrencyChanged;
  final VoidCallback onForeignInputChanged;
  final VoidCallback? onRefreshFxRate;
  final ValueChanged<bool> onTogglePersonal;
  final VoidCallback onRemoveReceipt;
  final ValueChanged<ImageSource> onPickReceiptPhoto;
  final ValueChanged<String> onToggleTag;
  final VoidCallback onAddCustomTag;
  final ValueChanged<bool> onToggleRecurring;
  final VoidCallback onRecurringDaysChanged;
  final ValueChanged<bool> onToggleGenerateAll;
  final ValueChanged<SplitMode> onSplitModeChanged;
  final void Function(String travelerId, bool? val) onEqualChanged;
  final void Function(String travelerId, int nextWeight) onShareWeightChanged;
  final VoidCallback onAddItem;
  final ValueChanged<ReceiptLineItem> onToggleAssignAll;
  final ValueChanged<ReceiptLineItem> onRemoveItem;
  final ValueChanged<ReceiptLineItem>? onAddCharge;
  final void Function(String itemId, String travelerId, bool selected)
      onToggleItemAssignee;
  final VoidCallback onSave;

  const ExpenseFormBody({
    super.key,
    required this.ctrl,
    required this.expenseId,
    required this.trip,
    required this.travelers,
    required this.existingExpense,
    required this.onScanReceipt,
    required this.onAcceptPrediction,
    required this.onPickDate,
    required this.onCategoryChanged,
    required this.onPaidByChanged,
    required this.onToggleForeignCurrency,
    required this.onForeignCurrencyChanged,
    required this.onForeignInputChanged,
    this.onRefreshFxRate,
    required this.onTogglePersonal,
    required this.onRemoveReceipt,
    required this.onPickReceiptPhoto,
    required this.onToggleTag,
    required this.onAddCustomTag,
    required this.onToggleRecurring,
    required this.onRecurringDaysChanged,
    required this.onToggleGenerateAll,
    required this.onSplitModeChanged,
    required this.onEqualChanged,
    required this.onShareWeightChanged,
    required this.onAddItem,
    required this.onToggleAssignAll,
    required this.onRemoveItem,
    this.onAddCharge,
    required this.onToggleItemAssignee,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final sym = Money.symbolFor(trip.currency).trim();
    final primaryFields = ExpensePrimaryFieldsSection(
      descriptionController: ctrl.descriptionController,
      amountController: ctrl.amountController,
      smartPrediction: ctrl.smartPrediction,
      currencySymbol: sym,
      selectedDate: ctrl.selectedDate,
      selectedCategory: ctrl.selectedCategory,
      paidByTravelerId: ctrl.paidByTravelerId,
      travelers: travelers,
      onAcceptPrediction: onAcceptPrediction,
      onPickDate: onPickDate,
      onCategoryChanged: onCategoryChanged,
      onPaidByChanged: onPaidByChanged,
    );

    return ResponsiveCenter(
      child: Form(
        key: ctrl.formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ScanReceiptBannerCard(onScanBill: onScanReceipt),
            primaryFields,
            const SizedBox(height: 10),
            ExpenseForeignCurrencySection(
              tripCurrency: trip.currency,
              useForeignCurrency: ctrl.useForeignCurrency,
              foreignCurrencyCode: ctrl.foreignCurrencyCode,
              foreignAmountController: ctrl.foreignAmountController,
              exchangeRateController: ctrl.exchangeRateController,
              isLoadingRate: ctrl.isFetchingFxRate,
              isLiveRate: ctrl.isLiveFxRate,
              onToggle: onToggleForeignCurrency,
              onCurrencyChanged: onForeignCurrencyChanged,
              onInputChanged: onForeignInputChanged,
              onRefreshRate: onRefreshFxRate,
            ),
            const SizedBox(height: 16),
            primaryFields.buildCategoryAndPayer(),
            const SizedBox(height: 16),
            ReceiptAttachmentCard(
              receiptImagePath: ctrl.receiptImagePath,
              titleText: ctrl.descriptionController.text,
              onRemove: onRemoveReceipt,
              onPickPhoto: onPickReceiptPhoto,
            ),
            const SizedBox(height: 16),
            ExpenseTagsSection(
              selectedTags: ctrl.selectedTags,
              customTagController: ctrl.customTagController,
              onToggleTag: onToggleTag,
              onAddCustomTag: onAddCustomTag,
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('expense_notes_field'),
              controller: ctrl.notesController,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                hintText: 'Add details, coupon used, or split reason...',
                prefixIcon: Icon(Icons.notes_outlined, size: 20),
              ),
            ),
            if (expenseId == null && !ctrl.isPersonal) ...[
              const SizedBox(height: 12),
              ExpenseRecurringSection(
                isRecurringDaily: ctrl.isRecurringDaily,
                generateAllRecurringNow: ctrl.generateAllRecurringNow,
                recurringDaysController: ctrl.recurringDaysController,
                onToggleRecurring: onToggleRecurring,
                onDaysChanged: onRecurringDaysChanged,
                onToggleGenerateAll: onToggleGenerateAll,
              ),
            ],
            if (existingExpense != null && existingExpense!.id.isNotEmpty) ...[
              const SizedBox(height: 16),
              ExpenseCommentsButton(trip: trip, expense: existingExpense!),
            ],
            const SizedBox(height: 16),
            SwitchListTile.adaptive(
              key: const Key('personal_expense_switch'),
              contentPadding: EdgeInsets.zero,
              value: ctrl.isPersonal,
              title: const Text('Personal expense (don\'t split)'),
              subtitle: const Text(
                'Tracked in your trip log, excluded from group settle balances',
              ),
              onChanged: onTogglePersonal,
            ),
            if (!ctrl.isPersonal) ...[
              const SizedBox(height: 12),
              ExpenseSplitMethodHeader(
                splitMode: ctrl.splitMode,
                splitError: ctrl.splitError,
                onModeChanged: onSplitModeChanged,
              ),
              ExpenseSplitInputsSection(
                splitMode: ctrl.splitMode,
                trip: trip,
                travelers: travelers,
                currencySymbol: sym,
                equalIncludedTravelers: ctrl.equalIncludedTravelers,
                exactControllers: ctrl.exactControllers,
                percentControllers: ctrl.percentControllers,
                sharesWeights: ctrl.sharesWeights,
                lineItems: ctrl.lineItems,
                itemAssignees: ctrl.itemAssignees,
                amountText: ctrl.amountController.text,
                onEqualChanged: onEqualChanged,
                onShareWeightChanged: onShareWeightChanged,
                onAddItem: onAddItem,
                onScanReceipt: onScanReceipt,
                onToggleAssignAll: onToggleAssignAll,
                onRemoveItem: onRemoveItem,
                onAddCharge: onAddCharge,
                onToggleItemAssignee: onToggleItemAssignee,
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: ctrl.isSaving ? null : onSave,
              child: ctrl.isSaving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(expenseId == null ? 'Add expense' : 'Save changes'),
            ),
          ],
        ),
      ),
    );
  }
}
