import 'dart:math';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../../core/constants/categories.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/trip_place_model.dart';
import 'place_lookup_service.dart';

/// Stateless geometry, category styling, and lookup-hint helpers for Places.
abstract final class PlacesUiHelpers {
  static String? effectiveCityHint(TripWithDetails trip) {
    final dest = PlaceLookupService.sanitizeCityHint(trip.destination);
    if (dest != null) return dest;
    return PlaceLookupService.sanitizeCityHint(trip.name);
  }

  static (double lat, double lng)? centroidBias(
    List<TripPlaceModel> allPlaces, {
    LatLng? destinationCenter,
  }) {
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
    if (destinationCenter != null) {
      return (destinationCenter.latitude, destinationCenter.longitude);
    }
    return null;
  }

  /// Avoids hiding overlapping stops underneath each other when multiple
  /// points resolve near identical coordinates.
  static List<LatLng> computeMarkerPoints(List<TripPlaceModel> geoStops) {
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

  static String mapTripCategoryToPin(String category) {
    if (category == TripCategory.food.key) return PlacePinCategory.food.key;
    if (category == TripCategory.stay.key) return PlacePinCategory.stay.key;
    if (category == TripCategory.shopping.key) {
      return PlacePinCategory.market.key;
    }
    return PlacePinCategory.spot.key;
  }

  static IconData iconForCategory(String category) {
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

  static Color colorForCategory(String category, ColorScheme scheme) {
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
}
