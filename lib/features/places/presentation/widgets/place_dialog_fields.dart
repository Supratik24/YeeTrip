import 'package:flutter/material.dart';

import '../../domain/trip_place_model.dart';
import '../../services/place_lookup_service.dart';
import '../../services/places_ui_helpers.dart';

class NewPlaceInput {
  final String name;
  final double latitude;
  final double longitude;
  final String category;
  final int dayNumber;
  final String? note;
  final bool visited;

  const NewPlaceInput({
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.category,
    required this.dayNumber,
    this.note,
    this.visited = true,
  });
}

class PlaceSearchCandidateList extends StatelessWidget {
  final List<PlaceSearchCandidate> results;
  final ValueChanged<PlaceSearchCandidate> onPick;

  const PlaceSearchCandidateList({
    super.key,
    required this.results,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(maxHeight: 160),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: results.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (_, idx) {
          final c = results[idx];
          return ListTile(
            dense: true,
            leading: const Icon(Icons.location_on_outlined, size: 18),
            title: Text(
              c.shortName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              c.areaSummary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11),
            ),
            onTap: () => onPick(c),
          );
        },
      ),
    );
  }
}

class PlaceCategoryPicker extends StatelessWidget {
  final String selectedCategory;
  final ValueChanged<String> onSelected;

  const PlaceCategoryPicker({
    super.key,
    required this.selectedCategory,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Stop Type',
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: PlacePinCategory.values.map((c) {
            final selected = selectedCategory == c.key;
            return ChoiceChip(
              avatar: Icon(
                PlacesUiHelpers.iconForCategory(c.key),
                size: 15,
              ),
              label: Text(
                c.displayName,
                style: const TextStyle(fontSize: 11.5),
              ),
              selected: selected,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => onSelected(c.key),
            );
          }).toList(),
        ),
      ],
    );
  }
}

class PlaceDayVisitedRow extends StatelessWidget {
  final int daysCount;
  final int dayNumber;
  final bool visited;
  final ValueChanged<int> onDayChanged;
  final ValueChanged<bool> onVisitedChanged;

  const PlaceDayVisitedRow({
    super.key,
    required this.daysCount,
    required this.dayNumber,
    required this.visited,
    required this.onDayChanged,
    required this.onVisitedChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: dayNumber,
            decoration: const InputDecoration(
              labelText: 'Trip Day',
              isDense: true,
            ),
            items: List.generate(
              daysCount,
              (i) => DropdownMenuItem(
                value: i + 1,
                child: Text('Day ${i + 1}'),
              ),
            ),
            onChanged: (d) {
              if (d != null) onDayChanged(d);
            },
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Visited',
              style: TextStyle(fontSize: 13),
            ),
            value: visited,
            onChanged: onVisitedChanged,
          ),
        ),
      ],
    );
  }
}
