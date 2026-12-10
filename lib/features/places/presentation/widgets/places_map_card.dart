import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../domain/trip_place_model.dart';
import '../../services/cached_tile_provider.dart';
import '../../services/place_lookup_service.dart';
import 'place_map_widgets.dart';
import 'places_map_overlays.dart';

class PlacesMapCard extends StatelessWidget {
  final MapController mapController;
  final double mapHeight;
  final bool isDark;
  final MapTileStyle mapStyle;
  final String? geoapifyKey;
  final LatLng fallbackCenter;
  final double fallbackZoom;
  final List<TripPlaceModel> mapPlaces;
  final List<TripPlaceModel> geoStops;
  final List<LatLng> markerPoints;
  final List<LatLng> routePolylinePoints;
  final RoadRouteResult? roadRoute;
  final TripPlaceModel? selectedPlace;
  final int visitedCount;
  final int allPlacesCount;
  final int unpinnedCount;
  final int? selectedDay;
  final bool mapExpanded;
  final bool dropPinMode;
  final bool locatingMissing;
  final VoidCallback onMapReady;
  final ValueChanged<LatLng> onMapTapDropPin;
  final ValueChanged<LatLng> onMapLongPressDropPin;
  final ValueChanged<TripPlaceModel> onSelectPlace;
  final VoidCallback onFitCamera;
  final VoidCallback onToggleExpand;
  final VoidCallback onToggleDropPin;
  final VoidCallback onLocateMissing;
  final ValueChanged<bool> onOpenRouteInMaps;
  final ValueChanged<TripPlaceModel> onNavigateToStop;

  const PlacesMapCard({
    super.key,
    required this.mapController,
    required this.mapHeight,
    required this.isDark,
    required this.mapStyle,
    required this.geoapifyKey,
    required this.fallbackCenter,
    required this.fallbackZoom,
    required this.mapPlaces,
    required this.geoStops,
    required this.markerPoints,
    required this.routePolylinePoints,
    required this.roadRoute,
    required this.selectedPlace,
    required this.visitedCount,
    required this.allPlacesCount,
    required this.unpinnedCount,
    required this.selectedDay,
    required this.mapExpanded,
    required this.dropPinMode,
    required this.locatingMissing,
    required this.onMapReady,
    required this.onMapTapDropPin,
    required this.onMapLongPressDropPin,
    required this.onSelectPlace,
    required this.onFitCamera,
    required this.onToggleExpand,
    required this.onToggleDropPin,
    required this.onLocateMissing,
    required this.onOpenRouteInMaps,
    required this.onNavigateToStop,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Card(
        key: const Key('offline_places_map_preview'),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.75),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: mapHeight,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FlutterMap(
                    mapController: mapController,
                    options: MapOptions(
                      backgroundColor:
                          (isDark || mapStyle == MapTileStyle.dark)
                              ? const Color(0xFF11141C)
                              : const Color(0xFFEAF2EE),
                      initialCenter: fallbackCenter,
                      initialZoom: fallbackZoom,
                      initialCameraFit: geoStops.length >= 2
                          ? CameraFit.bounds(
                              bounds: LatLngBounds.fromPoints(
                                geoStops
                                    .map((p) => LatLng(p.latitude, p.longitude))
                                    .toList(),
                              ),
                              padding:
                                  const EdgeInsets.fromLTRB(44, 64, 44, 68),
                              maxZoom: 14.5,
                            )
                          : null,
                      interactionOptions: const InteractionOptions(
                        flags:
                            InteractiveFlag.all & ~InteractiveFlag.rotate,
                      ),
                      onMapReady: onMapReady,
                      onTap: (_, latLng) {
                        if (dropPinMode) {
                          onMapTapDropPin(latLng);
                        }
                      },
                      onLongPress: (_, latLng) => onMapLongPressDropPin(latLng),
                    ),
                    children: [
                      TileLayer(
                        key: ValueKey(
                          'tile_${mapStyle.name}_${geoapifyKey ?? "free"}',
                        ),
                        urlTemplate: mapStyle.primaryUrlTemplate(geoapifyKey),
                        fallbackUrl:
                            mapStyle.fallbackUrlTemplate(geoapifyKey),
                        subdomains: mapStyle.subdomainsFor(geoapifyKey),
                        retinaMode: mapStyle.isRetinaCapable(geoapifyKey) &&
                            MediaQuery.devicePixelRatioOf(context) > 1.2,
                        evictErrorTileStrategy:
                            EvictErrorTileStrategy.notVisibleRespectMargin,
                        userAgentPackageName: 'com.yeetrip.yeetrip',
                        tileProvider: CachedMapTileProvider(
                          style: mapStyle,
                          geoapifyApiKey: geoapifyKey,
                          headers: <String, String>{
                            'User-Agent':
                                'YeeTripApp/1.0 (https://yeetrip.local)',
                          },
                        ),
                      ),
                      if (routePolylinePoints.length >= 2)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: routePolylinePoints,
                              strokeWidth: roadRoute != null ? 5.0 : 3.2,
                              color: colorScheme.primary,
                              borderStrokeWidth: 2.0,
                              borderColor:
                                  Colors.white.withValues(alpha: 0.9),
                              pattern: roadRoute != null
                                  ? const StrokePattern.solid()
                                  : const StrokePattern.dotted(
                                      spacingFactor: 2.0,
                                    ),
                            ),
                          ],
                        ),
                      MarkerLayer(
                        markers: List.generate(
                          geoStops.length,
                          (idx) {
                            final p = geoStops[idx];
                            final orderNum = mapPlaces.indexOf(p) + 1;
                            final isSelected = p.id == selectedPlace?.id;
                            final pinColor = p.visited
                                ? const Color(0xFF059669)
                                : const Color(0xFFD97706);

                            return Marker(
                              point: markerPoints[idx],
                              width: isSelected ? 42 : 36,
                              height: isSelected ? 50 : 42,
                              alignment: Alignment.topCenter,
                              child: GestureDetector(
                                onTap: () => onSelectPlace(p),
                                child: StreetMapPinMarker(
                                  number: orderNum,
                                  color: pinColor,
                                  selected: isSelected,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  PlacesMapTopOverlay(
                    isDark: isDark,
                    roadRoute: roadRoute,
                    geoStopsCount: geoStops.length,
                    mapPlacesCount: mapPlaces.length,
                    visitedCount: visitedCount,
                    allPlacesCount: allPlacesCount,
                    mapExpanded: mapExpanded,
                    dropPinMode: dropPinMode,
                    onFitCamera: onFitCamera,
                    onToggleExpand: onToggleExpand,
                    onToggleDropPin: onToggleDropPin,
                  ),
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 8,
                    child: PlacesMapBottomActionBar(
                      isDark: isDark,
                      unpinnedCount: unpinnedCount,
                      locatingMissing: locatingMissing,
                      geoapifyKey: geoapifyKey,
                      mapStyle: mapStyle,
                      selectedDay: selectedDay,
                      mapPlacesCount: mapPlaces.length,
                      onLocateMissing: onLocateMissing,
                      onOpenRouteInMaps: onOpenRouteInMaps,
                    ),
                  ),
                ],
              ),
            ),
            if (selectedPlace != null)
              PlacesMapSpotlightFooter(
                selectedPlace: selectedPlace!,
                stopNumber: mapPlaces.indexOf(selectedPlace!) + 1,
                onNavigate: () => onNavigateToStop(selectedPlace!),
              ),
          ],
        ),
      ),
    );
  }
}
