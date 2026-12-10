import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../../data/providers.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/trip_place_model.dart';
import '../presentation/widgets/add_place_dialog.dart';
import '../presentation/widgets/place_dialog_fields.dart';
import '../services/map_api_config.dart';
import 'places_actions_service.dart';
import 'places_ui_helpers.dart';

/// UI-bound map camera sync, dialogs, and snackbar coordinators for Places.
abstract final class PlacesUiFlowHelper {
  static void fitStopsOnCamera({
    required MapController mapController,
    required bool mapReady,
    required List<TripPlaceModel> geoStops,
  }) {
    if (!mapReady || geoStops.isEmpty) return;
    if (geoStops.length == 1) {
      mapController.move(
        LatLng(geoStops.first.latitude, geoStops.first.longitude),
        13.5,
      );
      return;
    }
    final bounds = LatLngBounds.fromPoints(
      geoStops.map((p) => LatLng(p.latitude, p.longitude)).toList(),
    );
    mapController.fitCamera(
      CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.fromLTRB(48, 72, 48, 76),
        maxZoom: 14.5,
      ),
    );
  }

  static void showSnack(
    BuildContext context,
    String text, {
    bool floating = true,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: floating ? SnackBarBehavior.floating : null,
      ),
    );
  }

  static Future<void> navigateToStop(
    BuildContext context,
    WidgetRef ref, {
    required TripPlaceModel place,
    required TripWithDetails trip,
  }) async {
    final ok = await PlacesActionsService.navigateToStop(
      place: place,
      trip: trip,
      repo: ref.read(tripPlaceRepositoryProvider),
      apiKey: ref.read(geoapifyApiKeyProvider),
    );
    if (!ok && context.mounted) {
      showSnack(
        context,
        'Could not start navigation for ${place.name}',
        floating: false,
      );
    }
  }

  static Future<void> openRouteInMaps(
    BuildContext context,
    WidgetRef ref, {
    required List<TripPlaceModel> places,
    required TripWithDetails trip,
    required LatLng? destinationCenter,
    required VoidCallback onCoordinatesPinned,
    bool startFromCurrentLocation = false,
  }) async {
    final ok = await PlacesActionsService.openRouteInMaps(
      places: places,
      trip: trip,
      repo: ref.read(tripPlaceRepositoryProvider),
      apiKey: ref.read(geoapifyApiKeyProvider),
      destinationCenter: destinationCenter,
      startFromCurrentLocation: startFromCurrentLocation,
      onCoordinatesPinned: onCoordinatesPinned,
    );
    if (ok == false && context.mounted) {
      showSnack(
        context,
        'Could not launch Google Maps route',
        floating: false,
      );
    }
  }

  static Future<void> copyCoords(
    BuildContext context,
    TripPlaceModel place,
  ) async {
    await Clipboard.setData(ClipboardData(text: place.formattedCoordinates));
    if (context.mounted) {
      showSnack(context, 'Copied coordinates: ${place.formattedCoordinates}');
    }
  }

  static Future<({String id, NewPlaceInput input})?> addPlaceFromDialog(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    required List<TripPlaceModel> allPlaces,
    required int? selectedDay,
    required String filter,
    required LatLng? destinationCenter,
    LatLng? droppedPoint,
  }) async {
    final result = await showDialog<NewPlaceInput>(
      context: context,
      builder: (_) => AddPlaceDialog(
        daysCount: max(1, trip.days),
        defaultArea: PlacesUiHelpers.effectiveCityHint(trip),
        initialDay: selectedDay ?? 1,
        initialVisited: filter != 'planned',
        initialLatLng: droppedPoint,
        biasLatLng: PlacesUiHelpers.centroidBias(
          allPlaces,
          destinationCenter: destinationCenter,
        ),
        apiKey: ref.read(geoapifyApiKeyProvider),
      ),
    );
    if (result == null) return null;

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
    if (droppedPoint == null &&
        result.latitude == 0.0 &&
        result.longitude == 0.0 &&
        context.mounted) {
      showSnack(
        context,
        'Added "${result.name}". Tap "Pin now" or "Locate" to place it on the map.',
      );
    }
    return (id: id, input: result);
  }

  static Future<bool> locateSingleStop(
    BuildContext context,
    WidgetRef ref, {
    required TripPlaceModel place,
    required TripWithDetails trip,
    required List<TripPlaceModel> allPlaces,
    required LatLng? destinationCenter,
  }) async {
    final ok = await PlacesActionsService.locateSingleStop(
      place: place,
      trip: trip,
      allPlaces: allPlaces,
      repo: ref.read(tripPlaceRepositoryProvider),
      apiKey: ref.read(geoapifyApiKeyProvider),
      destinationCenter: destinationCenter,
    );
    if (!ok && context.mounted) {
      showSnack(
        context,
        'Could not find "${place.name}". Long-press anywhere on the map to drop its pin manually.',
      );
    }
    return ok;
  }

  static Future<void> runBatchLocate(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    required List<TripPlaceModel> allPlaces,
    required List<TripPlaceModel> unpinned,
    required LatLng? destinationCenter,
    required VoidCallback onLocatedSuccess,
  }) async {
    final key = ref.read(geoapifyApiKeyProvider);
    try {
      final result = await PlacesActionsService.locateMissingStops(
        unpinned: unpinned,
        trip: trip,
        allPlaces: allPlaces,
        repo: ref.read(tripPlaceRepositoryProvider),
        apiKey: key,
        destinationCenter: destinationCenter,
      );
      if (!context.mounted) return;
      onLocatedSuccess();
      final remaining = result.totalUnpinned - result.resolved;
      showSnack(
        context,
        result.resolved > 0
            ? (remaining > 0
                ? 'Pinned ${result.resolved} stop(s)! Long-press map for the remaining $remaining.'
                : 'Pinned all ${result.resolved} stop(s) onto the map!')
            : key == null
                ? 'Basic map lookup could not find all stops. Add a Geoapify API key in Map Layers or long-press the map.'
                : 'Could not auto-locate stops. Check internet or long-press the map to drop pins.',
      );
    } catch (_) {
      if (context.mounted) {
        showSnack(
          context,
          'Location lookup timed out (check connection).',
          floating: false,
        );
      }
    }
  }

  static Future<void> runImportItinerary(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    required List<TripPlaceModel> existingPlaces,
    required LatLng? destinationCenter,
  }) async {
    try {
      final added = await PlacesActionsService.importFromItinerary(
        trip: trip,
        existingPlaces: existingPlaces,
        itineraryRepo: ref.read(itineraryRepositoryProvider),
        placeRepo: ref.read(tripPlaceRepositoryProvider),
        apiKey: ref.read(geoapifyApiKeyProvider),
        destinationCenter: destinationCenter,
      );
      if (context.mounted) {
        showSnack(
          context,
          added > 0
              ? 'Imported $added stop(s) from your Itinerary!'
              : 'All itinerary locations are already in Places.',
        );
      }
    } catch (e) {
      if (context.mounted) {
        showSnack(context, 'Could not import itinerary: $e', floating: false);
      }
    }
  }
}
