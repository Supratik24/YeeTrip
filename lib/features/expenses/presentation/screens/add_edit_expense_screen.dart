import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/constants/currencies.dart';
import '../../../../core/ml/ml_providers.dart';
import '../../../../core/money.dart';
import '../../../../core/receipt_parser.dart';
import '../../../../core/services/fx_rate_service.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/expense_model.dart';
import '../../services/expense_form_controller.dart';
import '../../services/expense_form_helpers.dart';
import '../../services/expense_save_service.dart';
import '../widgets/add_line_item_dialog.dart';
import '../widgets/expense_form_body.dart';
import '../widgets/receipt_scanner_sheet.dart';

/// Screen to add or edit an expense with 4 split modes, tags, notes, multi-currency conversion, and comments.
class AddEditExpenseScreen extends ConsumerStatefulWidget {
  final String tripId;
  final String? expenseId;
  final String? initialDescription;
  final String? initialCategory;
  final String? initialAmountDecimal;
  final String? initialNotes;
  final String? initialPayerId;
  final Set<String>? initialParticipantIds;
  final bool initialIsPersonal;

  const AddEditExpenseScreen({
    super.key,
    required this.tripId,
    this.expenseId,
    this.initialDescription,
    this.initialCategory,
    this.initialAmountDecimal,
    this.initialNotes,
    this.initialPayerId,
    this.initialParticipantIds,
    this.initialIsPersonal = false,
  });

  @override
  ConsumerState<AddEditExpenseScreen> createState() =>
      _AddEditExpenseScreenState();
}

class _AddEditExpenseScreenState extends ConsumerState<AddEditExpenseScreen> {
  final _ctrl = ExpenseFormController();

  @override
  void initState() {
    super.initState();
    _ctrl.descriptionController.addListener(_onDescriptionChanged);
    if (widget.expenseId == null) {
      _ctrl.applyInitialValues(
        initialDescription: widget.initialDescription,
        initialCategory: widget.initialCategory,
        initialAmountDecimal: widget.initialAmountDecimal,
        initialNotes: widget.initialNotes,
        initialPayerId: widget.initialPayerId,
        initialParticipantIds: widget.initialParticipantIds,
        initialIsPersonal: widget.initialIsPersonal,
      );
    }
  }

  void _onDescriptionChanged() {
    final text = _ctrl.descriptionController.text.trim();
    if (text.isEmpty) {
      if (_ctrl.smartPrediction != null) {
        setState(() => _ctrl.smartPrediction = null);
      }
      return;
    }
    final prediction = ref.read(smartCategorizerProvider).predict(text);
    setState(() {
      _ctrl.smartPrediction = prediction.confidence >= 0.40 ? prediction : null;
      if (!_ctrl.hasManuallyChangedCategory &&
          prediction.isHighConfidence &&
          widget.expenseId == null) {
        _ctrl.selectedCategory = prediction.categoryKey;
      }
    });
  }

  @override
  void dispose() {
    _ctrl.descriptionController.removeListener(_onDescriptionChanged);
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _ctrl.selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked != null) setState(() => _ctrl.selectedDate = picked);
  }

  void _addCustomTag() {
    final tag =
        ExpenseFormHelpers.normalizeCustomTag(_ctrl.customTagController.text);
    if (tag == null) return;
    if (!_ctrl.selectedTags.any((t) => t.toLowerCase() == tag.toLowerCase())) {
      setState(() => _ctrl.selectedTags.add(tag));
    }
    _ctrl.customTagController.clear();
  }

  void _toggleTag(String tag) {
    setState(() {
      final idx = _ctrl.selectedTags.indexWhere(
        (t) => t.toLowerCase() == tag.toLowerCase(),
      );
      idx >= 0 ? _ctrl.selectedTags.removeAt(idx) : _ctrl.selectedTags.add(tag);
    });
  }

  Future<void> _save(TripWithDetails trip) async {
    if (_ctrl.isSaving) return;
    if (!(_ctrl.formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _ctrl.splitError = null;
      _ctrl.isSaving = true;
    });
    try {
      final amountPaise =
          Money.decimalStringToPaise(_ctrl.amountController.text);
      final splits = _ctrl.buildSplits(
        amountPaise: amountPaise,
        expenseId: widget.expenseId ?? '',
        trip: trip,
      );
      await ExpenseSaveService.saveExpense(
        ref,
        tripId: widget.tripId,
        expenseId: widget.expenseId,
        trip: trip,
        description: _ctrl.descriptionController.text.trim(),
        amountPaise: amountPaise,
        category: _ctrl.selectedCategory,
        paidBy: _ctrl.paidByTravelerId!,
        selectedDate: _ctrl.selectedDate,
        splits: splits,
        receiptImagePath: _ctrl.receiptImagePath,
        clearReceiptImage: _ctrl.clearReceiptImage,
        notesText: _ctrl.notesController.text.trim(),
        selectedTags: _ctrl.selectedTags,
        useForeignCurrency: _ctrl.useForeignCurrency,
        foreignCurrencyCode: _ctrl.foreignCurrencyCode,
        foreignAmountText: _ctrl.foreignAmountController.text,
        exchangeRateText: _ctrl.exchangeRateController.text,
        isPersonal: _ctrl.isPersonal,
        isRecurringDaily: _ctrl.isRecurringDaily && !_ctrl.isPersonal,
        recurringDaysText: _ctrl.recurringDaysController.text,
        generateAllRecurringNow: _ctrl.generateAllRecurringNow,
      );
      if (mounted) context.pop();
    } catch (e) {
      setState(() {
        _ctrl.splitError = e.toString().replaceFirst('ArgumentError: ', '');
      });
    } finally {
      if (mounted) setState(() => _ctrl.isSaving = false);
    }
  }

  Future<void> _delete() async {
    if (widget.expenseId == null) return;
    final trip = ref.read(tripDetailsProvider(widget.tripId)).value;
    if (trip != null && trip.isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Trip is locked — unlock it from Settle up first.'),
        ),
      );
      return;
    }
    final deleted = await ExpenseSaveService.confirmAndDeleteExpense(
      context,
      ref,
      expenseId: widget.expenseId!,
    );
    if (deleted && mounted) context.pop();
  }

  Future<void> _attachBillPhoto(ImageSource source) async {
    try {
      final saved = await ExpenseSaveService.pickAndPersistBillPhoto(source);
      if (saved != null && mounted) {
        setState(() {
          _ctrl.receiptImagePath = saved;
          _ctrl.clearReceiptImage = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not attach photo: $e')),
        );
      }
    }
  }

  void _openReceiptScanner(BuildContext context, TripWithDetails trip) {
    ReceiptScannerSheet.show(
      context,
      onReceiptApplied: (receipt) {
        late final int nonTaxCount;
        setState(() {
          nonTaxCount = _ctrl.applyScannedReceipt(receipt, trip);
        });
        ExpenseFormHelpers.showReceiptAppliedSnack(
          context,
          receipt,
          trip,
          nonTaxCount,
        );
      },
    );
  }

  Future<void> _fetchLiveFxRate(
    TripWithDetails trip, {
    bool forceRefresh = false,
  }) async {
    setState(() => _ctrl.isFetchingFxRate = true);
    final quote = await ref.read(fxRateServiceProvider).getRate(
          fromCurrency: _ctrl.foreignCurrencyCode,
          toCurrency: trip.currency,
          forceRefresh: forceRefresh,
        );
    if (!mounted) return;
    setState(() {
      _ctrl.isFetchingFxRate = false;
      _ctrl.isLiveFxRate = quote.isLive;
      _ctrl.exchangeRateController.text = quote.rate.toString();
      _ctrl.recalculateForeignConversion();
    });
  }

  Future<void> _showAddLineItemDialog(
    BuildContext context,
    TripWithDetails trip,
  ) async {
    final added = await showDialog<ReceiptLineItem>(
      context: context,
      builder: (_) => AddLineItemDialog(
        currencySymbol: Money.symbolFor(trip.currency).trim(),
        nextId: _ctrl.nextCustomItemId,
      ),
    );
    if (added != null && mounted) {
      setState(() => _ctrl.addLineItem(added, trip.travelers));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    return tripAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Expense')),
        body: Center(child: Text('Error: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return const Scaffold(body: Center(child: Text('Trip not found')));
        }
        final travelers = trip.travelers;
        ExpenseWithSplits? existingExpense;
        if (widget.expenseId != null) {
          existingExpense =
              ref.watch(tripExpensesProvider(widget.tripId)).asData?.value
                  .firstWhere(
                    (e) => e.id == widget.expenseId,
                    orElse: () => ExpenseWithSplits(
                      id: '',
                      tripId: '',
                      description: '',
                      amountPaise: 0,
                      category: '',
                      paidBy: '',
                      createdAt: DateTime.now(),
                    ),
                  );
        }
        _ctrl.initTravelers(trip, travelers, existingExpense);

        return Scaffold(
          appBar: AppBar(
            title: Text(widget.expenseId == null ? 'Add expense' : 'Edit expense'),
            actions: [
              IconButton(
                key: const Key('appbar_scan_receipt_button'),
                icon: const Icon(Icons.document_scanner_outlined),
                onPressed: () => _openReceiptScanner(context, trip),
                tooltip: 'Scan Receipt / Bill',
              ),
              if (widget.expenseId != null)
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _delete,
                  tooltip: 'Delete expense',
                ),
            ],
          ),
          body: ExpenseFormBody(
            ctrl: _ctrl,
            expenseId: widget.expenseId,
            trip: trip,
            travelers: travelers,
            existingExpense: existingExpense,
            onScanReceipt: () => _openReceiptScanner(context, trip),
            onAcceptPrediction: () => setState(() {
              _ctrl.selectedCategory = _ctrl.smartPrediction!.categoryKey;
              _ctrl.hasManuallyChangedCategory = true;
            }),
            onPickDate: _pickDate,
            onCategoryChanged: (val) => setState(() {
              _ctrl.selectedCategory = val;
              _ctrl.hasManuallyChangedCategory = true;
            }),
            onPaidByChanged: (val) => setState(() => _ctrl.paidByTravelerId = val),
            onToggleForeignCurrency: (selected) {
              setState(() {
                _ctrl.useForeignCurrency = selected;
                if (selected) {
                  if (_ctrl.foreignCurrencyCode == trip.currency) {
                    _ctrl.foreignCurrencyCode =
                        trip.currency == 'INR' ? 'USD' : 'INR';
                  }
                  if (_ctrl.exchangeRateController.text.trim().isEmpty) {
                    _ctrl.exchangeRateController.text =
                        TripCurrency.suggestedRate(
                      _ctrl.foreignCurrencyCode,
                      trip.currency,
                    ).toString();
                  }
                  _ctrl.recalculateForeignConversion();
                }
              });
              if (selected) {
                unawaited(_fetchLiveFxRate(trip));
              }
            },
            onForeignCurrencyChanged: (val) {
              setState(() {
                _ctrl.foreignCurrencyCode = val;
                _ctrl.exchangeRateController.text =
                    TripCurrency.suggestedRate(val, trip.currency).toString();
                _ctrl.recalculateForeignConversion();
              });
              unawaited(_fetchLiveFxRate(trip));
            },
            onForeignInputChanged: _ctrl.recalculateForeignConversion,
            onRefreshFxRate: () => _fetchLiveFxRate(trip, forceRefresh: true),
            onTogglePersonal: (v) => setState(() {
              _ctrl.isPersonal = v;
              _ctrl.splitError = null;
            }),
            onRemoveReceipt: () => setState(() {
              _ctrl.receiptImagePath = null;
              _ctrl.clearReceiptImage = true;
            }),
            onPickReceiptPhoto: _attachBillPhoto,
            onToggleTag: _toggleTag,
            onAddCustomTag: _addCustomTag,
            onToggleRecurring: (v) =>
                setState(() => _ctrl.isRecurringDaily = v),
            onRecurringDaysChanged: () => setState(() {}),
            onToggleGenerateAll: (v) =>
                setState(() => _ctrl.generateAllRecurringNow = v),
            onSplitModeChanged: (mode) => setState(() {
              _ctrl.splitMode = mode;
              _ctrl.splitError = null;
            }),
            onEqualChanged: (id, val) => setState(() {
              if (val == true) {
                _ctrl.equalIncludedTravelers.add(id);
              } else if (_ctrl.equalIncludedTravelers.length > 1) {
                _ctrl.equalIncludedTravelers.remove(id);
              }
            }),
            onShareWeightChanged: (id, nextWeight) =>
                setState(() => _ctrl.sharesWeights[id] = nextWeight),
            onAddItem: () => _showAddLineItemDialog(context, trip),
            onToggleAssignAll: (item) => setState(() {
              final assigned = _ctrl.itemAssignees[item.id] ?? <String>{};
              final allSelected =
                  travelers.every((t) => assigned.contains(t.id));
              _ctrl.itemAssignees[item.id] = allSelected
                  ? <String>{}
                  : travelers.map((t) => t.id).toSet();
            }),
            onRemoveItem: (item) => setState(() {
              _ctrl.lineItems.removeWhere((i) => i.id == item.id);
              _ctrl.itemAssignees.remove(item.id);
            }),
            onAddCharge: (fee) => setState(() {
              _ctrl.lineItems.add(fee);
              final sum =
                  _ctrl.lineItems.fold<int>(0, (s, i) => s + i.amountPaise);
              _ctrl.amountController.text = Money.paiseToDecimalString(sum);
            }),
            onToggleItemAssignee: (itemId, travelerId, selected) => setState(() {
              final next = Set<String>.from(
                _ctrl.itemAssignees[itemId] ?? const <String>{},
              );
              selected ? next.add(travelerId) : next.remove(travelerId);
              _ctrl.itemAssignees[itemId] = next;
            }),
            onSave: () => _save(trip),
          ),
        );
      },
    );
  }
}
