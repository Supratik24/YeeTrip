import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../domain/trip_place_model.dart';
import '../../services/cached_tile_provider.dart';
import '../../services/place_lookup_service.dart';
import '../../services/places_ui_flow_helper.dart';
import '../../services/places_ui_helpers.dart';
import 'geoapify_key_banner.dart';
import 'place_timeline_stop_card.dart';
import 'places_empty_and_filter.dart';
import 'places_map_card.dart';

class PlacesPopulatedView extends StatelessWidget {
  final MapController mapController;
  final bool mapReady;
  final bool mapExpanded;
  final bool dropPinMode;
  final bool locatingMissing;
  final MapTileStyle mapStyle;
  final String? geoapifyKey;
  final String filter;
  final int? selectedDay;
  final List<int> availableDays;
  final List<TripPlaceModel> allPlaces;
  final List<TripPlaceModel> visiblePlaces;
  final List<TripPlaceModel> mapPlaces;
  final List<TripPlaceModel> geoStops;
  final TripPlaceModel? selectedPlace;
  final RoadRouteResult? roadRoute;
  final LatLng? destinationCenter;
  final VoidCallback onMapReady;
  final ValueChanged<LatLng> onMapDropPin;
  final ValueChanged<TripPlaceModel> onSelectPlace;
  final VoidCallback onToggleExpand;
  final VoidCallback onToggleDropPin;
  final VoidCallback onLocateMissing;
  final ValueChanged<bool> onOpenRouteInMaps;
  final ValueChanged<TripPlaceModel> onNavigateToStop;
  final VoidCallback onOpenKeyDialog;
  final VoidCallback onSelectAll;
  final ValueChanged<String> onSelectFilter;
  final ValueChanged<int?> onSelectDay;
  final void Function(TripPlaceModel place, bool visited) onToggleVisited;
  final ValueChanged<TripPlaceModel> onLocateSingle;
  final ValueChanged<TripPlaceModel> onCopyCoords;
  final ValueChanged<TripPlaceModel> onDeletePlace;

  const PlacesPopulatedView({
    super.key,
    required this.mapController,
    required this.mapReady,
    required this.mapExpanded,
    required this.dropPinMode,
    required this.locatingMissing,
    required this.mapStyle,
    required this.geoapifyKey,
    required this.filter,
    required this.selectedDay,
    required this.availableDays,
    required this.allPlaces,
    required this.visiblePlaces,
    required this.mapPlaces,
    required this.geoStops,
    required this.selectedPlace,
    required this.roadRoute,
    required this.destinationCenter,
    required this.onMapReady,
    required this.onMapDropPin,
    required this.onSelectPlace,
    required this.onToggleExpand,
    required this.onToggleDropPin,
    required this.onLocateMissing,
    required this.onOpenRouteInMaps,
    required this.onNavigateToStop,
    required this.onOpenKeyDialog,
    required this.onSelectAll,
    required this.onSelectFilter,
    required this.onSelectDay,
    required this.onToggleVisited,
    required this.onLocateSingle,
    required this.onCopyCoords,
    required this.onDeletePlace,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenH = MediaQuery.sizeOf(context).height;
    final visitedCount = allPlaces.where((p) => p.visited).length;

    return Column(
      children: [
        PlacesMapCard(
          mapController: mapController,
          mapHeight:
              mapExpanded ? min(400.0, screenH * 0.50) : min(245.0, screenH * 0.34),
          isDark: isDark,
          mapStyle: mapStyle,
          geoapifyKey: geoapifyKey,
          fallbackCenter: geoStops.isNotEmpty
              ? LatLng(geoStops.first.latitude, geoStops.first.longitude)
              : (destinationCenter ?? const LatLng(20.5937, 78.9629)),
          fallbackZoom: geoStops.isNotEmpty
              ? 13.0
              : (destinationCenter != null ? 11.5 : 4.6),
          mapPlaces: mapPlaces,
          geoStops: geoStops,
          markerPoints: PlacesUiHelpers.computeMarkerPoints(geoStops),
          routePolylinePoints: roadRoute != null
              ? roadRoute!.points
              : geoStops.map((p) => LatLng(p.latitude, p.longitude)).toList(),
          roadRoute: roadRoute,
          selectedPlace: selectedPlace,
          visitedCount: visitedCount,
          allPlacesCount: allPlaces.length,
          unpinnedCount:
              allPlaces.where((p) => !p.hasExactCoordinates).length,
          selectedDay: selectedDay,
          mapExpanded: mapExpanded,
          dropPinMode: dropPinMode,
          locatingMissing: locatingMissing,
          onMapReady: onMapReady,
          onMapTapDropPin: onMapDropPin,
          onMapLongPressDropPin: onMapDropPin,
          onSelectPlace: onSelectPlace,
          onFitCamera: () => PlacesUiFlowHelper.fitStopsOnCamera(
            mapController: mapController,
            mapReady: mapReady,
            geoStops: geoStops,
          ),
          onToggleExpand: onToggleExpand,
          onToggleDropPin: onToggleDropPin,
          onLocateMissing: onLocateMissing,
          onOpenRouteInMaps: onOpenRouteInMaps,
          onNavigateToStop: onNavigateToStop,
        ),
        if (geoapifyKey == null) MissingMapApiKeyBanner(onTap: onOpenKeyDialog),
        PlacesFilterBar(
          filter: filter,
          selectedDay: selectedDay,
          allCount: allPlaces.length,
          visitedCount: visitedCount,
          availableDays: availableDays,
          onSelectAll: onSelectAll,
          onSelectFilter: onSelectFilter,
          onSelectDay: onSelectDay,
        ),
        Expanded(
          child: PlacesTimelineList(
            visiblePlaces: visiblePlaces,
            geoStops: geoStops,
            roadRoute: roadRoute,
            selectedPlaceId: selectedPlace?.id,
            onSelectPlace: onSelectPlace,
            onToggleVisited: onToggleVisited,
            onNavigate: onNavigateToStop,
            onLocateSingle: onLocateSingle,
            onCopyCoords: onCopyCoords,
            onDeletePlace: onDeletePlace,
          ),
        ),
      ],
    );
  }
}
