import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/trip_place_model.dart';
import '../../services/cached_tile_provider.dart';
import '../../services/map_api_config.dart';
import '../../services/place_lookup_service.dart';
import '../../services/places_ui_flow_helper.dart';
import '../../services/places_ui_helpers.dart';
import '../widgets/geoapify_key_banner.dart';
import '../widgets/places_app_bar.dart';
import '../widgets/places_empty_and_filter.dart';
import '../widgets/places_populated_view.dart';

/// Interactive street-map & timeline planner for trip destinations ("Places & Route").
class TripPlacesScreen extends ConsumerStatefulWidget {
  final String tripId;
  final bool embedded;

  const TripPlacesScreen({
    super.key,
    required this.tripId,
    this.embedded = false,
  });

  @override
  ConsumerState<TripPlacesScreen> createState() => _TripPlacesScreenState();
}

class _TripPlacesScreenState extends ConsumerState<TripPlacesScreen> {
  final MapController _mapController = MapController();

  String _filter = 'all'; // 'all', 'visited', 'planned'
  int? _selectedDay;
  String? _selectedPlaceId;
  bool _importingItinerary = false;
  bool _locatingMissing = false;
  bool _dropPinMode = false;
  bool _mapExpanded = false;
  bool _mapReady = false;
  MapTileStyle? _styleOverride;

  String? _lastRouteKey;
  RoadRouteResult? _roadRoute;
  String? _lastCameraSignature;
  LatLng? _destinationCenter;

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  MapTileStyle _effectiveStyle(bool isDark) {
    return _styleOverride ??
        (isDark ? MapTileStyle.dark : MapTileStyle.voyager);
  }

  Future<void> _openKeyDialog() async {
    final saved = await showGeoapifyKeyDialog(context, ref);
    if (saved && mounted) setState(() => _lastRouteKey = null);
  }

  void _syncMapEffects(
    List<TripPlaceModel> mapPlaces,
    TripWithDetails trip,
    String? geoapifyKey,
  ) {
    final geoStops = mapPlaces.where((p) => p.hasExactCoordinates).toList();
    final routeKey = geoStops
        .map(
          (p) =>
              '${p.id}:${p.latitude.toStringAsFixed(4)},${p.longitude.toStringAsFixed(4)}',
        )
        .join('|');

    if (routeKey != _lastRouteKey) {
      _lastRouteKey = routeKey;
      if (geoStops.length >= 2) {
        final waypoints =
            geoStops.map((p) => LatLng(p.latitude, p.longitude)).toList();
        PlaceLookupService.fetchRoadRoute(waypoints, apiKey: geoapifyKey)
            .then((res) {
          if (mounted && _lastRouteKey == routeKey) {
            setState(() => _roadRoute = res);
          }
        });
      } else if (_roadRoute != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _roadRoute = null);
        });
      }
    }

    final cityHint = PlacesUiHelpers.effectiveCityHint(trip);
    if (geoStops.isEmpty && _destinationCenter == null && cityHint != null) {
      PlaceLookupService.geocodeBestMatch(cityHint, apiKey: geoapifyKey)
          .then((candidate) {
        if (candidate != null && mounted && _destinationCenter == null) {
          final center = LatLng(candidate.latitude, candidate.longitude);
          setState(() => _destinationCenter = center);
          if (_mapReady) _mapController.move(center, 11.5);
        }
      });
    }

    // Re-fit camera when stop coordinate set, positions, or active filter changes,
    // never fighting manual zoom/pan or visited toggles.
    final cameraSig =
        '${geoStops.map((p) => '${p.id}:${p.latitude.toStringAsFixed(4)},${p.longitude.toStringAsFixed(4)}').join(",")}::${_selectedDay ?? "all"}::$_filter';
    if (_mapReady &&
        cameraSig != _lastCameraSignature &&
        geoStops.isNotEmpty) {
      _lastCameraSignature = cameraSig;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _mapReady) {
          PlacesUiFlowHelper.fitStopsOnCamera(
            mapController: _mapController,
            mapReady: _mapReady,
            geoStops: geoStops,
          );
        }
      });
    }
  }

  void _selectAndFocusPlace(TripPlaceModel place) {
    setState(() => _selectedPlaceId = place.id);
    if (_mapReady && place.hasExactCoordinates) {
      _mapController.move(
        LatLng(place.latitude, place.longitude),
        max(_mapController.camera.zoom, 13.5),
      );
    }
  }

  Future<void> _openPlaceDialogAndSave(
    TripWithDetails trip,
    List<TripPlaceModel> allPlaces, {
    LatLng? droppedPoint,
  }) async {
    if (droppedPoint != null) setState(() => _dropPinMode = false);

    final added = await PlacesUiFlowHelper.addPlaceFromDialog(
      context,
      ref,
      trip: trip,
      allPlaces: allPlaces,
      selectedDay: _selectedDay,
      filter: _filter,
      destinationCenter: _destinationCenter,
      droppedPoint: droppedPoint,
    );
    if (added != null && mounted) {
      setState(() {
        _selectedPlaceId = added.id;
        if (_selectedDay != null && _selectedDay != added.input.dayNumber) {
          _selectedDay = null;
        }
        if ((_filter == 'visited' && !added.input.visited) ||
            (_filter == 'planned' && added.input.visited)) {
          _filter = 'all';
        }
        _lastCameraSignature = null;
        _lastRouteKey = null;
      });
    }
  }

  Future<void> _locateSingleStop(
    TripPlaceModel place,
    TripWithDetails trip,
    List<TripPlaceModel> allPlaces,
  ) async {
    final ok = await PlacesUiFlowHelper.locateSingleStop(
      context,
      ref,
      place: place,
      trip: trip,
      allPlaces: allPlaces,
      destinationCenter: _destinationCenter,
    );
    if (ok && mounted) {
      setState(() {
        _selectedPlaceId = place.id;
        _lastCameraSignature = null;
        _lastRouteKey = null;
      });
    }
  }

  Future<void> _locateMissingStops(
    TripWithDetails trip,
    List<TripPlaceModel> allPlaces,
  ) async {
    final unpinned = allPlaces.where((p) => !p.hasExactCoordinates).toList();
    if (unpinned.isEmpty) return;
    setState(() => _locatingMissing = true);
    await PlacesUiFlowHelper.runBatchLocate(
      context,
      ref,
      trip: trip,
      allPlaces: allPlaces,
      unpinned: unpinned,
      destinationCenter: _destinationCenter,
      onLocatedSuccess: () => setState(() {
        _lastCameraSignature = null;
        _lastRouteKey = null;
      }),
    );
    if (mounted) setState(() => _locatingMissing = false);
  }

  Future<void> _importFromItinerary(
    TripWithDetails trip,
    List<TripPlaceModel> existingPlaces,
  ) async {
    setState(() => _importingItinerary = true);
    await PlacesUiFlowHelper.runImportItinerary(
      context,
      ref,
      trip: trip,
      existingPlaces: existingPlaces,
      destinationCenter: _destinationCenter,
    );
    if (mounted) setState(() => _importingItinerary = false);
  }

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    final placesAsync = ref.watch(tripPlacesProvider(widget.tripId));
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mapStyle = _effectiveStyle(isDark);
    final geoapifyKey = ref.watch(geoapifyApiKeyProvider);

    return tripAsync.when(
      loading: () => Scaffold(
        appBar: widget.embedded ? null : AppBar(title: const Text('Places')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: widget.embedded
            ? null
            : AppBar(title: const Text('Places & Route')),
        body: Center(child: Text('Error: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return Scaffold(
            appBar:
                widget.embedded ? null : AppBar(title: const Text('Places')),
            body: const Center(child: Text('Trip not found')),
          );
        }
        final allPlaces = placesAsync.value ?? const <TripPlaceModel>[];
        final availableDays = allPlaces.map((p) => p.dayNumber).toSet().toList()
          ..sort();
        final visiblePlaces = allPlaces.where((p) {
          if (_selectedDay != null && p.dayNumber != _selectedDay) return false;
          if (_filter == 'visited') return p.visited;
          if (_filter == 'planned') return !p.visited;
          return true;
        }).toList();
        final mapPlaces = visiblePlaces.isNotEmpty ? visiblePlaces : allPlaces;
        final geoStops = mapPlaces.where((p) => p.hasExactCoordinates).toList();

        _syncMapEffects(mapPlaces, trip, geoapifyKey);

        final selectedPlace = mapPlaces.isNotEmpty
            ? mapPlaces.cast<TripPlaceModel?>().firstWhere(
                  (p) => p?.id == _selectedPlaceId,
                  orElse: () => mapPlaces.first,
                )
            : null;

        return Scaffold(
          appBar: widget.embedded
              ? null
              : PlacesScreenAppBar(
                  tripName: trip.name,
                  mapStyle: mapStyle,
                  importingItinerary: _importingItinerary,
                  onOpenKeyDialog: _openKeyDialog,
                  onSelectStyle: (chosen) =>
                      setState(() => _styleOverride = chosen),
                  onImportItinerary: () => _importFromItinerary(trip, allPlaces),
                ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('add_place_pin_fab'),
            onPressed: () => _openPlaceDialogAndSave(trip, allPlaces),
            icon: const Icon(Icons.add_location_alt_rounded),
            label: const Text('Add stop'),
          ),
          body: ResponsiveCenter(
            child: allPlaces.isEmpty
                ? PlacesEmptyState(
                    geoapifyKey: geoapifyKey,
                    importingItinerary: _importingItinerary,
                    onOpenKeyDialog: _openKeyDialog,
                    onAddFirstStop: () =>
                        _openPlaceDialogAndSave(trip, allPlaces),
                    onImportItinerary: () =>
                        _importFromItinerary(trip, allPlaces),
                  )
                : PlacesPopulatedView(
                    mapController: _mapController,
                    mapReady: _mapReady,
                    mapExpanded: _mapExpanded,
                    dropPinMode: _dropPinMode,
                    locatingMissing: _locatingMissing,
                    mapStyle: mapStyle,
                    geoapifyKey: geoapifyKey,
                    filter: _filter,
                    selectedDay: _selectedDay,
                    availableDays: availableDays,
                    allPlaces: allPlaces,
                    visiblePlaces: visiblePlaces,
                    mapPlaces: mapPlaces,
                    geoStops: geoStops,
                    selectedPlace: selectedPlace,
                    roadRoute: _roadRoute,
                    destinationCenter: _destinationCenter,
                    onMapReady: () {
                      _mapReady = true;
                      PlacesUiFlowHelper.fitStopsOnCamera(
                        mapController: _mapController,
                        mapReady: _mapReady,
                        geoStops: geoStops,
                      );
                    },
                    onMapDropPin: (latLng) => _openPlaceDialogAndSave(
                      trip,
                      allPlaces,
                      droppedPoint: latLng,
                    ),
                    onSelectPlace: _selectAndFocusPlace,
                    onToggleExpand: () =>
                        setState(() => _mapExpanded = !_mapExpanded),
                    onToggleDropPin: () =>
                        setState(() => _dropPinMode = !_dropPinMode),
                    onLocateMissing: () =>
                        _locateMissingStops(trip, allPlaces),
                    onOpenRouteInMaps: (fromGps) =>
                        PlacesUiFlowHelper.openRouteInMaps(
                      context,
                      ref,
                      places: mapPlaces,
                      trip: trip,
                      destinationCenter: _destinationCenter,
                      startFromCurrentLocation: fromGps,
                      onCoordinatesPinned: () {
                        if (mounted) {
                          _lastCameraSignature = null;
                          _lastRouteKey = null;
                        }
                      },
                    ),
                    onNavigateToStop: (p) =>
                        PlacesUiFlowHelper.navigateToStop(
                      context,
                      ref,
                      place: p,
                      trip: trip,
                    ),
                    onOpenKeyDialog: _openKeyDialog,
                    onSelectAll: () => setState(() {
                      _filter = 'all';
                      _selectedDay = null;
                    }),
                    onSelectFilter: (f) => setState(() => _filter = f),
                    onSelectDay: (d) => setState(() => _selectedDay = d),
                    onToggleVisited: (p, v) => ref
                        .read(tripPlaceRepositoryProvider)
                        .toggleVisited(p.id, v),
                    onLocateSingle: (p) =>
                        _locateSingleStop(p, trip, allPlaces),
                    onCopyCoords: (p) =>
                        PlacesUiFlowHelper.copyCoords(context, p),
                    onDeletePlace: (p) => ref
                        .read(tripPlaceRepositoryProvider)
                        .deletePlace(p.id),
                  ),
          ),
        );
      },
    );
  }
}
