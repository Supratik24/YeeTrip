import 'package:flutter/material.dart';

import '../../../core/app_logger.dart';
import '../../../core/constants/categories.dart';
import '../../../core/constants/currencies.dart';
import '../../../core/ml/smart_categorizer.dart';
import '../../../core/money.dart';
import '../../../core/receipt_parser.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/expense_model.dart';
import 'expense_form_helpers.dart';
import 'expense_split_builder.dart';

/// Mutable form state and controller lifecycle holder for Add/Edit Expense.
class ExpenseFormController {
  final formKey = GlobalKey<FormState>();
  final descriptionController = TextEditingController();
  final amountController = TextEditingController();
  final notesController = TextEditingController();
  final customTagController = TextEditingController();
  final foreignAmountController = TextEditingController();
  final exchangeRateController = TextEditingController();
  final recurringDaysController = TextEditingController(text: '3');

  String selectedCategory = TripCategory.stay.key;
  String? paidByTravelerId;
  DateTime selectedDate = DateTime.now();
  SplitMode splitMode = SplitMode.equal;
  final List<String> selectedTags = [];

  bool useForeignCurrency = false;
  String foreignCurrencyCode = 'USD';
  bool isLiveFxRate = false;
  bool isFetchingFxRate = false;
  bool isPersonal = false;
  bool isRecurringDaily = false;
  bool generateAllRecurringNow = false;

  final Set<String> equalIncludedTravelers = {};
  final Map<String, TextEditingController> exactControllers = {};
  final Map<String, TextEditingController> percentControllers = {};
  final Map<String, int> sharesWeights = {};
  final List<ReceiptLineItem> lineItems = [];
  final Map<String, Set<String>> itemAssignees = {};
  int _customItemCounter = 0;

  String? receiptImagePath;
  bool clearReceiptImage = false;
  String? splitError;
  bool isSaving = false;
  bool initializedFromExisting = false;
  bool hasManuallyChangedCategory = false;
  CategoryPrediction? smartPrediction;

  // Prefill from quick add, applied once travelers are known.
  String? _pendingPayerId;
  Set<String>? _pendingParticipantIds;

  void applyInitialValues({
    String? initialDescription,
    String? initialCategory,
    String? initialAmountDecimal,
    String? initialNotes,
    String? initialPayerId,
    Set<String>? initialParticipantIds,
    bool initialIsPersonal = false,
  }) {
    _pendingPayerId = initialPayerId;
    _pendingParticipantIds = initialParticipantIds;
    if (initialIsPersonal) isPersonal = true;
    if (initialDescription != null && initialDescription.isNotEmpty) {
      descriptionController.text = initialDescription;
    }
    if (initialCategory != null &&
        TripCategory.all.any((c) => c.key == initialCategory)) {
      selectedCategory = initialCategory;
      hasManuallyChangedCategory = true;
    }
    if (initialAmountDecimal != null && initialAmountDecimal.isNotEmpty) {
      amountController.text = initialAmountDecimal;
    }
    if (initialNotes != null && initialNotes.isNotEmpty) {
      notesController.text = initialNotes;
    }
  }

  void dispose() {
    descriptionController.dispose();
    amountController.dispose();
    notesController.dispose();
    customTagController.dispose();
    foreignAmountController.dispose();
    exchangeRateController.dispose();
    recurringDaysController.dispose();
    for (final c in exactControllers.values) {
      c.dispose();
    }
    for (final c in percentControllers.values) {
      c.dispose();
    }
  }

  void initTravelers(
    TripWithDetails trip,
    List<Traveler> travelers, [
    ExpenseWithSplits? existing,
  ]) {
    if (travelers.isEmpty) return;
    final pendingPayer = _pendingPayerId;
    if (pendingPayer != null && travelers.any((t) => t.id == pendingPayer)) {
      paidByTravelerId ??= pendingPayer;
    }
    paidByTravelerId ??= existing?.paidBy ?? travelers.first.id;
    if (initializedFromExisting) return;

    if (existing != null) {
      descriptionController.text = existing.description;
      amountController.text = Money.paiseToDecimalString(existing.amountPaise);
      selectedCategory = existing.category;
      selectedDate = existing.createdAt;
      paidByTravelerId = existing.paidBy;
      receiptImagePath = existing.receiptImagePath;
      isPersonal = existing.isPersonal;
      notesController.text = existing.notes ?? '';
      selectedTags
        ..clear()
        ..addAll(existing.tags);
      if (existing.originalCurrency != null &&
          existing.originalAmountPaise != null &&
          existing.exchangeRate != null) {
        useForeignCurrency = true;
        foreignCurrencyCode = existing.originalCurrency!;
        foreignAmountController.text =
            Money.paiseToDecimalString(existing.originalAmountPaise!);
        exchangeRateController.text = existing.exchangeRate.toString();
      }
    } else {
      foreignCurrencyCode = trip.currency == 'INR' ? 'USD' : 'INR';
      exchangeRateController.text = TripCurrency.suggestedRate(
        foreignCurrencyCode,
        trip.currency,
      ).toString();
    }

    (
      equalIncluded: equalIncludedTravelers,
      exact: exactControllers,
      percent: percentControllers,
      weights: sharesWeights,
    ).populate(travelers: travelers, existing: existing);
    final pendingWith = _pendingParticipantIds
        ?.where((id) => travelers.any((t) => t.id == id))
        .toSet();
    if (existing == null && pendingWith != null && pendingWith.isNotEmpty) {
      equalIncludedTravelers
        ..clear()
        ..addAll(pendingWith);
    }
    initializedFromExisting = true;
  }

  void recalculateForeignConversion() {
    if (!useForeignCurrency) return;
    try {
      final rawAmt = foreignAmountController.text.trim();
      final rate = double.tryParse(exchangeRateController.text.trim());
      if (rawAmt.isEmpty || rate == null || rate <= 0) return;
      final sourceMinor = Money.decimalStringToPaise(rawAmt);
      final converted = Money.convertAmount(sourceMinor, exchangeRate: rate);
      amountController.text = Money.paiseToDecimalString(converted);
    } catch (e, st) {
      AppLogger.logError('Foreign conversion input parse skipped', e, st);
    }
  }

  String nextCustomItemId() => 'custom_${++_customItemCounter}';

  int applyScannedReceipt(ReceiptData receipt, TripWithDetails trip) {
    final nonTaxItems = receipt.lineItems.where((i) => !i.isTaxOrFee).toList();
    if (receipt.merchantName != null && receipt.merchantName!.isNotEmpty) {
      descriptionController.text = receipt.merchantName!;
    }
    if (receipt.amountPaise != null) {
      amountController.text = Money.paiseToDecimalString(receipt.amountPaise!);
    }
    if (receipt.date != null) selectedDate = receipt.date!;
    if (receipt.suggestedCategory.isNotEmpty) {
      selectedCategory = receipt.suggestedCategory;
    }
    if (receipt.imagePath != null && receipt.imagePath!.isNotEmpty) {
      receiptImagePath = receipt.imagePath;
      clearReceiptImage = false;
    }
    if (receipt.lineItems.isNotEmpty) {
      lineItems
        ..clear()
        ..addAll(receipt.lineItems);
      itemAssignees.clear();
      final defaultIds = trip.travelers.map((t) => t.id).toSet();
      for (final item in nonTaxItems) {
        itemAssignees[item.id] = Set<String>.from(defaultIds);
      }
      if (nonTaxItems.isNotEmpty) {
        splitMode = SplitMode.itemized;
        splitError = null;
      }
    }
    return nonTaxItems.length;
  }

  void addLineItem(ReceiptLineItem added, List<Traveler> travelers) {
    lineItems.add(added);
    if (!added.isTaxOrFee) {
      itemAssignees[added.id] = travelers.map((t) => t.id).toSet();
    }
    if (amountController.text.trim().isEmpty) {
      final sum = lineItems.fold<int>(0, (s, i) => s + i.amountPaise);
      if (sum > 0) amountController.text = Money.paiseToDecimalString(sum);
    }
  }

  List<ExpenseSplitModel> buildSplits({
    required int amountPaise,
    required String expenseId,
    required TripWithDetails trip,
  }) {
    if (isPersonal && trip.travelers.isNotEmpty) {
      return [
        ExpenseSplitModel(
          expenseId: expenseId,
          travelerId: paidByTravelerId ?? trip.travelers.first.id,
          sharePaise: amountPaise,
        ),
      ];
    }
    return ExpenseSplitBuilder.calculateSplits(
      splitMode: splitMode,
      totalPaise: amountPaise,
      expenseId: expenseId,
      travelers: trip.travelers,
      equalIncludedTravelers: equalIncludedTravelers,
      exactAmountsText: exactControllers.map((k, v) => MapEntry(k, v.text)),
      percentAmountsText:
          percentControllers.map((k, v) => MapEntry(k, v.text)),
      sharesWeights: sharesWeights,
      lineItems: lineItems,
      itemAssignees: itemAssignees,
      currencyCode: trip.currency,
    );
  }
}
