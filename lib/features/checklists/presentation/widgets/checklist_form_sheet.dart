import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/checklist_item_model.dart';

/// Modal bottom sheets for creating/editing checklist items and applying templates.
abstract final class ChecklistFormSheet {
  static const List<String> categories = [
    'Docs',
    'Clothing',
    'Tech',
    'Meds',
    'Gear',
    'Tasks',
  ];

  static Future<void> showItemSheet(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    ChecklistItemModel? existing,
  }) async {
    final titleController = TextEditingController(text: existing?.title ?? '');
    var section = existing?.section ?? ChecklistSection.packing.key;
    var category = existing?.category ?? 'Gear';
    var isShared = existing?.isShared ?? false;
    var assignedTravelerId = existing?.assignedTravelerId;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    existing == null
                        ? 'Add checklist item'
                        : 'Edit checklist item',
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    key: const Key('checklist_title_field'),
                    controller: titleController,
                    autofocus: existing == null,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Item or task',
                      hintText: 'e.g. Power bank, Aadhaar card, Offline map',
                    ),
                  ),
                  const SizedBox(height: 14),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(
                        value: ChecklistSection.packing.key,
                        icon: const Icon(Icons.backpack_outlined, size: 18),
                        label: const Text('Packing List'),
                      ),
                      ButtonSegment(
                        value: ChecklistSection.preTrip.key,
                        icon: const Icon(Icons.task_alt_rounded, size: 18),
                        label: const Text('Pre-Trip Task'),
                      ),
                    ],
                    selected: {section},
                    onSelectionChanged: (sel) =>
                        setModalState(() => section = sel.first),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Category',
                    style: Theme.of(ctx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: categories
                        .map(
                          (cat) => ChoiceChip(
                            label: Text(cat),
                            selected: category == cat,
                            onSelected: (_) =>
                                setModalState(() => category = cat),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: isShared,
                    title: const Text('Shared group item'),
                    subtitle: const Text(
                      'One traveler brings this for the whole group',
                    ),
                    onChanged: (v) => setModalState(() => isShared = v),
                  ),
                  if (trip.travelers.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Assigned to (optional)',
                      style: Theme.of(ctx).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('Unassigned'),
                          selected: assignedTravelerId == null,
                          onSelected: (_) => setModalState(
                            () => assignedTravelerId = null,
                          ),
                        ),
                        ...trip.travelers.map(
                          (t) => ChoiceChip(
                            label: Text(t.name),
                            selected: assignedTravelerId == t.id,
                            onSelected: (_) => setModalState(
                              () => assignedTravelerId = t.id,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    key: const Key('checklist_save_btn'),
                    onPressed: () async {
                      final title = titleController.text.trim();
                      if (title.isEmpty) return;
                      final repo = ref.read(checklistRepositoryProvider);
                      if (existing == null) {
                        await repo.addItem(
                          tripId: trip.id,
                          title: title,
                          section: section,
                          category: category,
                          assignedTravelerId: assignedTravelerId,
                          isShared: isShared,
                        );
                      } else {
                        await repo.updateItem(
                          itemId: existing.id,
                          title: title,
                          section: section,
                          category: category,
                          assignedTravelerId: assignedTravelerId,
                          clearAssignedTraveler: assignedTravelerId == null,
                          isShared: isShared,
                        );
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                    child: Text(existing == null ? 'Add Item' : 'Save Changes'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    titleController.dispose();
  }

  static Future<void> showTemplatesSheet(
    BuildContext context,
    WidgetRef ref, {
    required String tripId,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Starter Checklist Templates',
              style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              'Quick-add items without duplicating what you already have.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            ...ChecklistTemplates.presets.entries.map(
              (entry) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  leading: Icon(
                    entry.key.contains('Pre-Trip')
                        ? Icons.fact_check_outlined
                        : (entry.key.contains('Beach')
                            ? Icons.beach_access_outlined
                            : (entry.key.contains('Hills')
                                ? Icons.terrain_outlined
                                : Icons.groups_outlined)),
                  ),
                  title: Text(
                    entry.key,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text('${entry.value.length} items'),
                  trailing: FilledButton.tonal(
                    onPressed: () async {
                      final added = await ref
                          .read(checklistRepositoryProvider)
                          .addTemplateItems(tripId, entry.value);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text(
                              added > 0
                                  ? 'Added $added items from "${entry.key}"'
                                  : 'All "${entry.key}" items are already in your checklist',
                            ),
                          ),
                        );
                      }
                    },
                    child: const Text('Add'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
