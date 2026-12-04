import 'dart:math';

/// Categories for offline saved trip places & map pins.
enum PlacePinCategory {
  spot('Spot', 'Sightseeing'),
  food('Food', 'Cafe & Food'),
  stay('Stay', 'Hotel & Stay'),
  viewpoint('Viewpoint', 'Viewpoint'),
  beach('Beach', 'Beach / Nature'),
  market('Market', 'Shopping / Market');

  final String key;
  final String displayName;

  const PlacePinCategory(this.key, this.displayName);

  static PlacePinCategory fromKey(String raw) {
    return PlacePinCategory.values.firstWhere(
      (e) => e.key.toLowerCase() == raw.toLowerCase(),
      orElse: () => PlacePinCategory.spot,
    );
  }
}

/// Saved trip place stop ("Places & Route") supporting optional coordinates,
/// name/area-based Google Maps navigation, and day-by-day route tracking.
class TripPlaceModel {
  final String id;
  final String tripId;
  final String name;
  final String category;
  final double latitude;
  final double longitude;
  final String? addressNote;
  final int dayNumber;
  final bool visited;
  final DateTime createdAt;

  const TripPlaceModel({
    required this.id,
    required this.tripId,
    required this.name,
    this.category = 'Spot',
    this.latitude = 0.0,
    this.longitude = 0.0,
    this.addressNote,
    this.dayNumber = 1,
    this.visited = true,
    required this.createdAt,
  });

  /// True when actual geo-coordinates were resolved (search or Maps link).
  bool get hasExactCoordinates =>
      latitude.abs() > 1e-6 || longitude.abs() > 1e-6;

  String get formattedCoordinates =>
      '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';

  /// Haversine straight-line distance in kilometers between two geo-pinned places.
  double? distanceKmTo(TripPlaceModel other) {
    if (!hasExactCoordinates || !other.hasExactCoordinates) return null;
    const earthRadiusKm = 6371.0;
    final dLat = _deg2Rad(other.latitude - latitude);
    final dLng = _deg2Rad(other.longitude - longitude);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_deg2Rad(latitude)) *
            cos(_deg2Rad(other.latitude)) *
            sin(dLng / 2) *
            sin(dLng / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadiusKm * c;
  }

  static double _deg2Rad(double deg) => deg * (pi / 180.0);

  /// Builds an external Google Maps URI using exact coordinates when known,
  /// or place name + address/area when added without coordinates.
  Uri buildGoogleMapsUri({String? destinationHint}) {
    if (hasExactCoordinates) {
      return Uri.https(
        'www.google.com',
        '/maps/search/',
        {
          'api': '1',
          'query':
              '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}',
        },
      );
    }

    final parts = <String>[
      name.trim(),
      if (addressNote != null && addressNote!.trim().isNotEmpty)
        addressNote!.trim()
      else if (destinationHint != null && destinationHint.trim().isNotEmpty)
        destinationHint.trim(),
    ];
    return Uri.https(
      'www.google.com',
      '/maps/search/',
      {
        'api': '1',
        'query': parts.join(', '),
      },
    );
  }

  /// Backward-compatible Google Maps URI getter (opens location pin/search).
  Uri get googleMapsUri => buildGoogleMapsUri();

  /// Builds a turn-by-turn Google Maps Directions URI from the user's live
  /// GPS location straight to this stop (`travelmode=driving`).
  Uri buildNavigationUri({String? destinationHint}) {
    final dest = _stopQueryString(this, destinationHint: destinationHint);
    return Uri.https(
      'www.google.com',
      '/maps/dir/',
      {
        'api': '1',
        'destination': dest,
        'travelmode': 'driving',
      },
    );
  }

  static String _stopQueryString(
    TripPlaceModel p, {
    String? destinationHint,
  }) {
    if (p.hasExactCoordinates) {
      return '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';
    }
    final hint = (p.addressNote != null && p.addressNote!.trim().isNotEmpty)
        ? p.addressNote!.trim()
        : (destinationHint?.trim() ?? '');
    return hint.isNotEmpty ? '${p.name.trim()}, $hint' : p.name.trim();
  }

  /// Builds a multi-stop Google Maps directions URI preserving exact stop order
  /// `1 -> 2 -> 3 -> 4`.
  ///
  /// When [startFromCurrentLocation] is `true`, Google Maps routes from the
  /// user's live GPS location through all stops in order (`1 -> ... -> N`),
  /// enabling 1-tap turn-by-turn "Start" navigation.
  static Uri? buildRouteUri(
    List<TripPlaceModel> places, {
    String? destinationHint,
    bool startFromCurrentLocation = false,
  }) {
    if (places.isEmpty) return null;
    if (places.length == 1) {
      return places.first.buildNavigationUri(destinationHint: destinationHint);
    }

    // Google Maps URL supports max 9 waypoints + destination (+ optional origin)
    final allStops = places
        .map((p) => _stopQueryString(p, destinationHint: destinationHint))
        .toList();

    if (startFromCurrentLocation) {
      final capped = allStops.take(10).toList();
      final params = <String, String>{
        'api': '1',
        'destination': capped.last,
        if (capped.length > 1)
          'waypoints': capped.sublist(0, capped.length - 1).join('|'),
        'travelmode': 'driving',
      };
      return Uri.https('www.google.com', '/maps/dir/', params);
    }

    final capped = allStops.take(11).toList();
    final params = <String, String>{
      'api': '1',
      'origin': capped.first,
      'destination': capped.last,
      if (capped.length > 2)
        'waypoints': capped.sublist(1, capped.length - 1).join('|'),
      'travelmode': 'driving',
    };
    return Uri.https('www.google.com', '/maps/dir/', params);
  }

  /// Parses `"lat, lng"` or Google Maps URLs containing `@lat,lng` or `q=lat,lng`.
  static (double lat, double lng)? parseCoordinates(String rawInput) {
    final text = rawInput.trim();
    if (text.isEmpty) return null;

    // 1. Google Maps @lat,lng or q=lat,lng or query=lat,lng
    final urlMatch = RegExp(
      r'(?:@|[?&](?:q|query|ll)=)(-?\d{1,2}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)',
    ).firstMatch(text);
    if (urlMatch != null) {
      final lat = double.tryParse(urlMatch.group(1)!);
      final lng = double.tryParse(urlMatch.group(2)!);
      if (lat != null && lng != null && _isValidCoord(lat, lng)) {
        return (lat, lng);
      }
    }

    // 2. Plain "15.5553, 73.7517" or "15.5553 73.7517"
    final plainMatch = RegExp(
      r'^(-?\d{1,2}(?:\.\d+)?)\s*[,\s]\s*(-?\d{1,3}(?:\.\d+)?)$',
    ).firstMatch(text);
    if (plainMatch != null) {
      final lat = double.tryParse(plainMatch.group(1)!);
      final lng = double.tryParse(plainMatch.group(2)!);
      if (lat != null && lng != null && _isValidCoord(lat, lng)) {
        return (lat, lng);
      }
    }

    return null;
  }

  static bool _isValidCoord(double lat, double lng) {
    return lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180;
  }

  TripPlaceModel copyWith({
    String? name,
    String? category,
    double? latitude,
    double? longitude,
    String? addressNote,
    int? dayNumber,
    bool? visited,
  }) {
    return TripPlaceModel(
      id: id,
      tripId: tripId,
      name: name ?? this.name,
      category: category ?? this.category,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      addressNote: addressNote ?? this.addressNote,
      dayNumber: dayNumber ?? this.dayNumber,
      visited: visited ?? this.visited,
      createdAt: createdAt,
    );
  }
}
