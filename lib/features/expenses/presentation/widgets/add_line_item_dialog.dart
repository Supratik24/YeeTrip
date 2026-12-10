import 'package:flutter/material.dart';

import '../../../../core/app_logger.dart';
import '../../../../core/money.dart';
import '../../../../core/receipt_parser.dart';

class AddLineItemDialog extends StatefulWidget {
  final String currencySymbol;
  final String Function() nextId;

  const AddLineItemDialog({
    super.key,
    required this.currencySymbol,
    required this.nextId,
  });

  @override
  State<AddLineItemDialog> createState() => _AddLineItemDialogState();
}

class _AddLineItemDialogState extends State<AddLineItemDialog> {
  final _nameController = TextEditingController();
  final _priceController = TextEditingController();
  bool _isFee = false;

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add bill item'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('line_item_name_field'),
                controller: _nameController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Item name',
                  hintText: 'e.g. Prawn Curry',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('line_item_price_field'),
                controller: _priceController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Item price (${widget.currencySymbol})',
                  hintText: 'e.g. 450.00',
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Tax / service charge (split proportionally)',
                  style: TextStyle(fontSize: 13),
                ),
                value: _isFee,
                onChanged: (v) => setState(() => _isFee = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_add_line_item_btn'),
          onPressed: () {
            final itemName = _nameController.text.trim();
            int? paise;
            try {
              paise = Money.decimalStringToPaise(_priceController.text);
            } catch (e, st) {
              AppLogger.logError('Invalid line item price input', e, st);
            }
            if (itemName.isEmpty || paise == null || paise <= 0) {
              return;
            }
            Navigator.of(context).pop(
              ReceiptLineItem(
                id: widget.nextId(),
                name: itemName,
                amountPaise: paise,
                isTaxOrFee: _isFee,
              ),
            );
          },
          child: const Text('Add item'),
        ),
      ],
    );
  }
}
