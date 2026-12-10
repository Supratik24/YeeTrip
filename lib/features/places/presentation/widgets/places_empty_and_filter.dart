import 'package:flutter/material.dart';

import 'geoapify_key_banner.dart';

class PlacesEmptyState extends StatelessWidget {
  final String? geoapifyKey;
  final bool importingItinerary;
  final VoidCallback onOpenKeyDialog;
  final VoidCallback onAddFirstStop;
  final VoidCallback onImportItinerary;

  const PlacesEmptyState({
    super.key,
    required this.geoapifyKey,
    required this.importingItinerary,
    required this.onOpenKeyDialog,
    required this.onAddFirstStop,
    required this.onImportItinerary,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    colorScheme.primaryContainer,
                    colorScheme.tertiaryContainer,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Icon(
                Icons.map_rounded,
                size: 46,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Pin places on the street map',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Add beaches, cafes, stays, or viewpoints in visit order (1, 2, 3...) — YeeTrip pins them on the street map and opens full GPS turn-by-turn navigation.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (geoapifyKey == null) ...[
              const SizedBox(height: 14),
              MissingMapApiKeyBanner(onTap: onOpenKeyDialog),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAddFirstStop,
              icon: const Icon(Icons.add_location_alt_rounded),
              label: const Text('Add first stop'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: importingItinerary ? null : onImportItinerary,
              icon: const Icon(Icons.event_note_rounded),
              label: const Text('Import from Itinerary'),
            ),
          ],
        ),
      ),
    );
  }
}

class PlacesFilterBar extends StatelessWidget {
  final String filter;
  final int? selectedDay;
  final int allCount;
  final int visitedCount;
  final List<int> availableDays;
  final VoidCallback onSelectAll;
  final ValueChanged<String> onSelectFilter;
  final ValueChanged<int?> onSelectDay;

  const PlacesFilterBar({
    super.key,
    required this.filter,
    required this.selectedDay,
    required this.allCount,
    required this.visitedCount,
    required this.availableDays,
    required this.onSelectAll,
    required this.onSelectFilter,
    required this.onSelectDay,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ChoiceChip(
              label: Text('All ($allCount)'),
              selected: filter == 'all' && selectedDay == null,
              onSelected: (_) => onSelectAll(),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: Text('Visited ($visitedCount)'),
              selected: filter == 'visited',
              onSelected: (_) => onSelectFilter('visited'),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: Text('To Visit (${allCount - visitedCount})'),
              selected: filter == 'planned',
              onSelected: (_) => onSelectFilter('planned'),
            ),
            if (availableDays.length > 1) ...[
              const SizedBox(width: 10),
              for (final d in availableDays) ...[
                ChoiceChip(
                  avatar: const Icon(
                    Icons.calendar_today_rounded,
                    size: 14,
                  ),
                  label: Text('Day $d'),
                  selected: selectedDay == d,
                  onSelected: (sel) => onSelectDay(sel ? d : null),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
