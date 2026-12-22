import 'package:flutter/material.dart';

import '../../../../core/constants/currencies.dart';
import '../../../../core/money.dart';

class ExpenseForeignCurrencySection extends StatelessWidget {
  final String tripCurrency;
  final bool useForeignCurrency;
  final String foreignCurrencyCode;
  final TextEditingController foreignAmountController;
  final TextEditingController exchangeRateController;
  final bool isLoadingRate;
  final bool isLiveRate;
  final ValueChanged<bool> onToggle;
  final ValueChanged<String> onCurrencyChanged;
  final VoidCallback onInputChanged;
  final VoidCallback? onRefreshRate;

  const ExpenseForeignCurrencySection({
    super.key,
    required this.tripCurrency,
    required this.useForeignCurrency,
    required this.foreignCurrencyCode,
    required this.foreignAmountController,
    required this.exchangeRateController,
    this.isLoadingRate = false,
    this.isLiveRate = false,
    required this.onToggle,
    required this.onCurrencyChanged,
    required this.onInputChanged,
    this.onRefreshRate,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: FilterChip(
            key: const Key('toggle_foreign_currency_chip'),
            avatar: const Icon(Icons.currency_exchange, size: 16),
            label: Text(
              useForeignCurrency
                  ? 'Converting from $foreignCurrencyCode → $tripCurrency'
                  : 'Paid in another currency?',
            ),
            selected: useForeignCurrency,
            onSelected: onToggle,
          ),
        ),
        if (useForeignCurrency) ...[
          const SizedBox(height: 10),
          Container(
            key: const Key('foreign_currency_box'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                DropdownButtonFormField<String>(
                  key: const Key('foreign_currency_dropdown'),
                  initialValue: foreignCurrencyCode,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Paid currency',
                    isDense: true,
                  ),
                  items: TripCurrency.all
                      .where((c) => c.code != tripCurrency)
                      .map(
                        (c) => DropdownMenuItem(
                          value: c.code,
                          child: Text(
                            '${c.flag} ${c.code} (${c.symbol.trim()}) — ${c.name}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) onCurrencyChanged(val);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const Key('foreign_amount_field'),
                        controller: foreignAmountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Original amount',
                          prefixText:
                              '${Money.symbolFor(foreignCurrencyCode).trim()} ',
                          isDense: true,
                        ),
                        onChanged: (_) => onInputChanged(),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        key: const Key('foreign_rate_field'),
                        controller: exchangeRateController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: '1 $foreignCurrencyCode = $tripCurrency',
                          isDense: true,
                        ),
                        onChanged: (_) => onInputChanged(),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      isLiveRate ? Icons.cloud_done_outlined : Icons.offline_bolt_outlined,
                      size: 14,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        isLiveRate
                            ? 'Live FX rate (cached offline)'
                            : 'Offline reference rate',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (onRefreshRate != null)
                      TextButton.icon(
                        key: const Key('refresh_fx_rate_btn'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: isLoadingRate ? null : onRefreshRate,
                        icon: isLoadingRate
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh, size: 14),
                        label: Text(isLoadingRate ? 'Updating...' : 'Live rate'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
