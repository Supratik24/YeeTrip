import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/categories.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/trip_place_model.dart';
import '../../services/cached_tile_provider.dart';
import '../../services/map_api_config.dart';
import '../../services/place_lookup_service.dart';

/// Interactive street-map & timeline planner for trip destinations ("Places & Route").
class TripPlacesScreen extends ConsumerStatefulWidget {
  final String tripId;

  const TripPlacesScreen({
    super.key,
    required this.tripId,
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

  String? _effectiveCityHint(TripWithDetails trip) {
    final dest = PlaceLookupService.sanitizeCityHint(trip.destination);
    if (dest != null) return dest;
    return PlaceLookupService.sanitizeCityHint(trip.name);
  }

  (double lat, double lng)? _centroidBias(List<TripPlaceModel> allPlaces) {
    final geo = allPlaces.where((p) => p.hasExactCoordinates).toList();
    if (geo.isNotEmpty) {
      double latSum = 0;
      double lngSum = 0;
      for (final p in geo) {
        latSum += p.latitude;
        lngSum += p.longitude;
      }
      return (latSum / geo.length, lngSum / geo.length);
    }
    if (_destinationCenter != null) {
      return (_destinationCenter!.latitude, _destinationCenter!.longitude);
    }
    return null;
  }

  /// Avoids hiding overlapping stops underneath each other when multiple
  /// points resolve near identical coordinates.
  List<LatLng> _computeMarkerPoints(List<TripPlaceModel> geoStops) {
    final out = <LatLng>[];
    const minSepDeg = 0.00025; // ~28 meters
    for (var i = 0; i < geoStops.length; i++) {
      final p = geoStops[i];
      var lat = p.latitude;
      var lng = p.longitude;
      var collisionCount = 0;
      for (final placed in out) {
        if ((placed.latitude - lat).abs() < minSepDeg &&
            (placed.longitude - lng).abs() < minSepDeg) {
          collisionCount++;
        }
      }
      if (collisionCount > 0) {
        final angle = collisionCount * (pi / 3.0);
        final radius = 0.00028 * (1 + (collisionCount ~/ 6));
        lat += radius * sin(angle);
        lng += radius * cos(angle);
      }
      out.add(LatLng(lat, lng));
    }
    return out;
  }

  Future<bool> _launchMapUri(Uri uri) async {
    try {
      final ext = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (ext) return true;
      return await launchUrl(uri, mode: LaunchMode.platformDefault);
    } catch (_) {
      return false;
    }
  }

  Future<void> _navigateToStop(
    TripPlaceModel place,
    TripWithDetails trip,
  ) async {
    final hint = _effectiveCityHint(trip);
    var target = place;
    if (!target.hasExactCoordinates) {
      final match = await PlaceLookupService.geocodeBestMatch(
        target.name,
        areaHint: target.addressNote,
        destinationHint: hint,
        apiKey: ref.read(geoapifyApiKeyProvider),
      ).timeout(const Duration(seconds: 6), onTimeout: () => null);
      if (match != null) {
        await ref.read(tripPlaceRepositoryProvider).updatePlaceCoordinates(
              placeId: target.id,
              latitude: match.latitude,
              longitude: match.longitude,
            );
        target = target.copyWith(
          latitude: match.latitude,
          longitude: match.longitude,
        );
      }
    }

    final ok = await _launchMapUri(
      target.buildNavigationUri(destinationHint: hint),
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start navigation for ${place.name}')),
      );
    }
  }

  Future<void> _openRouteInMaps(
    List<TripPlaceModel> places,
    TripWithDetails trip, {
    bool startFromCurrentLocation = false,
  }) async {
    final hint = _effectiveCityHint(trip);
    final key = ref.read(geoapifyApiKeyProvider);
    var bias = _centroidBias(places);
    final repo = ref.read(tripPlaceRepositoryProvider);

    // Ensure unpinned stops get resolved to exact lat/lng first so Android
    // Google Maps never drops multi-stop waypoints on unresolved names.
    final resolvedStops = <TripPlaceModel>[];
    var pinnedNow = 0;
    for (final stop in places) {
      if (stop.hasExactCoordinates) {
        resolvedStops.add(stop);
        bias = (stop.latitude, stop.longitude);
        continue;
      }
      final match = await PlaceLookupService.geocodeBestMatch(
        stop.name,
        areaHint: stop.addressNote,
        destinationHint: hint,
        biasLat: bias?.$1,
        biasLon: bias?.$2,
        apiKey: key,
      ).timeout(const Duration(seconds: 5), onTimeout: () => null);
      if (match != null) {
        await repo.updatePlaceCoordinates(
          placeId: stop.id,
          latitude: match.latitude,
          longitude: match.longitude,
        );
        resolvedStops.add(
          stop.copyWith(latitude: match.latitude, longitude: match.longitude),
        );
        bias = (match.latitude, match.longitude);
        pinnedNow++;
      } else {
        resolvedStops.add(stop);
      }
    }
    if (pinnedNow > 0 && mounted) {
      _lastCameraSignature = null;
      _lastRouteKey = null;
    }

    final uri = TripPlaceModel.buildRouteUri(
      resolvedStops,
      destinationHint: hint,
      startFromCurrentLocation: startFromCurrentLocation,
    );
    if (uri == null) return;
    final ok = await _launchMapUri(uri);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not launch Google Maps route')),
      );
    }
  }

  Future<void> _showGeoapifyKeyDialog() async {
    final controller = TextEditingController(
      text: ref.read(geoapifyApiKeyProvider) ?? '',
    );
    final action = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Geoapify Map API Key'),
        content: TextField(
          key: const Key('geoapify_api_key_field'),
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Geoapify API Key',
            hintText: 'Paste key or leave blank for free fallback',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (action != null && mounted) {
      await ref.read(geoapifyApiKeyProvider.notifier).setKey(action);
      setState(() {
        _lastRouteKey = null;
      });
    }
  }

  Future<void> _copyCoords(TripPlaceModel place) async {
    await Clipboard.setData(ClipboardData(text: place.formattedCoordinates));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Copied coordinates: ${place.formattedCoordinates}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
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

    final cityHint = _effectiveCityHint(trip);
    if (geoStops.isEmpty && _destinationCenter == null && cityHint != null) {
      PlaceLookupService.geocodeBestMatch(cityHint, apiKey: geoapifyKey)
          .then((candidate) {
        if (candidate != null && mounted && _destinationCenter == null) {
          final center = LatLng(candidate.latitude, candidate.longitude);
          setState(() => _destinationCenter = center);
          if (_mapReady) {
            _mapController.move(center, 11.5);
          }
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
          _fitStopsOnCamera(geoStops);
        }
      });
    }
  }

  void _fitStopsOnCamera(List<TripPlaceModel> geoStops) {
    if (!_mapReady || geoStops.isEmpty) return;
    if (geoStops.length == 1) {
      _mapController.move(
        LatLng(geoStops.first.latitude, geoStops.first.longitude),
        13.5,
      );
      return;
    }
    final bounds = LatLngBounds.fromPoints(
      geoStops.map((p) => LatLng(p.latitude, p.longitude)).toList(),
    );
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.fromLTRB(48, 72, 48, 76),
        maxZoom: 14.5,
      ),
    );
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

  Future<void> _onMapPinDropped(
    TripWithDetails trip,
    LatLng point,
    List<TripPlaceModel> allPlaces,
  ) async {
    setState(() => _dropPinMode = false);

    final result = await showDialog<_NewPlaceInput>(
      context: context,
      builder: (_) => _AddPlaceDialog(
        daysCount: max(1, trip.days),
        defaultArea: _effectiveCityHint(trip),
        initialDay: _selectedDay ?? 1,
        initialVisited: _filter != 'planned',
        initialLatLng: point,
        biasLatLng: _centroidBias(allPlaces),
        apiKey: ref.read(geoapifyApiKeyProvider),
      ),
    );
    if (result == null) return;

    final id = await ref.read(tripPlaceRepositoryProvider).addPlace(
          tripId: trip.id,
          name: result.name,
          latitude: result.latitude,
          longitude: result.longitude,
          category: result.category,
          dayNumber: result.dayNumber,
          addressNote: result.note,
          visited: result.visited,
        );
    if (mounted) {
      setState(() {
        _selectedPlaceId = id;
        if (_selectedDay != null && _selectedDay != result.dayNumber) {
          _selectedDay = null;
        }
        if ((_filter == 'visited' && !result.visited) ||
            (_filter == 'planned' && result.visited)) {
          _filter = 'all';
        }
        _lastCameraSignature = null;
        _lastRouteKey = null;
      });
    }
  }

  Future<void> _showAddPlaceDialog(
    TripWithDetails trip,
    List<TripPlaceModel> allPlaces,
  ) async {
    final result = await showDialog<_NewPlaceInput>(
      context: context,
      builder: (_) => _AddPlaceDialog(
        daysCount: max(1, trip.days),
        defaultArea: _effectiveCityHint(trip),
        initialDay: _selectedDay ?? 1,
        initialVisited: _filter != 'planned',
        biasLatLng: _centroidBias(allPlaces),
        apiKey: ref.read(geoapifyApiKeyProvider),
      ),
    );
    if (result == null) return;

    final id = await ref.read(tripPlaceRepositoryProvider).addPlace(
          tripId: trip.id,
          name: result.name,
          latitude: result.latitude,
          longitude: result.longitude,
          category: result.category,
          dayNumber: result.dayNumber,
          addressNote: result.note,
          visited: result.visited,
        );
    if (mounted) {
      setState(() {
        _selectedPlaceId = id;
        if (_selectedDay != null && _selectedDay != result.dayNumber) {
          _selectedDay = null;
        }
        if ((_filter == 'visited' && !result.visited) ||
            (_filter == 'planned' && result.visited)) {
          _filter = 'all';
        }
        _lastCameraSignature = null;
        _lastRouteKey = null;
      });
      if (result.latitude == 0.0 && result.longitude == 0.0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Added "${result.name}". Tap "Pin now" or "Locate" to place it on the map.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _locateSingleStop(
    TripPlaceModel place,
    TripWithDetails trip,
    List<TripPlaceModel> allPlaces,
  ) async {
    final hint = _effectiveCityHint(trip);
    final bias = _centroidBias(allPlaces);
    final match = await PlaceLookupService.geocodeBestMatch(
      place.name,
      areaHint: place.addressNote,
      destinationHint: hint,
      biasLat: bias?.$1,
      biasLon: bias?.$2,
      apiKey: ref.read(geoapifyApiKeyProvider),
    ).timeout(const Duration(seconds: 8), onTimeout: () => null);

    if (match != null) {
      await ref.read(tripPlaceRepositoryProvider).updatePlaceCoordinates(
            placeId: place.id,
            latitude: match.latitude,
            longitude: match.longitude,
            addressNote:
                (place.addressNote == null || place.addressNote!.trim().isEmpty)
                    ? match.areaSummary
                    : null,
          );
      if (mounted) {
        setState(() {
          _selectedPlaceId = place.id;
          _lastCameraSignature = null;
          _lastRouteKey = null;
        });
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not find "${place.name}". Long-press anywhere on the map to drop its pin manually.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _locateMissingStops(
    TripWithDetails trip,
    List<TripPlaceModel> allPlaces,
  ) async {
    final unpinned = allPlaces.where((p) => !p.hasExactCoordinates).toList();
    if (unpinned.isEmpty) return;

    setState(() => _locatingMissing = true);
    final hint = _effectiveCityHint(trip);
    final key = ref.read(geoapifyApiKeyProvider);
    var bias = _centroidBias(allPlaces);
    int resolved = 0;

    try {
      final repo = ref.read(tripPlaceRepositoryProvider);
      for (final place in unpinned) {
        final match = await PlaceLookupService.geocodeBestMatch(
          place.name,
          areaHint: place.addressNote,
          destinationHint: hint,
          biasLat: bias?.$1,
          biasLon: bias?.$2,
          apiKey: key,
        ).timeout(const Duration(seconds: 8), onTimeout: () => null);
        if (match != null) {
          await repo.updatePlaceCoordinates(
            placeId: place.id,
            latitude: match.latitude,
            longitude: match.longitude,
            addressNote: (place.addressNote == null ||
                    place.addressNote!.trim().isEmpty)
                ? match.areaSummary
                : null,
          );
          bias = (match.latitude, match.longitude);
          resolved++;
        }
      }

      if (mounted) {
        setState(() {
          _lastCameraSignature = null;
          _lastRouteKey = null;
        });
        final remaining = unpinned.length - resolved;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              resolved > 0
                  ? (remaining > 0
                      ? 'Pinned $resolved stop(s)! Long-press map for the remaining $remaining.'
                      : 'Pinned all $resolved stop(s) onto the map!')
                  : 'Could not auto-locate stops. Check internet or long-press the map to drop pins.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Location lookup timed out (check connection).'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _locatingMissing = false);
    }
  }

  Future<void> _importFromItinerary(
    TripWithDetails trip,
    List<TripPlaceModel> existingPlaces,
  ) async {
    setState(() => _importingItinerary = true);
    try {
      final items =
          await ref.read(itineraryRepositoryProvider).getItinerary(trip.id);
      final existingNames =
          existingPlaces.map((p) => p.name.trim().toLowerCase()).toSet();
      final placeRepo = ref.read(tripPlaceRepositoryProvider);
      final hint = _effectiveCityHint(trip);
      var bias = _centroidBias(existingPlaces);

      int added = 0;
      for (final item in items) {
        final rawLoc = item.location?.trim();
        final placeName =
            (rawLoc != null && rawLoc.isNotEmpty) ? rawLoc : item.title.trim();
        if (placeName.isEmpty ||
            existingNames.contains(placeName.toLowerCase())) {
          continue;
        }
        existingNames.add(placeName.toLowerCase());

        double lat = 0.0;
        double lng = 0.0;
        try {
          final match = await PlaceLookupService.geocodeBestMatch(
            placeName,
            destinationHint: hint,
            biasLat: bias?.$1,
            biasLon: bias?.$2,
            apiKey: ref.read(geoapifyApiKeyProvider),
          ).timeout(const Duration(seconds: 7));
          if (match != null) {
            lat = match.latitude;
            lng = match.longitude;
            bias = (lat, lng);
          }
        } catch (_) {}

        final mappedCat = _mapTripCategoryToPin(item.category);
        await placeRepo.addPlace(
          tripId: trip.id,
          name: placeName,
          latitude: lat,
          longitude: lng,
          category: mappedCat,
          dayNumber: item.dayNumber,
          addressNote: rawLoc != null && rawLoc.isNotEmpty
              ? item.title.trim()
              : trip.destination,
          visited: item.isCompleted,
        );
        added++;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              added > 0
                  ? 'Imported $added stop(s) from your Itinerary!'
                  : 'All itinerary locations are already in Places.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import itinerary: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _importingItinerary = false);
    }
  }

  String _mapTripCategoryToPin(String category) {
    if (category == TripCategory.food.key) return PlacePinCategory.food.key;
    if (category == TripCategory.stay.key) return PlacePinCategory.stay.key;
    if (category == TripCategory.shopping.key) {
      return PlacePinCategory.market.key;
    }
    return PlacePinCategory.spot.key;
  }

  static IconData _iconForCategory(String category) {
    switch (PlacePinCategory.fromKey(category)) {
      case PlacePinCategory.food:
        return Icons.restaurant_rounded;
      case PlacePinCategory.stay:
        return Icons.hotel_rounded;
      case PlacePinCategory.viewpoint:
        return Icons.landscape_rounded;
      case PlacePinCategory.beach:
        return Icons.beach_access_rounded;
      case PlacePinCategory.market:
        return Icons.shopping_bag_rounded;
      case PlacePinCategory.spot:
        return Icons.place_rounded;
    }
  }

  static Color _colorForCategory(String category, ColorScheme scheme) {
    switch (PlacePinCategory.fromKey(category)) {
      case PlacePinCategory.food:
        return const Color(0xFFEA580C);
      case PlacePinCategory.stay:
        return const Color(0xFF7C3AED);
      case PlacePinCategory.viewpoint:
        return const Color(0xFF0D9488);
      case PlacePinCategory.beach:
        return const Color(0xFF0284C7);
      case PlacePinCategory.market:
        return const Color(0xFFDB2777);
      case PlacePinCategory.spot:
        return scheme.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    final placesAsync = ref.watch(tripPlacesProvider(widget.tripId));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final mapStyle = _effectiveStyle(isDark);
    final geoapifyKey = ref.watch(geoapifyApiKeyProvider);
    final screenH = MediaQuery.sizeOf(context).height;

    return tripAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Places & Route')),
        body: Center(child: Text('Error: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return const Scaffold(body: Center(child: Text('Trip not found')));
        }
        final allPlaces = placesAsync.value ?? const <TripPlaceModel>[];

        final availableDays = allPlaces.map((p) => p.dayNumber).toSet().toList()
          ..sort();

        final visiblePlaces = allPlaces.where((p) {
          if (_selectedDay != null && p.dayNumber != _selectedDay) {
            return false;
          }
          if (_filter == 'visited') return p.visited;
          if (_filter == 'planned') return !p.visited;
          return true;
        }).toList();

        final mapPlaces = visiblePlaces.isNotEmpty ? visiblePlaces : allPlaces;
        final geoStops = mapPlaces.where((p) => p.hasExactCoordinates).toList();
        final markerPoints = _computeMarkerPoints(geoStops);
        final unpinnedCount =
            allPlaces.where((p) => !p.hasExactCoordinates).length;

        _syncMapEffects(mapPlaces, trip, geoapifyKey);

        final selectedPlace = mapPlaces.isNotEmpty
            ? mapPlaces.cast<TripPlaceModel?>().firstWhere(
                  (p) => p?.id == _selectedPlaceId,
                  orElse: () => mapPlaces.first,
                )
            : null;

        final visitedCount = allPlaces.where((p) => p.visited).length;

        final LatLng fallbackCenter = geoStops.isNotEmpty
            ? LatLng(geoStops.first.latitude, geoStops.first.longitude)
            : (_destinationCenter ?? const LatLng(20.5937, 78.9629));
        final double fallbackZoom = geoStops.isNotEmpty
            ? 13.0
            : (_destinationCenter != null ? 11.5 : 4.6);

        final List<LatLng> routePolylinePoints = _roadRoute != null
            ? _roadRoute!.points
            : geoStops.map((p) => LatLng(p.latitude, p.longitude)).toList();

        final double mapHeight = _mapExpanded
            ? min(400.0, screenH * 0.50)
            : min(245.0, screenH * 0.34);

        return Scaffold(
          appBar: AppBar(
            title: Text('${trip.name} • Map & Stops'),
            actions: [
              PopupMenuButton<String>(
                key: const Key('map_style_menu_btn'),
                tooltip: 'Map style & API',
                icon: const Icon(Icons.layers_outlined),
                onSelected: (value) {
                  if (value == 'api_key') {
                    _showGeoapifyKeyDialog();
                    return;
                  }
                  final chosen = MapTileStyle.values.firstWhere(
                    (s) => s.name == value,
                    orElse: () => mapStyle,
                  );
                  setState(() => _styleOverride = chosen);
                },
                itemBuilder: (_) => [
                  ...MapTileStyle.values.map(
                    (s) => PopupMenuItem<String>(
                      value: s.name,
                      child: Row(
                        children: [
                          Icon(
                            s == mapStyle
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            size: 18,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(s.label),
                        ],
                      ),
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem<String>(
                    value: 'api_key',
                    child: Row(
                      children: [
                        Icon(Icons.key_rounded, size: 18),
                        SizedBox(width: 8),
                        Text('Geoapify API Key'),
                      ],
                    ),
                  ),
                ],
              ),
              IconButton(
                key: const Key('import_itinerary_places_btn'),
                tooltip: 'Sync from Itinerary',
                icon: _importingItinerary
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.playlist_add_check_rounded),
                onPressed: _importingItinerary
                    ? null
                    : () => _importFromItinerary(trip, allPlaces),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('add_place_pin_fab'),
            onPressed: () => _showAddPlaceDialog(trip, allPlaces),
            icon: const Icon(Icons.add_location_alt_rounded),
            label: const Text('Add stop'),
          ),
          body: ResponsiveCenter(
            child: allPlaces.isEmpty
                ? Center(
                    child: Padding(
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
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: () =>
                                _showAddPlaceDialog(trip, allPlaces),
                            icon: const Icon(Icons.add_location_alt_rounded),
                            label: const Text('Add first stop'),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: _importingItinerary
                                ? null
                                : () => _importFromItinerary(trip, allPlaces),
                            icon: const Icon(Icons.event_note_rounded),
                            label: const Text('Import from Itinerary'),
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    children: [
                      // Fixed Top Interactive Street Map (zero ListView scroll conflict!)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Card(
                          key: const Key('offline_places_map_preview'),
                          margin: EdgeInsets.zero,
                          clipBehavior: Clip.antiAlias,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                            side: BorderSide(
                              color: colorScheme.outlineVariant
                                  .withValues(alpha: 0.75),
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
                                      mapController: _mapController,
                                      options: MapOptions(
                                        backgroundColor:
                                            (isDark ||
                                                    mapStyle ==
                                                        MapTileStyle.dark)
                                                ? const Color(0xFF11141C)
                                                : const Color(0xFFEAF2EE),
                                        initialCenter: fallbackCenter,
                                        initialZoom: fallbackZoom,
                                        initialCameraFit: geoStops.length >= 2
                                            ? CameraFit.bounds(
                                                bounds: LatLngBounds.fromPoints(
                                                  geoStops
                                                      .map(
                                                        (p) => LatLng(
                                                          p.latitude,
                                                          p.longitude,
                                                        ),
                                                      )
                                                      .toList(),
                                                ),
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                  44,
                                                  64,
                                                  44,
                                                  68,
                                                ),
                                                maxZoom: 14.5,
                                              )
                                            : null,
                                        interactionOptions:
                                            const InteractionOptions(
                                          flags: InteractiveFlag.all &
                                              ~InteractiveFlag.rotate,
                                        ),
                                        onMapReady: () {
                                          _mapReady = true;
                                          if (geoStops.isNotEmpty) {
                                            _fitStopsOnCamera(geoStops);
                                          }
                                        },
                                        onTap: (_, latLng) {
                                          if (_dropPinMode) {
                                            _onMapPinDropped(
                                              trip,
                                              latLng,
                                              allPlaces,
                                            );
                                          }
                                        },
                                        onLongPress: (_, latLng) =>
                                            _onMapPinDropped(
                                          trip,
                                          latLng,
                                          allPlaces,
                                        ),
                                      ),
                                      children: [
                                        TileLayer(
                                          key: ValueKey(
                                            'tile_${mapStyle.name}_${geoapifyKey ?? "free"}',
                                          ),
                                          urlTemplate: mapStyle
                                              .primaryUrlTemplate(geoapifyKey),
                                          fallbackUrl: mapStyle
                                              .fallbackUrlTemplate(geoapifyKey),
                                          subdomains: mapStyle
                                              .subdomainsFor(geoapifyKey),
                                          retinaMode: mapStyle
                                                  .isRetinaCapable(geoapifyKey) &&
                                              MediaQuery.devicePixelRatioOf(
                                                    context,
                                                  ) >
                                                  1.2,
                                          evictErrorTileStrategy:
                                              EvictErrorTileStrategy
                                                  .notVisibleRespectMargin,
                                          userAgentPackageName:
                                              'com.yeetrip.yeetrip',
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
                                                strokeWidth: _roadRoute != null
                                                    ? 5.0
                                                    : 3.2,
                                                color: colorScheme.primary,
                                                borderStrokeWidth: 2.0,
                                                borderColor: Colors.white
                                                    .withValues(alpha: 0.9),
                                                pattern: _roadRoute != null
                                                    ? const StrokePattern
                                                        .solid()
                                                    : const StrokePattern
                                                        .dotted(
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
                                              final orderNum =
                                                  mapPlaces.indexOf(p) + 1;
                                              final isSelected =
                                                  p.id == selectedPlace?.id;
                                              final pinColor = p.visited
                                                  ? const Color(0xFF059669)
                                                  : const Color(0xFFD97706);

                                              return Marker(
                                                point: markerPoints[idx],
                                                width: isSelected ? 42 : 36,
                                                height: isSelected ? 50 : 42,
                                                alignment: Alignment.topCenter,
                                                child: GestureDetector(
                                                  onTap: () =>
                                                      _selectAndFocusPlace(p),
                                                  child: _StreetMapPinMarker(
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

                                    // Top-Left Route HUD
                                    Positioned(
                                      top: 10,
                                      left: 10,
                                      right: 52,
                                      child: Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          _MapHudPill(
                                            isDark: isDark,
                                            icon: Icons.route_rounded,
                                            iconColor: colorScheme.primary,
                                            label: _roadRoute != null
                                                ? '${_roadRoute!.totalDistanceKm.toStringAsFixed(1)} km • ${_roadRoute!.durationMinutes} min'
                                                : '${geoStops.length}/${mapPlaces.length} pinned',
                                          ),
                                          _MapHudPill(
                                            isDark: isDark,
                                            icon: Icons.check_circle_rounded,
                                            iconColor: const Color(0xFF059669),
                                            label:
                                                '$visitedCount/${allPlaces.length} visited',
                                          ),
                                        ],
                                      ),
                                    ),

                                    // Top-Right Floating Map Controls
                                    Positioned(
                                      top: 10,
                                      right: 10,
                                      child: Column(
                                        children: [
                                          _MapRoundIconBtn(
                                            isDark: isDark,
                                            tooltip: 'Fit all stops',
                                            icon: Icons.center_focus_strong,
                                            onTap: () =>
                                                _fitStopsOnCamera(geoStops),
                                          ),
                                          const SizedBox(height: 6),
                                          _MapRoundIconBtn(
                                            isDark: isDark,
                                            tooltip: _mapExpanded
                                                ? 'Compact map'
                                                : 'Expand map',
                                            icon: _mapExpanded
                                                ? Icons.fullscreen_exit
                                                : Icons.fullscreen,
                                            onTap: () => setState(
                                              () =>
                                                  _mapExpanded = !_mapExpanded,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          _MapRoundIconBtn(
                                            key: const Key(
                                              'map_drop_pin_mode_btn',
                                            ),
                                            isDark: isDark,
                                            highlighted: _dropPinMode,
                                            tooltip: 'Tap map to drop pin',
                                            icon:
                                                Icons.add_location_alt_outlined,
                                            onTap: () => setState(
                                              () =>
                                                  _dropPinMode = !_dropPinMode,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),

                                    if (_dropPinMode)
                                      Positioned(
                                        top: 52,
                                        left: 12,
                                        right: 54,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colorScheme.primary,
                                            borderRadius:
                                                BorderRadius.circular(12),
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

                                    // Bottom Map Action Bar
                                    Positioned(
                                      left: 10,
                                      right: 10,
                                      bottom: 8,
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Flexible(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (unpinnedCount > 0)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                      bottom: 4,
                                                    ),
                                                    child: FilledButton.icon(
                                                      key: const Key(
                                                        'locate_missing_places_btn',
                                                      ),
                                                      style: FilledButton
                                                          .styleFrom(
                                                        visualDensity:
                                                            VisualDensity
                                                                .compact,
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 10,
                                                          vertical: 4,
                                                        ),
                                                      ),
                                                      onPressed: _locatingMissing
                                                          ? null
                                                          : () =>
                                                              _locateMissingStops(
                                                                trip,
                                                                allPlaces,
                                                              ),
                                                      icon: _locatingMissing
                                                          ? const SizedBox(
                                                              width: 14,
                                                              height: 14,
                                                              child:
                                                                  CircularProgressIndicator(
                                                                strokeWidth: 2,
                                                                color: Colors
                                                                    .white,
                                                              ),
                                                            )
                                                          : const Icon(
                                                              Icons
                                                                  .location_searching,
                                                              size: 14,
                                                            ),
                                                      label: Text(
                                                        'Locate $unpinnedCount stop(s)',
                                                        style: const TextStyle(
                                                          fontSize: 11,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: (isDark
                                                            ? Colors.black
                                                            : Colors.white)
                                                        .withValues(
                                                      alpha: 0.75,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      6,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    '${geoapifyKey != null ? "© Geoapify • OSM" : "© OpenStreetMap"} (${mapStyle.label}) • Long-press to pin',
                                                    style: const TextStyle(
                                                      fontSize: 9,
                                                    ),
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
                                                key: const Key(
                                                  'open_full_route_maps_btn',
                                                ),
                                                style: FilledButton.styleFrom(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 6,
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  backgroundColor: isDark
                                                      ? colorScheme
                                                          .primaryContainer
                                                      : Colors.white.withValues(
                                                          alpha: 0.94,
                                                        ),
                                                ),
                                                onPressed: () =>
                                                    _openRouteInMaps(
                                                  mapPlaces,
                                                  trip,
                                                  startFromCurrentLocation:
                                                      false,
                                                ),
                                                icon: const Icon(
                                                  Icons.directions_rounded,
                                                  size: 16,
                                                ),
                                                label: Text(
                                                  _selectedDay != null
                                                      ? 'Route Day $_selectedDay'
                                                      : 'Route 1→${mapPlaces.length}',
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                              if (mapPlaces.length >= 2)
                                                PopupMenuButton<bool>(
                                                  tooltip:
                                                      'Google Maps route options',
                                                  padding: EdgeInsets.zero,
                                                  iconSize: 20,
                                                  onSelected: (fromGps) =>
                                                      _openRouteInMaps(
                                                    mapPlaces,
                                                    trip,
                                                    startFromCurrentLocation:
                                                        fromGps,
                                                  ),
                                                  itemBuilder: (_) => const [
                                                    PopupMenuItem<bool>(
                                                      value: false,
                                                      child: Text(
                                                        'Trip route (Stop 1 → Last)',
                                                      ),
                                                    ),
                                                    PopupMenuItem<bool>(
                                                      value: true,
                                                      child: Text(
                                                        'Start from My Current GPS',
                                                      ),
                                                    ),
                                                  ],
                                                  child: Container(
                                                    margin:
                                                        const EdgeInsets.only(
                                                      left: 4,
                                                    ),
                                                    padding:
                                                        const EdgeInsets.all(6),
                                                    decoration: BoxDecoration(
                                                      color: isDark
                                                          ? colorScheme
                                                              .primaryContainer
                                                          : Colors.white
                                                              .withValues(
                                                              alpha: 0.94,
                                                            ),
                                                      shape: BoxShape.circle,
                                                    ),
                                                    child: Icon(
                                                      Icons.my_location_rounded,
                                                      size: 16,
                                                      color:
                                                          colorScheme.primary,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              // Spotlight Footer Strip for Selected Stop
                              if (selectedPlace != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainerHighest
                                        .withValues(alpha: 0.35),
                                    border: Border(
                                      top: BorderSide(
                                        color: colorScheme.outlineVariant
                                            .withValues(alpha: 0.5),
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
                                          'Stop #${mapPlaces.indexOf(selectedPlace) + 1} • Day ${selectedPlace.dayNumber} • ${PlacePinCategory.fromKey(selectedPlace.category).displayName}'
                                          '${selectedPlace.hasExactCoordinates ? " • Pinned" : " • Tap Locate"}',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      TextButton.icon(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                        ),
                                        onPressed: () => _navigateToStop(
                                          selectedPlace,
                                          trip,
                                        ),
                                        icon: const Icon(
                                          Icons.near_me_rounded,
                                          size: 15,
                                        ),
                                        label: const Text('Navigate'),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),

                      // Status & Day Filter Strip
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              ChoiceChip(
                                label: Text('All (${allPlaces.length})'),
                                selected:
                                    _filter == 'all' && _selectedDay == null,
                                onSelected: (_) => setState(() {
                                  _filter = 'all';
                                  _selectedDay = null;
                                }),
                              ),
                              const SizedBox(width: 6),
                              ChoiceChip(
                                label: Text('Visited ($visitedCount)'),
                                selected: _filter == 'visited',
                                onSelected: (_) =>
                                    setState(() => _filter = 'visited'),
                              ),
                              const SizedBox(width: 6),
                              ChoiceChip(
                                label: Text(
                                  'To Visit (${allPlaces.length - visitedCount})',
                                ),
                                selected: _filter == 'planned',
                                onSelected: (_) =>
                                    setState(() => _filter = 'planned'),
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
                                    selected: _selectedDay == d,
                                    onSelected: (sel) => setState(
                                      () => _selectedDay = sel ? d : null,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ),

                      // Scrollable Timeline Stops List (cleanly separated from Map gestures!)
                      Expanded(
                        child: visiblePlaces.isEmpty
                            ? Center(
                                child: Text(
                                  'No stops match this filter.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              )
                            : ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(14, 6, 14, 88),
                                itemCount: visiblePlaces.length,
                                itemBuilder: (context, idx) {
                                  final place = visiblePlaces[idx];
                                  final prevPlace =
                                      idx > 0 ? visiblePlaces[idx - 1] : null;
                                  final hopKm = prevPlace?.distanceKmTo(place);
                                  final geoIdx = geoStops.indexOf(place);
                                  final prevGeoIdx = prevPlace != null
                                      ? geoStops.indexOf(prevPlace)
                                      : -1;
                                  double? legKm;
                                  int? legMin;
                                  if (_roadRoute != null &&
                                      prevGeoIdx >= 0 &&
                                      geoIdx == prevGeoIdx + 1 &&
                                      prevGeoIdx <
                                          _roadRoute!.legDistancesKm.length) {
                                    legKm =
                                        _roadRoute!.legDistancesKm[prevGeoIdx];
                                    legMin = _roadRoute!
                                        .legDurationsMinutes[prevGeoIdx];
                                  }
                                  final isSelected =
                                      place.id == selectedPlace?.id;
                                  final catColor = _colorForCategory(
                                    place.category,
                                    colorScheme,
                                  );
                                  final isFirst = idx == 0;
                                  final isLast =
                                      idx == visiblePlaces.length - 1;

                                  return IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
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
                                                      : colorScheme.primary
                                                          .withValues(
                                                          alpha: 0.3,
                                                        ),
                                                ),
                                              ),
                                              AnimatedContainer(
                                                duration: const Duration(
                                                  milliseconds: 180,
                                                ),
                                                width: isSelected ? 26 : 22,
                                                height: isSelected ? 26 : 22,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: place.visited
                                                      ? const Color(0xFF059669)
                                                      : catColor,
                                                  border: Border.all(
                                                    color: isSelected
                                                        ? colorScheme
                                                            .primaryContainer
                                                        : colorScheme.surface,
                                                    width: isSelected ? 3 : 2,
                                                  ),
                                                ),
                                                child: Center(
                                                  child: Text(
                                                    '${idx + 1}',
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              Expanded(
                                                child: Container(
                                                  width: 2.5,
                                                  color: isLast
                                                      ? Colors.transparent
                                                      : colorScheme.primary
                                                          .withValues(
                                                          alpha: 0.3,
                                                        ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Card(
                                            key: Key(
                                              'place_pin_card_${place.id}',
                                            ),
                                            margin: const EdgeInsets.only(
                                              bottom: 10,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              side: BorderSide(
                                                color: isSelected
                                                    ? colorScheme.primary
                                                    : colorScheme.outlineVariant
                                                        .withValues(alpha: 0.7),
                                                width: isSelected ? 1.6 : 1.0,
                                              ),
                                            ),
                                            color: isSelected
                                                ? colorScheme.primaryContainer
                                                    .withValues(alpha: 0.18)
                                                : null,
                                            child: InkWell(
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              onTap: () =>
                                                  _selectAndFocusPlace(place),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.all(12),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Container(
                                                          width: 34,
                                                          height: 34,
                                                          decoration:
                                                              BoxDecoration(
                                                            color: catColor
                                                                .withValues(
                                                              alpha: 0.14,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              10,
                                                            ),
                                                          ),
                                                          child: Icon(
                                                            _iconForCategory(
                                                              place.category,
                                                            ),
                                                            size: 18,
                                                            color: catColor,
                                                          ),
                                                        ),
                                                        const SizedBox(width: 10),
                                                        Expanded(
                                                          child: Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .start,
                                                            children: [
                                                              Text(
                                                                place.name,
                                                                style: theme
                                                                    .textTheme
                                                                    .titleSmall
                                                                    ?.copyWith(
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                ),
                                                              ),
                                                              const SizedBox(
                                                                height: 2,
                                                              ),
                                                              Wrap(
                                                                spacing: 6,
                                                                runSpacing: 4,
                                                                children: [
                                                                  _MiniTag(
                                                                    label:
                                                                        'Day ${place.dayNumber}',
                                                                    color: colorScheme
                                                                        .primary,
                                                                  ),
                                                                  _MiniTag(
                                                                    label: PlacePinCategory.fromKey(
                                                                      place
                                                                          .category,
                                                                    ).displayName,
                                                                    color:
                                                                        catColor,
                                                                  ),
                                                                  if (legKm != null)
                                                                    _MiniTag(
                                                                      label: legKm < 1
                                                                          ? '${(legKm * 1000).round()} m${legMin != null && legMin > 0 ? " • ${legMin}m" : ""}'
                                                                          : '${legKm.toStringAsFixed(1)} km${legMin != null && legMin > 0 ? " • ${legMin}m" : ""}',
                                                                      color: colorScheme
                                                                          .tertiary,
                                                                    )
                                                                  else if (hopKm !=
                                                                      null)
                                                                    _MiniTag(
                                                                      label: hopKm <
                                                                              1
                                                                          ? '${(hopKm * 1000).round()} m hop'
                                                                          : '~${hopKm.toStringAsFixed(1)} km',
                                                                      color: colorScheme
                                                                          .tertiary,
                                                                    ),
                                                                  if (!place
                                                                      .hasExactCoordinates)
                                                                    _MiniTag(
                                                                      label:
                                                                          'Unpinned',
                                                                      color: colorScheme
                                                                          .error,
                                                                    ),
                                                                ],
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                        FilterChip(
                                                          label: Text(
                                                            place.visited
                                                                ? 'Visited'
                                                                : 'To Visit',
                                                          ),
                                                          selected:
                                                              place.visited,
                                                          visualDensity:
                                                              VisualDensity
                                                                  .compact,
                                                          onSelected: (v) => ref
                                                              .read(
                                                                tripPlaceRepositoryProvider,
                                                              )
                                                              .toggleVisited(
                                                                place.id,
                                                                v,
                                                              ),
                                                        ),
                                                      ],
                                                    ),
                                                    if (place.addressNote !=
                                                            null &&
                                                        place.addressNote!
                                                            .isNotEmpty) ...[
                                                      const SizedBox(height: 6),
                                                      Row(
                                                        children: [
                                                          Icon(
                                                            Icons
                                                                .place_outlined,
                                                            size: 14,
                                                            color: colorScheme
                                                                .onSurfaceVariant,
                                                          ),
                                                          const SizedBox(
                                                            width: 4,
                                                          ),
                                                          Expanded(
                                                            child: Text(
                                                              place
                                                                  .addressNote!,
                                                              style: theme
                                                                  .textTheme
                                                                  .bodySmall
                                                                  ?.copyWith(
                                                                color: colorScheme
                                                                    .onSurfaceVariant,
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
                                                          key: Key(
                                                            'open_maps_place_${place.id}',
                                                          ),
                                                          style: FilledButton
                                                              .styleFrom(
                                                            visualDensity:
                                                                VisualDensity
                                                                    .compact,
                                                            padding:
                                                                const EdgeInsets
                                                                    .symmetric(
                                                              horizontal: 12,
                                                              vertical: 6,
                                                            ),
                                                          ),
                                                          onPressed: () =>
                                                              _navigateToStop(
                                                            place,
                                                            trip,
                                                          ),
                                                          icon: const Icon(
                                                            Icons
                                                                .directions_rounded,
                                                            size: 16,
                                                          ),
                                                          label: const Text(
                                                            'Navigate',
                                                          ),
                                                        ),
                                                        if (!place
                                                            .hasExactCoordinates) ...[
                                                          const SizedBox(
                                                            width: 6,
                                                          ),
                                                          TextButton.icon(
                                                            style: TextButton
                                                                .styleFrom(
                                                              visualDensity:
                                                                  VisualDensity
                                                                      .compact,
                                                            ),
                                                            onPressed: () =>
                                                                _locateSingleStop(
                                                              place,
                                                              trip,
                                                              allPlaces,
                                                            ),
                                                            icon: const Icon(
                                                              Icons
                                                                  .add_location_alt_outlined,
                                                              size: 15,
                                                            ),
                                                            label: const Text(
                                                              'Pin now',
                                                            ),
                                                          ),
                                                        ] else ...[
                                                          const SizedBox(
                                                            width: 6,
                                                          ),
                                                          TextButton.icon(
                                                            style: TextButton
                                                                .styleFrom(
                                                              visualDensity:
                                                                  VisualDensity
                                                                      .compact,
                                                            ),
                                                            onPressed: () =>
                                                                _copyCoords(
                                                              place,
                                                            ),
                                                            icon: const Icon(
                                                              Icons.copy,
                                                              size: 15,
                                                            ),
                                                            label: const Text(
                                                              'Coords',
                                                            ),
                                                          ),
                                                        ],
                                                        const Spacer(),
                                                        IconButton(
                                                          icon: const Icon(
                                                            Icons
                                                                .delete_outline,
                                                            size: 18,
                                                          ),
                                                          tooltip:
                                                              'Delete place',
                                                          onPressed: () => ref
                                                              .read(
                                                                tripPlaceRepositoryProvider,
                                                              )
                                                              .deletePlace(
                                                                place.id,
                                                              ),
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
                                },
                              ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

/// Visual teardrop marker rendered cleanly on the real [FlutterMap].
class _StreetMapPinMarker extends StatelessWidget {
  final int number;
  final Color color;
  final bool selected;

  const _StreetMapPinMarker({
    required this.number,
    required this.color,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _TeardropMarkerPainter(
        color: color,
        selected: selected,
      ),
      child: Align(
        alignment: const Alignment(0, -0.25),
        child: Text(
          '$number',
          style: TextStyle(
            color: Colors.white,
            fontSize: selected ? 12 : 10.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _TeardropMarkerPainter extends CustomPainter {
  final Color color;
  final bool selected;

  const _TeardropMarkerPainter({
    required this.color,
    required this.selected,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final tip = Offset(size.width / 2, size.height);
    final radius = size.width * (selected ? 0.42 : 0.38);
    final headCenter = Offset(size.width / 2, radius + 3);

    if (selected) {
      canvas.drawCircle(
        headCenter,
        radius + 5,
        Paint()..color = color.withValues(alpha: 0.28),
      );
    }

    canvas.drawOval(
      Rect.fromCenter(center: tip.translate(0, -1), width: 12, height: 4),
      Paint()..color = Colors.black.withValues(alpha: 0.25),
    );

    final pinPath = Path()
      ..moveTo(tip.dx, tip.dy - 1)
      ..quadraticBezierTo(
        headCenter.dx - radius,
        headCenter.dy + radius * 0.6,
        headCenter.dx - radius,
        headCenter.dy,
      )
      ..arcToPoint(
        Offset(headCenter.dx + radius, headCenter.dy),
        radius: Radius.circular(radius),
        clockwise: true,
      )
      ..quadraticBezierTo(
        headCenter.dx + radius,
        headCenter.dy + radius * 0.6,
        tip.dx,
        tip.dy - 1,
      )
      ..close();

    canvas.drawPath(pinPath, Paint()..color = color);
    canvas.drawPath(
      pinPath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _TeardropMarkerPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.selected != selected;
  }
}

class _MapHudPill extends StatelessWidget {
  final bool isDark;
  final IconData icon;
  final Color iconColor;
  final String label;

  const _MapHudPill({
    required this.isDark,
    required this.icon,
    required this.iconColor,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: (isDark ? const Color(0xFF0F172A) : Colors.white)
            .withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 6,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 165),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapRoundIconBtn extends StatelessWidget {
  final bool isDark;
  final bool highlighted;
  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  const _MapRoundIconBtn({
    super.key,
    required this.isDark,
    this.highlighted = false,
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: highlighted
          ? scheme.primary
          : (isDark ? const Color(0xE60F172A) : const Color(0xEBFFFFFF)),
      shape: const CircleBorder(),
      elevation: 2,
      child: IconButton(
        tooltip: tooltip,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        padding: EdgeInsets.zero,
        iconSize: 18,
        color: highlighted ? scheme.onPrimary : scheme.onSurface,
        icon: Icon(icon),
        onPressed: onTap,
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  final String label;
  final Color color;

  const _MiniTag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _NewPlaceInput {
  final String name;
  final double latitude;
  final double longitude;
  final String category;
  final int dayNumber;
  final String? note;
  final bool visited;

  const _NewPlaceInput({
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.category,
    required this.dayNumber,
    this.note,
    this.visited = true,
  });
}

class _AddPlaceDialog extends StatefulWidget {
  final int daysCount;
  final String? defaultArea;
  final int initialDay;
  final bool initialVisited;
  final LatLng? initialLatLng;
  final (double, double)? biasLatLng;
  final String? apiKey;

  const _AddPlaceDialog({
    required this.daysCount,
    this.defaultArea,
    this.initialDay = 1,
    this.initialVisited = true,
    this.initialLatLng,
    this.biasLatLng,
    this.apiKey,
  });

  @override
  State<_AddPlaceDialog> createState() => _AddPlaceDialogState();
}

class _AddPlaceDialogState extends State<_AddPlaceDialog> {
  final _nameController = TextEditingController();
  final _noteController = TextEditingController();
  final _coordsController = TextEditingController();

  String _category = PlacePinCategory.spot.key;
  late int _dayNumber;
  late bool _visited;
  Timer? _autocompleteDebounce;
  bool _isSearching = false;
  bool _isSaving = false;
  bool _isReverseGeocoding = false;
  bool _userEditedName = false;
  List<PlaceSearchCandidate> _searchResults = const [];
  PlaceSearchCandidate? _selectedCandidate;
  String? _searchNote;
  String? _error;

  @override
  void initState() {
    super.initState();
    _dayNumber = widget.initialDay.clamp(1, max(1, widget.daysCount));
    _visited = widget.initialVisited;
    if (widget.initialLatLng != null) {
      final p = widget.initialLatLng!;
      _coordsController.text =
          '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';
      _resolveDroppedPinAsync(p);
    }
  }

  Future<void> _resolveDroppedPinAsync(LatLng point) async {
    setState(() => _isReverseGeocoding = true);
    try {
      final cand = await PlaceLookupService.reverseGeocode(
        point.latitude,
        point.longitude,
        apiKey: widget.apiKey,
      ).timeout(const Duration(seconds: 6));
      if (!mounted) return;
      if (cand != null && !_userEditedName && _nameController.text.trim().isEmpty) {
        _nameController.text = cand.shortName;
        if (cand.areaSummary.isNotEmpty) {
          _noteController.text = cand.areaSummary;
        }
      }
    } catch (_) {
      // Safe silent fallback if offline
    } finally {
      if (mounted) setState(() => _isReverseGeocoding = false);
    }
  }

  @override
  void dispose() {
    _autocompleteDebounce?.cancel();
    _nameController.dispose();
    _coordsController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _onNameChanged(String value) {
    _userEditedName = true;
    _selectedCandidate = null;
    _autocompleteDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 3 || _isSaving) {
      if (_searchResults.isNotEmpty || _searchNote != null) {
        setState(() {
          _searchResults = const [];
          _searchNote = null;
        });
      }
      return;
    }
    _autocompleteDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted && _nameController.text.trim() == trimmed && !_isSaving) {
        _searchPlace(silentNoResults: true);
      }
    });
  }

  Future<void> _searchPlace({bool silentNoResults = false}) async {
    _autocompleteDebounce?.cancel();
    final query = _nameController.text.trim();
    if (query.isEmpty) {
      setState(() => _error = 'Enter a place name to search');
      return;
    }

    setState(() {
      _isSearching = true;
      _error = null;
      _searchNote = null;
    });

    final results = await PlaceLookupService.searchPlaces(
      query,
      nearCity: widget.defaultArea,
      biasLat: widget.biasLatLng?.$1,
      biasLon: widget.biasLatLng?.$2,
      autocomplete: true,
      apiKey: widget.apiKey,
    );
    if (!mounted) return;

    setState(() {
      _isSearching = false;
      _searchResults = results;
      if (results.isEmpty && !silentNoResults) {
        _searchNote =
            'No online matches (or offline). Tap Save or long-press the map to pin!';
      }
    });
  }

  void _pickCandidate(PlaceSearchCandidate c) {
    _autocompleteDebounce?.cancel();
    setState(() {
      _selectedCandidate = c;
      _userEditedName = true;
      _nameController.text = c.shortName;
      _noteController.text = c.areaSummary;
      _coordsController.text =
          '${c.latitude.toStringAsFixed(5)}, ${c.longitude.toStringAsFixed(5)}';
      _searchResults = const [];
      _searchNote = null;
      _error = null;
    });
  }

  Future<void> _savePlace() async {
    _autocompleteDebounce?.cancel();
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a place name');
      return;
    }

    double lat = 0.0;
    double lng = 0.0;
    var noteText = _noteController.text.trim();

    final optionalCoords = TripPlaceModel.parseCoordinates(
      _coordsController.text,
    );
    if (optionalCoords != null) {
      lat = optionalCoords.$1;
      lng = optionalCoords.$2;
    } else if (_selectedCandidate != null) {
      lat = _selectedCandidate!.latitude;
      lng = _selectedCandidate!.longitude;
    } else if (widget.initialLatLng != null) {
      lat = widget.initialLatLng!.latitude;
      lng = widget.initialLatLng!.longitude;
    } else {
      setState(() => _isSaving = true);
      try {
        final autoMatch = await PlaceLookupService.geocodeBestMatch(
          name,
          areaHint: noteText,
          destinationHint: widget.defaultArea,
          biasLat: widget.biasLatLng?.$1,
          biasLon: widget.biasLatLng?.$2,
          apiKey: widget.apiKey,
        ).timeout(const Duration(seconds: 8));
        if (autoMatch != null) {
          lat = autoMatch.latitude;
          lng = autoMatch.longitude;
          if (noteText.isEmpty) {
            noteText = autoMatch.areaSummary;
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;
    Navigator.of(context).pop(
      _NewPlaceInput(
        name: name,
        latitude: lat,
        longitude: lng,
        category: _category,
        dayNumber: _dayNumber,
        note: noteText.isNotEmpty ? noteText : null,
        visited: _visited,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        widget.initialLatLng != null ? 'Pin dropped location' : 'Add trip stop',
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_isReverseGeocoding)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Detecting place name...',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              TextField(
                key: const Key('place_name_field'),
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                onChanged: _onNameChanged,
                decoration: InputDecoration(
                  labelText: 'Place name *',
                  hintText: 'Type place name (live suggestions)...',
                  suffixIcon: IconButton(
                    key: const Key('search_place_map_btn'),
                    tooltip: 'Search location on map',
                    onPressed:
                        (_isSearching || _isSaving) ? null : () => _searchPlace(),
                    icon: _isSearching
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search),
                  ),
                ),
                onSubmitted: (_) => _searchPlace(),
              ),
              if (_searchResults.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  constraints: const BoxConstraints(maxHeight: 160),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _searchResults.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final c = _searchResults[idx];
                      return ListTile(
                        dense: true,
                        leading:
                            const Icon(Icons.location_on_outlined, size: 18),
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
                        onTap: () => _pickCandidate(c),
                      );
                    },
                  ),
                ),
              ],
              if (_searchNote != null) ...[
                const SizedBox(height: 6),
                Text(
                  _searchNote!,
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                key: const Key('place_area_field'),
                controller: _noteController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Area / landmark / note (optional)',
                  hintText: 'e.g. North Goa • sunset spot',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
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
                  final selected = _category == c.key;
                  return ChoiceChip(
                    avatar: Icon(
                      _TripPlacesScreenState._iconForCategory(c.key),
                      size: 15,
                    ),
                    label: Text(
                      c.displayName,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    selected: selected,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _category = c.key),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _dayNumber,
                      decoration: const InputDecoration(
                        labelText: 'Trip Day',
                        isDense: true,
                      ),
                      items: List.generate(
                        widget.daysCount,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text('Day ${i + 1}'),
                        ),
                      ),
                      onChanged: (d) {
                        if (d != null) setState(() => _dayNumber = d);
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
                      value: _visited,
                      onChanged: (v) => setState(() => _visited = v),
                    ),
                  ),
                ],
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text(
                  'Optional: Paste Google Maps link / coords',
                  style: TextStyle(fontSize: 12),
                ),
                children: [
                  TextField(
                    key: const Key('place_coords_field'),
                    controller: _coordsController,
                    decoration: const InputDecoration(
                      labelText: 'Google Maps link or coordinates (optional)',
                      hintText: 'Auto-detected online when left blank',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_add_place_pin_btn'),
          onPressed: _isSaving ? null : _savePlace,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Save stop'),
        ),
      ],
    );
  }
}
