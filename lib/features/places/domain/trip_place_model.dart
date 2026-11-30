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

/// Offline saved place pin ("Places we visited") with coordinates for Google Maps links.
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
    required this.latitude,
    required this.longitude,
    this.addressNote,
    this.dayNumber = 1,
    this.visited = true,
    required this.createdAt,
  });

  String get formattedCoordinates =>
      '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';

  /// Builds an external Google Maps URI opening directly at this pin's coordinates.
  Uri get googleMapsUri => Uri.https(
        'www.google.com',
        '/maps/search/',
        {
          'api': '1',
          'query': '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}',
        },
      );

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
