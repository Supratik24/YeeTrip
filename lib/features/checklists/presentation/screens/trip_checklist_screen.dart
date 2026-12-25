import 'package:flutter/material.dart';
import '../../../../core/widgets/motion.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/checklist_item_model.dart';
import '../widgets/checklist_form_sheet.dart';

/// Packing list & pre-trip checklist screen for a trip.
class TripChecklistScreen extends ConsumerStatefulWidget {
  final String tripId;
  final bool embedded;

  const TripChecklistScreen({
    super.key,
    required this.tripId,
    this.embedded = false,
  });

  @override
  ConsumerState<TripChecklistScreen> createState() =>
      _TripChecklistScreenState();
}

class _TripChecklistScreenState extends ConsumerState<TripChecklistScreen> {
  String _filter = 'all'; // 'all', 'packing', 'pre_trip', 'shared'

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    final itemsAsync = ref.watch(tripChecklistProvider(widget.tripId));
    final cs = Theme.of(context).colorScheme;

    return tripAsync.when(
      loading: () => Scaffold(
        appBar: widget.embedded ? null : AppBar(title: const Text('Checklist')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: widget.embedded ? null : AppBar(title: const Text('Checklist')),
        body: Center(child: Text('Error loading trip: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return Scaffold(
            appBar: widget.embedded ? null : AppBar(title: const Text('Checklist')),
            body: const Center(child: Text('Trip not found')),
          );
        }

        final travelerNames = {
          for (final t in trip.travelers) t.id: t.name,
        };

        return Scaffold(
          appBar: widget.embedded
              ? null
              : AppBar(
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Packing & Pre-Trip'),
                      Text(
                        trip.name,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                  actions: [
                    IconButton(
                      key: const Key('checklist_templates_btn'),
                      tooltip: 'Starter Templates',
                      icon: const Icon(Icons.auto_awesome_outlined),
                      onPressed: () => ChecklistFormSheet.showTemplatesSheet(
                        context,
                        ref,
                        tripId: trip.id,
                      ),
                    ),
                  ],
                ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('add_checklist_item_fab'),
            onPressed: () => ChecklistFormSheet.showItemSheet(
              context,
              ref,
              trip: trip,
            ),
            icon: const Icon(Icons.add_task_rounded),
            label: const Text('Add Item'),
          ),
          body: itemsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) =>
                Center(child: Text('Error loading checklist: $err')),
            data: (items) {
              final total = items.length;
              final done = items.where((i) => i.isDone).length;
              final progress = total > 0 ? done / total : 0.0;
              final filtered = items.where((i) {
                return switch (_filter) {
                  'packing' => i.section == ChecklistSection.packing.key,
                  'pre_trip' => i.section == ChecklistSection.preTrip.key,
                  'shared' => i.isShared,
                  _ => true,
                };
              }).toList();

              return ResponsiveCenter(
                maxWidth: 760,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    total == 0
                                        ? 'No items yet'
                                        : '$done of $total completed',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  TextButton.icon(
                                    onPressed: () =>
                                        ChecklistFormSheet.showTemplatesSheet(
                                      context,
                                      ref,
                                      tripId: trip.id,
                                    ),
                                    icon: const Icon(
                                      Icons.playlist_add_check_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Templates'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 8,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          _filterChip('all', 'All ($total)'),
                          const SizedBox(width: 8),
                          _filterChip('packing', 'Packing'),
                          const SizedBox(width: 8),
                          _filterChip('pre_trip', 'Pre-Trip'),
                          const SizedBox(width: 8),
                          _filterChip('shared', 'Shared Gear'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: filtered.isEmpty
                          ? _EmptyChecklistView(
                              trip: trip,
                              isFiltered: items.isNotEmpty,
                              onResetFilter: () =>
                                  setState(() => _filter = 'all'),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: staggered((context, idx) {
                                final item = filtered[idx];
                                final assignee = item.assignedTravelerId != null
                                    ? travelerNames[item.assignedTravelerId]
                                    : null;
                                return Card(
                                  child: ListTile(
                                    onTap: () => ChecklistFormSheet.showItemSheet(
                                      context,
                                      ref,
                                      trip: trip,
                                      existing: item,
                                    ),
                                    leading: Checkbox(
                                      value: item.isDone,
                                      onChanged: (v) {
                                        if (v != null) {
                                          ref
                                              .read(checklistRepositoryProvider)
                                              .toggleDone(item.id, v);
                                        }
                                      },
                                    ),
                                    title: Text(
                                      item.title,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        decoration: item.isDone
                                            ? TextDecoration.lineThrough
                                            : null,
                                        color: item.isDone
                                            ? cs.onSurfaceVariant
                                            : null,
                                      ),
                                    ),
                                    subtitle: Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        _pill(
                                          context,
                                          ChecklistSection.fromKey(item.section)
                                              .label,
                                          cs.secondaryContainer,
                                          cs.onSecondaryContainer,
                                        ),
                                        _pill(
                                          context,
                                          item.category,
                                          cs.surfaceContainerHighest,
                                          cs.onSurfaceVariant,
                                        ),
                                        if (item.isShared)
                                          _pill(
                                            context,
                                            'Shared',
                                            cs.primaryContainer,
                                            cs.onPrimaryContainer,
                                          ),
                                        if (assignee != null)
                                          _pill(
                                            context,
                                            assignee,
                                            cs.tertiaryContainer,
                                            cs.onTertiaryContainer,
                                          ),
                                      ],
                                    ),
                                    trailing: IconButton(
                                      tooltip: 'Delete item',
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 20,
                                      ),
                                      onPressed: () => ref
                                          .read(checklistRepositoryProvider)
                                          .deleteItem(item.id),
                                    ),
                                  ),
                                );
                              }),
                            ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _filterChip(String key, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _filter == key,
      onSelected: (_) => setState(() => _filter = key),
    );
  }

  Widget _pill(BuildContext context, String label, Color bg, Color fg) {
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _EmptyChecklistView extends ConsumerWidget {
  final TripWithDetails trip;
  final bool isFiltered;
  final VoidCallback onResetFilter;

  const _EmptyChecklistView({
    required this.trip,
    required this.isFiltered,
    required this.onResetFilter,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.backpack_outlined, size: 52),
            const SizedBox(height: 12),
            Text(
              isFiltered
                  ? 'No matching checklist items'
                  : 'Pack smart & prep before departure',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              isFiltered
                  ? 'Try switching filters or add a new item.'
                  : 'Add custom gear or load a starter template like Pre-Trip Essentials or Hills & Trek.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            if (isFiltered)
              OutlinedButton(
                onPressed: onResetFilter,
                child: const Text('Show All Items'),
              )
            else
              FilledButton.icon(
                onPressed: () => ChecklistFormSheet.showTemplatesSheet(
                  context,
                  ref,
                  tripId: trip.id,
                ),
                icon: const Icon(Icons.auto_awesome_outlined),
                label: const Text('Load Starter Template'),
              ),
          ],
        ),
      ),
    );
  }
}
