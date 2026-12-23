import 'package:flutter/material.dart';

import '../../../../core/widgets/motion.dart';
import '../../domain/trip_place_model.dart';
import '../../services/place_lookup_service.dart';
import '../../services/places_ui_helpers.dart';
import 'place_map_widgets.dart';

class PlacesTimelineList extends StatelessWidget {
  final List<TripPlaceModel> visiblePlaces;
  final List<TripPlaceModel> geoStops;
  final RoadRouteResult? roadRoute;
  final String? selectedPlaceId;
  final ValueChanged<TripPlaceModel> onSelectPlace;
  final void Function(TripPlaceModel place, bool visited) onToggleVisited;
  final ValueChanged<TripPlaceModel> onNavigate;
  final ValueChanged<TripPlaceModel> onLocateSingle;
  final ValueChanged<TripPlaceModel> onCopyCoords;
  final ValueChanged<TripPlaceModel> onDeletePlace;

  const PlacesTimelineList({
    super.key,
    required this.visiblePlaces,
    required this.geoStops,
    required this.roadRoute,
    required this.selectedPlaceId,
    required this.onSelectPlace,
    required this.onToggleVisited,
    required this.onNavigate,
    required this.onLocateSingle,
    required this.onCopyCoords,
    required this.onDeletePlace,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    if (visiblePlaces.isEmpty) {
      return Center(
        child: Text(
          'No stops match this filter.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 88),
      itemCount: visiblePlaces.length,
      itemBuilder: staggered((context, idx) {
        final place = visiblePlaces[idx];
        final prevPlace = idx > 0 ? visiblePlaces[idx - 1] : null;
        final hopKm = prevPlace?.distanceKmTo(place);
        final geoIdx = geoStops.indexOf(place);
        final prevGeoIdx =
            prevPlace != null ? geoStops.indexOf(prevPlace) : -1;
        double? legKm;
        int? legMin;
        if (roadRoute != null &&
            prevGeoIdx >= 0 &&
            geoIdx == prevGeoIdx + 1 &&
            prevGeoIdx < roadRoute!.legDistancesKm.length) {
          legKm = roadRoute!.legDistancesKm[prevGeoIdx];
          legMin = roadRoute!.legDurationsMinutes[prevGeoIdx];
        }
        return _PlaceTimelineStopTile(
          index: idx,
          place: place,
          hopKm: hopKm,
          legKm: legKm,
          legMin: legMin,
          isSelected: place.id == selectedPlaceId,
          isFirst: idx == 0,
          isLast: idx == visiblePlaces.length - 1,
          onSelectPlace: () => onSelectPlace(place),
          onToggleVisited: (v) => onToggleVisited(place, v),
          onNavigate: () => onNavigate(place),
          onLocateSingle: () => onLocateSingle(place),
          onCopyCoords: () => onCopyCoords(place),
          onDeletePlace: () => onDeletePlace(place),
        );
      }),
    );
  }
}

class _PlaceTimelineStopTile extends StatelessWidget {
  final int index;
  final TripPlaceModel place;
  final double? hopKm;
  final double? legKm;
  final int? legMin;
  final bool isSelected;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onSelectPlace;
  final ValueChanged<bool> onToggleVisited;
  final VoidCallback onNavigate;
  final VoidCallback onLocateSingle;
  final VoidCallback onCopyCoords;
  final VoidCallback onDeletePlace;

  const _PlaceTimelineStopTile({
    required this.index,
    required this.place,
    required this.hopKm,
    required this.legKm,
    required this.legMin,
    required this.isSelected,
    required this.isFirst,
    required this.isLast,
    required this.onSelectPlace,
    required this.onToggleVisited,
    required this.onNavigate,
    required this.onLocateSingle,
    required this.onCopyCoords,
    required this.onDeletePlace,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final catColor = PlacesUiHelpers.colorForCategory(
      place.category,
      colorScheme,
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 32,
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    width: 2.5,
                    color: isFirst
                        ? Colors.transparent
                        : colorScheme.primary.withValues(alpha: 0.3),
                  ),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: isSelected ? 26 : 22,
                  height: isSelected ? 26 : 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: place.visited ? const Color(0xFF059669) : catColor,
                    border: Border.all(
                      color: isSelected
                          ? colorScheme.primaryContainer
                          : colorScheme.surface,
                      width: isSelected ? 3 : 2,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      '${index + 1}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    width: 2.5,
                    color: isLast
                        ? Colors.transparent
                        : colorScheme.primary.withValues(alpha: 0.3),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Card(
              key: Key('place_pin_card_${place.id}'),
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.outlineVariant.withValues(alpha: 0.7),
                  width: isSelected ? 1.6 : 1.0,
                ),
              ),
              color: isSelected
                  ? colorScheme.primaryContainer.withValues(alpha: 0.18)
                  : null,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: onSelectPlace,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _StopCardHeader(
                        place: place,
                        catColor: catColor,
                        legKm: legKm,
                        legMin: legMin,
                        hopKm: hopKm,
                        onToggleVisited: onToggleVisited,
                      ),
                      if (place.addressNote != null &&
                          place.addressNote!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(
                              Icons.place_outlined,
                              size: 14,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                place.addressNote!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          FilledButton.tonalIcon(
                            key: Key('open_maps_place_${place.id}'),
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                            ),
                            onPressed: onNavigate,
                            icon: const Icon(Icons.directions_rounded, size: 16),
                            label: const Text('Navigate'),
                          ),
                          if (!place.hasExactCoordinates) ...[
                            const SizedBox(width: 6),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: onLocateSingle,
                              icon: const Icon(
                                Icons.add_location_alt_outlined,
                                size: 15,
                              ),
                              label: const Text('Pin now'),
                            ),
                          ] else ...[
                            const SizedBox(width: 6),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: onCopyCoords,
                              icon: const Icon(Icons.copy, size: 15),
                              label: const Text('Coords'),
                            ),
                          ],
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            tooltip: 'Delete place',
                            onPressed: onDeletePlace,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StopCardHeader extends StatelessWidget {
  final TripPlaceModel place;
  final Color catColor;
  final double? legKm;
  final int? legMin;
  final double? hopKm;
  final ValueChanged<bool> onToggleVisited;

  const _StopCardHeader({
    required this.place,
    required this.catColor,
    required this.legKm,
    required this.legMin,
    required this.hopKm,
    required this.onToggleVisited,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: catColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            PlacesUiHelpers.iconForCategory(place.category),
            size: 18,
            color: catColor,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                place.name,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  PlaceMiniTag(
                    label: 'Day ${place.dayNumber}',
                    color: colorScheme.primary,
                  ),
                  PlaceMiniTag(
                    label: PlacePinCategory.fromKey(place.category).displayName,
                    color: catColor,
                  ),
                  if (legKm != null)
                    PlaceMiniTag(
                      label: legKm! < 1
                          ? '${(legKm! * 1000).round()} m${legMin != null && legMin! > 0 ? " • ${legMin}m" : ""}'
                          : '${legKm!.toStringAsFixed(1)} km${legMin != null && legMin! > 0 ? " • ${legMin}m" : ""}',
                      color: colorScheme.tertiary,
                    )
                  else if (hopKm != null)
                    PlaceMiniTag(
                      label: hopKm! < 1
                          ? '${(hopKm! * 1000).round()} m hop'
                          : '~${hopKm!.toStringAsFixed(1)} km',
                      color: colorScheme.tertiary,
                    ),
                  if (!place.hasExactCoordinates)
                    PlaceMiniTag(
                      label: 'Unpinned',
                      color: colorScheme.error,
                    ),
                ],
              ),
            ],
          ),
        ),
        FilterChip(
          label: Text(place.visited ? 'Visited' : 'To Visit'),
          selected: place.visited,
          visualDensity: VisualDensity.compact,
          onSelected: onToggleVisited,
        ),
      ],
    );
  }
}
