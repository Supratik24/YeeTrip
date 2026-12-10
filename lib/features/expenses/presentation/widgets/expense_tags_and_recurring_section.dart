import 'package:flutter/material.dart';

import '../../../trips/domain/trip_model.dart';
import '../../domain/expense_model.dart';
import 'expense_comments_sheet.dart';

class ExpenseTagsSection extends StatelessWidget {
  static const List<String> presetTags = [
    'lunch',
    'dinner',
    'breakfast',
    'optional',
    'reimbursable',
    'shared',
    'cash',
    'ticket',
  ];

  final List<String> selectedTags;
  final TextEditingController customTagController;
  final ValueChanged<String> onToggleTag;
  final VoidCallback onAddCustomTag;

  const ExpenseTagsSection({
    super.key,
    required this.selectedTags,
    required this.customTagController,
    required this.onToggleTag,
    required this.onAddCustomTag,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Tags (optional)',
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ...presetTags.map((tag) {
              final selected = selectedTags
                  .any((t) => t.toLowerCase() == tag.toLowerCase());
              return FilterChip(
                key: Key('tag_chip_$tag'),
                label: Text('#$tag'),
                selected: selected,
                onSelected: (_) => onToggleTag(tag),
                visualDensity: VisualDensity.compact,
              );
            }),
            ...selectedTags
                .where((t) => !presetTags.contains(t.toLowerCase()))
                .map(
                  (custom) => InputChip(
                    label: Text('#$custom'),
                    selected: true,
                    onDeleted: () => onToggleTag(custom),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('custom_tag_field'),
                controller: customTagController,
                decoration: const InputDecoration(
                  labelText: 'Add custom tag',
                  hintText: 'e.g. beach-shack, cab',
                  prefixText: '#',
                  isDense: true,
                ),
                onSubmitted: (_) => onAddCustomTag(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              key: const Key('add_custom_tag_btn'),
              onPressed: onAddCustomTag,
              icon: const Icon(Icons.add),
              tooltip: 'Add tag',
            ),
          ],
        ),
      ],
    );
  }
}

class ExpenseRecurringSection extends StatelessWidget {
  final bool isRecurringDaily;
  final bool generateAllRecurringNow;
  final TextEditingController recurringDaysController;
  final ValueChanged<bool> onToggleRecurring;
  final VoidCallback onDaysChanged;
  final ValueChanged<bool> onToggleGenerateAll;

  const ExpenseRecurringSection({
    super.key,
    required this.isRecurringDaily,
    required this.generateAllRecurringNow,
    required this.recurringDaysController,
    required this.onToggleRecurring,
    required this.onDaysChanged,
    required this.onToggleGenerateAll,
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
            key: const Key('toggle_recurring_chip'),
            avatar: const Icon(Icons.repeat_rounded, size: 16),
            label: Text(
              isRecurringDaily
                  ? 'Repeats daily (${recurringDaysController.text.trim().isEmpty ? "3" : recurringDaysController.text.trim()} days)'
                  : 'Repeat daily (Hotel / Multi-day)?',
            ),
            selected: isRecurringDaily,
            onSelected: onToggleRecurring,
          ),
        ),
        if (isRecurringDaily) ...[
          const SizedBox(height: 8),
          Material(
            key: const Key('recurring_options_box'),
            color: theme.colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: theme.colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  TextFormField(
                    key: const Key('recurring_days_field'),
                    controller: recurringDaysController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Number of days to repeat (N)',
                      hintText: 'e.g. 4 nights',
                      isDense: true,
                    ),
                    onChanged: (_) => onDaysChanged(),
                  ),
                  const SizedBox(height: 4),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Pre-fill all N days upfront',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: const Text(
                      'Turn off to auto-log each day as your trip progresses',
                      style: TextStyle(fontSize: 11),
                    ),
                    value: generateAllRecurringNow,
                    onChanged: onToggleGenerateAll,
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class ExpenseCommentsButton extends StatelessWidget {
  final TripWithDetails trip;
  final ExpenseWithSplits expense;

  const ExpenseCommentsButton({
    super.key,
    required this.trip,
    required this.expense,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OutlinedButton.icon(
      key: const Key('open_expense_comments_btn'),
      onPressed: () => ExpenseCommentsSheet.show(
        context,
        trip: trip,
        expense: expense,
      ),
      icon: Icon(
        expense.openDisputeCount > 0 ? Icons.flag : Icons.forum_outlined,
        color: expense.openDisputeCount > 0 ? theme.colorScheme.error : null,
      ),
      label: Text(
        expense.openDisputeCount > 0
            ? 'Comments & Disputes (${expense.commentCount} • ${expense.openDisputeCount} open)'
            : expense.commentCount > 0
                ? 'Comments (${expense.commentCount})'
                : 'Comments & Disputes',
      ),
    );
  }
}
