import 'package:flutter/material.dart';

import '../../domain/trip_place_model.dart';
import '../../services/cached_tile_provider.dart';
import '../../services/place_lookup_service.dart';
import 'place_map_widgets.dart';

class PlacesMapTopOverlay extends StatelessWidget {
  final bool isDark;
  final RoadRouteResult? roadRoute;
  final int geoStopsCount;
  final int mapPlacesCount;
  final int visitedCount;
  final int allPlacesCount;
  final bool mapExpanded;
  final bool dropPinMode;
  final VoidCallback onFitCamera;
  final VoidCallback onToggleExpand;
  final VoidCallback onToggleDropPin;

  const PlacesMapTopOverlay({
    super.key,
    required this.isDark,
    required this.roadRoute,
    required this.geoStopsCount,
    required this.mapPlacesCount,
    required this.visitedCount,
    required this.allPlacesCount,
    required this.mapExpanded,
    required this.dropPinMode,
    required this.onFitCamera,
    required this.onToggleExpand,
    required this.onToggleDropPin,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          top: 10,
          left: 10,
          right: 52,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              MapHudPill(
                isDark: isDark,
                icon: Icons.route_rounded,
                iconColor: colorScheme.primary,
                label: roadRoute != null
                    ? '${roadRoute!.totalDistanceKm.toStringAsFixed(1)} km • ${roadRoute!.durationMinutes} min'
                    : '$geoStopsCount/$mapPlacesCount pinned',
              ),
              MapHudPill(
                isDark: isDark,
                icon: Icons.check_circle_rounded,
                iconColor: const Color(0xFF059669),
                label: '$visitedCount/$allPlacesCount visited',
              ),
            ],
          ),
        ),
        Positioned(
          top: 10,
          right: 10,
          child: Column(
            children: [
              MapRoundIconBtn(
                isDark: isDark,
                tooltip: 'Fit all stops',
                icon: Icons.center_focus_strong,
                onTap: onFitCamera,
              ),
              const SizedBox(height: 6),
              MapRoundIconBtn(
                isDark: isDark,
                tooltip: mapExpanded ? 'Compact map' : 'Expand map',
                icon: mapExpanded ? Icons.fullscreen_exit : Icons.fullscreen,
                onTap: onToggleExpand,
              ),
              const SizedBox(height: 6),
              MapRoundIconBtn(
                key: const Key('map_drop_pin_mode_btn'),
                isDark: isDark,
                highlighted: dropPinMode,
                tooltip: 'Tap map to drop pin',
                icon: Icons.add_location_alt_outlined,
                onTap: onToggleDropPin,
              ),
            ],
          ),
        ),
        if (dropPinMode)
          Positioned(
            top: 52,
            left: 12,
            right: 54,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'Tap anywhere on the map to drop a pin!',
                style: TextStyle(
                  color: colorScheme.onPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class PlacesMapBottomActionBar extends StatelessWidget {
  final bool isDark;
  final int unpinnedCount;
  final bool locatingMissing;
  final String? geoapifyKey;
  final MapTileStyle mapStyle;
  final int? selectedDay;
  final int mapPlacesCount;
  final VoidCallback onLocateMissing;
  final ValueChanged<bool> onOpenRouteInMaps;

  const PlacesMapBottomActionBar({
    super.key,
    required this.isDark,
    required this.unpinnedCount,
    required this.locatingMissing,
    required this.geoapifyKey,
    required this.mapStyle,
    required this.selectedDay,
    required this.mapPlacesCount,
    required this.onLocateMissing,
    required this.onOpenRouteInMaps,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (unpinnedCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: FilledButton.icon(
                    key: const Key('locate_missing_places_btn'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    onPressed: locatingMissing ? null : onLocateMissing,
                    icon: locatingMissing
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.location_searching, size: 14),
                    label: Text(
                      'Locate $unpinnedCount stop(s)',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: (isDark ? Colors.black : Colors.white)
                      .withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${geoapifyKey != null ? "© Geoapify • OSM" : "© OpenStreetMap"} (${mapStyle.label}) • Long-press to pin',
                  style: const TextStyle(fontSize: 9),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton.tonalIcon(
              key: const Key('open_full_route_maps_btn'),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                visualDensity: VisualDensity.compact,
                backgroundColor: isDark
                    ? colorScheme.primaryContainer
                    : Colors.white.withValues(alpha: 0.94),
              ),
              onPressed: () => onOpenRouteInMaps(false),
              icon: const Icon(Icons.directions_rounded, size: 16),
              label: Text(
                selectedDay != null
                    ? 'Route Day $selectedDay'
                    : 'Route 1→$mapPlacesCount',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (mapPlacesCount >= 2)
              PopupMenuButton<bool>(
                tooltip: 'Google Maps route options',
                padding: EdgeInsets.zero,
                iconSize: 20,
                onSelected: onOpenRouteInMaps,
                itemBuilder: (_) => const [
                  PopupMenuItem<bool>(
                    value: false,
                    child: Text('Trip route (Stop 1 → Last)'),
                  ),
                  PopupMenuItem<bool>(
                    value: true,
                    child: Text('Start from My Current GPS'),
                  ),
                ],
                child: Container(
                  margin: const EdgeInsets.only(left: 4),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: isDark
                        ? colorScheme.primaryContainer
                        : Colors.white.withValues(alpha: 0.94),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.my_location_rounded,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class PlacesMapSpotlightFooter extends StatelessWidget {
  final TripPlaceModel selectedPlace;
  final int stopNumber;
  final VoidCallback onNavigate;

  const PlacesMapSpotlightFooter({
    super.key,
    required this.selectedPlace,
    required this.stopNumber,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(
          top: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.my_location_rounded,
            size: 16,
            color: colorScheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Stop #$stopNumber • Day ${selectedPlace.dayNumber} • ${PlacePinCategory.fromKey(selectedPlace.category).displayName}'
              '${selectedPlace.hasExactCoordinates ? " • Pinned" : " • Tap Locate"}',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: onNavigate,
            icon: const Icon(Icons.near_me_rounded, size: 15),
            label: const Text('Navigate'),
          ),
        ],
      ),
    );
  }
}
