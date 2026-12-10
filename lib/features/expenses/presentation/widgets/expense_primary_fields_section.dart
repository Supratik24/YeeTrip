import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/categories.dart';
import '../../../../core/ml/smart_categorizer.dart';
import '../../../../core/money.dart';
import '../../../trips/domain/trip_model.dart';

class ExpensePrimaryFieldsSection extends StatelessWidget {
  final TextEditingController descriptionController;
  final TextEditingController amountController;
  final CategoryPrediction? smartPrediction;
  final String currencySymbol;
  final DateTime selectedDate;
  final String selectedCategory;
  final String? paidByTravelerId;
  final List<Traveler> travelers;
  final VoidCallback onAcceptPrediction;
  final VoidCallback onPickDate;
  final ValueChanged<String> onCategoryChanged;
  final ValueChanged<String> onPaidByChanged;

  const ExpensePrimaryFieldsSection({
    super.key,
    required this.descriptionController,
    required this.amountController,
    required this.smartPrediction,
    required this.currencySymbol,
    required this.selectedDate,
    required this.selectedCategory,
    required this.paidByTravelerId,
    required this.travelers,
    required this.onAcceptPrediction,
    required this.onPickDate,
    required this.onCategoryChanged,
    required this.onPaidByChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: descriptionController,
          decoration: const InputDecoration(
            labelText: 'Description',
            hintText: 'e.g. Seafood lunch, Taxi fare',
          ),
          textCapitalization: TextCapitalization.sentences,
          validator: (val) {
            if (val == null || val.trim().isEmpty) {
              return 'Description is required';
            }
            return null;
          },
        ),
        if (smartPrediction != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              ActionChip(
                key: const Key('smart_category_suggestion_chip'),
                avatar: const Icon(
                  Icons.auto_awesome,
                  size: 14,
                  color: Colors.purple,
                ),
                label: Text(
                  'Suggested: ${smartPrediction!.categoryKey} (${(smartPrediction!.confidence * 100).toInt()}%)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: onAcceptPrediction,
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextFormField(
                controller: amountController,
                decoration: InputDecoration(
                  labelText: 'Amount ($currencySymbol)',
                  hintText: 'e.g. 2,400.50',
                  prefixText: '$currencySymbol ',
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Amount is required';
                  }
                  try {
                    final paise = Money.decimalStringToPaise(val);
                    if (paise <= 0) {
                      return 'Must be greater than zero';
                    }
                  } catch (_) {
                    return 'Invalid amount';
                  }
                  return null;
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: InkWell(
                onTap: onPickDate,
                borderRadius: BorderRadius.circular(8),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Date',
                    suffixIcon: Icon(Icons.calendar_today, size: 16),
                  ),
                  child: Text(
                    DateFormat('dd MMM').format(selectedDate),
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget buildCategoryAndPayer() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(selectedCategory),
          initialValue: selectedCategory,
          decoration: const InputDecoration(
            labelText: 'Category',
          ),
          items: TripCategory.all.map((cat) {
            return DropdownMenuItem(
              value: cat.key,
              child: Text(cat.displayName),
            );
          }).toList(),
          onChanged: (val) {
            if (val != null) onCategoryChanged(val);
          },
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: paidByTravelerId,
          decoration: const InputDecoration(
            labelText: 'Paid by',
          ),
          items: travelers.map((t) {
            return DropdownMenuItem(
              value: t.id,
              child: Text(t.name),
            );
          }).toList(),
          onChanged: (val) {
            if (val != null) onPaidByChanged(val);
          },
        ),
      ],
    );
  }
}
