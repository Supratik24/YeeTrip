import 'dart:ui';

import 'package:latlong2/latlong.dart' hide Path;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_logger.dart';
import '../../../data/repositories/itinerary_repository.dart';
import '../../../data/repositories/trip_place_repository.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/trip_place_model.dart';
import 'place_lookup_service.dart';
import 'places_ui_helpers.dart';

/// Geocoding, external map-launch, and itinerary-import operations for Places.
abstract final class PlacesActionsService {
  static Future<bool> launchMapUri(Uri uri) async {
    try {
      final ext = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (ext) return true;
      return await launchUrl(uri, mode: LaunchMode.platformDefault);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> navigateToStop({
    required TripPlaceModel place,
    required TripWithDetails trip,
    required TripPlaceRepository repo,
    required String? apiKey,
  }) async {
    final hint = PlacesUiHelpers.effectiveCityHint(trip);
    var target = place;
    if (!target.hasExactCoordinates) {
      final match = await PlaceLookupService.geocodeBestMatch(
        target.name,
        areaHint: target.addressNote,
        destinationHint: hint,
        apiKey: apiKey,
      ).timeout(const Duration(seconds: 6), onTimeout: () => null);
      if (match != null) {
        await repo.updatePlaceCoordinates(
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

    return launchMapUri(
      target.buildNavigationUri(destinationHint: hint),
    );
  }

  /// Resolves any unpinned stops before launching Google Maps so multi-stop
  /// waypoints are not dropped on Android.
  static Future<bool?> openRouteInMaps({
    required List<TripPlaceModel> places,
    required TripWithDetails trip,
    required TripPlaceRepository repo,
    required String? apiKey,
    LatLng? destinationCenter,
    bool startFromCurrentLocation = false,
    VoidCallback? onCoordinatesPinned,
  }) async {
    final hint = PlacesUiHelpers.effectiveCityHint(trip);
    var bias = PlacesUiHelpers.centroidBias(
      places,
      destinationCenter: destinationCenter,
    );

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
        apiKey: apiKey,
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
    if (pinnedNow > 0) {
      onCoordinatesPinned?.call();
    }

    final uri = TripPlaceModel.buildRouteUri(
      resolvedStops,
      destinationHint: hint,
      startFromCurrentLocation: startFromCurrentLocation,
    );
    if (uri == null) return null;
    return launchMapUri(uri);
  }

  static Future<bool> locateSingleStop({
    required TripPlaceModel place,
    required TripWithDetails trip,
    required List<TripPlaceModel> allPlaces,
    required TripPlaceRepository repo,
    required String? apiKey,
    LatLng? destinationCenter,
  }) async {
    final hint = PlacesUiHelpers.effectiveCityHint(trip);
    final bias = PlacesUiHelpers.centroidBias(
      allPlaces,
      destinationCenter: destinationCenter,
    );
    final match = await PlaceLookupService.geocodeBestMatch(
      place.name,
      areaHint: place.addressNote,
      destinationHint: hint,
      biasLat: bias?.$1,
      biasLon: bias?.$2,
      apiKey: apiKey,
    ).timeout(const Duration(seconds: 8), onTimeout: () => null);

    if (match == null) return false;

    await repo.updatePlaceCoordinates(
      placeId: place.id,
      latitude: match.latitude,
      longitude: match.longitude,
      addressNote: (place.addressNote == null || place.addressNote!.trim().isEmpty)
          ? match.areaSummary
          : null,
    );
    return true;
  }

  static Future<({int totalUnpinned, int resolved})> locateMissingStops({
    required List<TripPlaceModel> unpinned,
    required TripWithDetails trip,
    required List<TripPlaceModel> allPlaces,
    required TripPlaceRepository repo,
    required String? apiKey,
    LatLng? destinationCenter,
  }) async {
    final hint = PlacesUiHelpers.effectiveCityHint(trip);
    var bias = PlacesUiHelpers.centroidBias(
      allPlaces,
      destinationCenter: destinationCenter,
    );
    int resolved = 0;

    for (final place in unpinned) {
      final match = await PlaceLookupService.geocodeBestMatch(
        place.name,
        areaHint: place.addressNote,
        destinationHint: hint,
        biasLat: bias?.$1,
        biasLon: bias?.$2,
        apiKey: apiKey,
      ).timeout(const Duration(seconds: 8), onTimeout: () => null);
      if (match != null) {
        await repo.updatePlaceCoordinates(
          placeId: place.id,
          latitude: match.latitude,
          longitude: match.longitude,
          addressNote:
              (place.addressNote == null || place.addressNote!.trim().isEmpty)
                  ? match.areaSummary
                  : null,
        );
        bias = (match.latitude, match.longitude);
        resolved++;
      }
    }

    return (totalUnpinned: unpinned.length, resolved: resolved);
  }

  static Future<int> importFromItinerary({
    required TripWithDetails trip,
    required List<TripPlaceModel> existingPlaces,
    required ItineraryRepository itineraryRepo,
    required TripPlaceRepository placeRepo,
    required String? apiKey,
    LatLng? destinationCenter,
  }) async {
    final items = await itineraryRepo.getItinerary(trip.id);
    final existingNames =
        existingPlaces.map((p) => p.name.trim().toLowerCase()).toSet();
    final hint = PlacesUiHelpers.effectiveCityHint(trip);
    var bias = PlacesUiHelpers.centroidBias(
      existingPlaces,
      destinationCenter: destinationCenter,
    );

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
          apiKey: apiKey,
        ).timeout(const Duration(seconds: 7));
        if (match != null) {
          lat = match.latitude;
          lng = match.longitude;
          bias = (lat, lng);
        }
      } catch (e, st) {
        AppLogger.logError('Itinerary import geocode failed for "$placeName"', e, st);
      }

      final mappedCat = PlacesUiHelpers.mapTripCategoryToPin(item.category);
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

    return added;
  }
}
