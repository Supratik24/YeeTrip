import 'dart:convert';
import 'dart:io';

import 'package:latlong2/latlong.dart';

/// Single place suggestion resolved from OpenStreetMap (Photon + Nominatim).
class PlaceSearchCandidate {
  final String displayName;
  final String shortName;
  final String areaSummary;
  final double latitude;
  final double longitude;

  const PlaceSearchCandidate({
    required this.displayName,
    required this.shortName,
    required this.areaSummary,
    required this.latitude,
    required this.longitude,
  });
}

/// Real street/highway route result from OSRM routing service.
class RoadRouteResult {
  final List<LatLng> points;
  final double totalDistanceKm;
  final int durationMinutes;

  const RoadRouteResult({
    required this.points,
    required this.totalDistanceKm,
    required this.durationMinutes,
  });
}

/// Dual-engine OpenStreetMap geocoding (Komoot Photon + Nominatim fallback)
/// with proximity bias and OSRM road route resolution (zero API key required).
class PlaceLookupService {
  PlaceLookupService._();

  static const String _userAgent = 'YeeTripApp/1.0 (https://yeetrip.local)';

  /// Searches OpenStreetMap places matching [query], scoped with [nearCity] and
  /// biased around ([biasLat], [biasLon]) when available.
  static Future<List<PlaceSearchCandidate>> searchPlaces(
    String query, {
    String? nearCity,
    double? biasLat,
    double? biasLon,
    int limit = 6,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];

    final hasNear = nearCity != null &&
        nearCity.trim().isNotEmpty &&
        !cleanQuery.toLowerCase().contains(nearCity.trim().toLowerCase());
    final scopedQuery = hasNear ? '$cleanQuery, ${nearCity.trim()}' : cleanQuery;

    // 1. Primary: Komoot Photon (fuzzy OSM search, no strict 1-req/s cap)
    var results = await _photonSearch(
      scopedQuery,
      biasLat: biasLat,
      biasLon: biasLon,
      limit: limit,
    );
    if (results.isEmpty && hasNear) {
      results = await _photonSearch(
        cleanQuery,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: limit,
      );
    }
    if (results.isNotEmpty) return results;

    // 2. Fallback: OpenStreetMap Nominatim
    if (hasNear) {
      final scoped = await _nominatimSearch(
        scopedQuery,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: limit,
      );
      if (scoped.isNotEmpty) return scoped;
    }

    return _nominatimSearch(
      cleanQuery,
      biasLat: biasLat,
      biasLon: biasLon,
      limit: limit,
    );
  }

  /// Resolves the best real-world coordinate match for a place name + optional hints.
  static Future<PlaceSearchCandidate?> geocodeBestMatch(
    String name, {
    String? areaHint,
    String? destinationHint,
    double? biasLat,
    double? biasLon,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return null;

    if (areaHint != null && areaHint.trim().isNotEmpty) {
      final areaMatches = await searchPlaces(
        cleanName,
        nearCity: areaHint.trim(),
        biasLat: biasLat,
        biasLon: biasLon,
        limit: 1,
      );
      if (areaMatches.isNotEmpty) return areaMatches.first;
    }

    if (destinationHint != null && destinationHint.trim().isNotEmpty) {
      final destMatches = await searchPlaces(
        cleanName,
        nearCity: destinationHint.trim(),
        biasLat: biasLat,
        biasLon: biasLon,
        limit: 1,
      );
      if (destMatches.isNotEmpty) return destMatches.first;
    }

    final global = await searchPlaces(
      cleanName,
      biasLat: biasLat,
      biasLon: biasLon,
      limit: 1,
    );
    return global.isNotEmpty ? global.first : null;
  }

  /// Reverse-geocodes tapped map coordinates into a friendly place name & area.
  static Future<PlaceSearchCandidate?> reverseGeocode(
    double latitude,
    double longitude,
  ) async {
    final photon = await _photonReverse(latitude, longitude);
    if (photon != null) return photon;
    return _nominatimReverse(latitude, longitude);
  }

  /// Fetches real street/highway routing geometry & ETA from OSRM public server.
  static Future<RoadRouteResult?> fetchRoadRoute(List<LatLng> waypoints) async {
    if (waypoints.length < 2) return null;
    final capped = waypoints.take(25).toList();
    final coordsStr = capped
        .map(
          (p) =>
              '${p.longitude.toStringAsFixed(5)},${p.latitude.toStringAsFixed(5)}',
        )
        .join(';');
    // Snap beach / cliff viewpoints within 5 km to nearest drivable road
    final radiusesStr = List.filled(capped.length, '5000').join(';');

    final uri = Uri.https(
      'router.project-osrm.org',
      '/route/v1/driving/$coordsStr',
      {
        'overview': 'full',
        'geometries': 'geojson',
        'radiuses': radiusesStr,
      },
    );

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final routes = decoded['routes'];
      if (routes is! List || routes.isEmpty) return null;
      final primary = routes.first as Map;

      final distanceMeters = (primary['distance'] as num?)?.toDouble() ?? 0.0;
      final durationSeconds = (primary['duration'] as num?)?.toDouble() ?? 0.0;
      final geom = primary['geometry'];
      if (geom is! Map) return null;
      final rawCoords = geom['coordinates'];
      if (rawCoords is! List || rawCoords.isEmpty) return null;

      final points = <LatLng>[];
      for (final c in rawCoords) {
        if (c is List && c.length >= 2) {
          final lng = (c[0] as num).toDouble();
          final lat = (c[1] as num).toDouble();
          points.add(LatLng(lat, lng));
        }
      }
      if (points.length < 2) return null;

      return RoadRouteResult(
        points: points,
        totalDistanceKm: distanceMeters / 1000.0,
        durationMinutes: (durationSeconds / 60.0).round(),
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static Future<List<PlaceSearchCandidate>> _photonSearch(
    String query, {
    double? biasLat,
    double? biasLon,
    required int limit,
  }) async {
    final params = <String, String>{
      'q': query,
      'limit': '$limit',
      'lang': 'en',
      if (biasLat != null && biasLon != null) ...{
        'lat': biasLat.toStringAsFixed(4),
        'lon': biasLon.toStringAsFixed(4),
      },
    };
    final uri = Uri.https('photon.komoot.io', '/api/', params);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return const [];
      final features = decoded['features'];
      if (features is! List) return const [];

      final results = <PlaceSearchCandidate>[];
      for (final f in features) {
        final cand = _candidateFromPhotonFeature(f, fallbackName: query);
        if (cand != null) results.add(cand);
      }
      return results;
    } catch (_) {
      return const [];
    } finally {
      client.close();
    }
  }

  static Future<PlaceSearchCandidate?> _photonReverse(
    double lat,
    double lon,
  ) async {
    final uri = Uri.https('photon.komoot.io', '/reverse', {
      'lat': lat.toStringAsFixed(6),
      'lon': lon.toStringAsFixed(6),
      'lang': 'en',
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final features = decoded['features'];
      if (features is! List || features.isEmpty) return null;
      return _candidateFromPhotonFeature(
        features.first,
        overrideLat: lat,
        overrideLon: lon,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static PlaceSearchCandidate? _candidateFromPhotonFeature(
    dynamic feature, {
    String fallbackName = 'Pinned Stop',
    double? overrideLat,
    double? overrideLon,
  }) {
    if (feature is! Map) return null;
    final geom = feature['geometry'];
    final props = feature['properties'];
    if (geom is! Map || props is! Map) return null;
    final coords = geom['coordinates'];
    if (coords is! List || coords.length < 2) return null;
    final lon = overrideLon ?? (coords[0] as num?)?.toDouble();
    final lat = overrideLat ?? (coords[1] as num?)?.toDouble();
    if (lat == null || lon == null) return null;

    final name = (props['name'] as String?)?.trim();
    final street = (props['street'] as String?)?.trim();
    final city = (props['city'] as String?)?.trim() ??
        (props['town'] as String?)?.trim() ??
        (props['village'] as String?)?.trim();
    final district = (props['district'] as String?)?.trim() ??
        (props['county'] as String?)?.trim();
    final state = (props['state'] as String?)?.trim();
    final country = (props['country'] as String?)?.trim();

    final shortName = (name != null && name.isNotEmpty)
        ? name
        : (street != null && street.isNotEmpty)
            ? street
            : (district ?? city ?? fallbackName);

    final areaParts = <String>[
      if (street != null && street.isNotEmpty && street != shortName) street,
      if (district != null && district.isNotEmpty && district != shortName)
        district,
      if (city != null && city.isNotEmpty && city != shortName) city,
      if (state != null && state.isNotEmpty && state != shortName) state,
      if (country != null && country.isNotEmpty && country != shortName)
        country,
    ];
    final area = areaParts.take(3).join(', ');
    final display = [shortName, if (area.isNotEmpty) area].join(', ');

    return PlaceSearchCandidate(
      displayName: display,
      shortName: shortName,
      areaSummary: area.isNotEmpty ? area : display,
      latitude: lat,
      longitude: lon,
    );
  }

  static Future<List<PlaceSearchCandidate>> _nominatimSearch(
    String query, {
    double? biasLat,
    double? biasLon,
    required int limit,
  }) async {
    final params = <String, String>{
      'q': query,
      'format': 'jsonv2',
      'limit': '$limit',
      'addressdetails': '1',
      if (biasLat != null && biasLon != null)
        'viewbox':
            '${(biasLon - 0.6).toStringAsFixed(3)},${(biasLat + 0.6).toStringAsFixed(3)},${(biasLon + 0.6).toStringAsFixed(3)},${(biasLat - 0.6).toStringAsFixed(3)}',
    };
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', params);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return const [];
      }
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! List) return const [];

      final results = <PlaceSearchCandidate>[];
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final lat = double.tryParse(raw['lat']?.toString() ?? '');
        final lon = double.tryParse(raw['lon']?.toString() ?? '');
        final display = (raw['display_name'] as String?)?.trim() ?? '';
        if (lat == null || lon == null || display.isEmpty) continue;

        final parts = display
            .split(',')
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty)
            .toList();
        final shortName =
            ((raw['name'] as String?)?.trim().isNotEmpty == true)
                ? (raw['name'] as String).trim()
                : (parts.isNotEmpty ? parts.first : query);
        final area =
            parts.length > 1 ? parts.skip(1).take(3).join(', ') : display;

        results.add(
          PlaceSearchCandidate(
            displayName: display,
            shortName: shortName,
            areaSummary: area,
            latitude: lat,
            longitude: lon,
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    } finally {
      client.close();
    }
  }

  static Future<PlaceSearchCandidate?> _nominatimReverse(
    double latitude,
    double longitude,
  ) async {
    final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
      'lat': latitude.toStringAsFixed(6),
      'lon': longitude.toStringAsFixed(6),
      'format': 'jsonv2',
      'addressdetails': '1',
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = await utf8.decodeStream(res);
      final raw = jsonDecode(body);
      if (raw is! Map) return null;

      final display = (raw['display_name'] as String?)?.trim() ?? '';
      final nameField = (raw['name'] as String?)?.trim();
      final parts = display
          .split(',')
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      final shortName = (nameField != null && nameField.isNotEmpty)
          ? nameField
          : (parts.isNotEmpty ? parts.first : 'Pinned Stop');
      final area =
          parts.length > 1 ? parts.skip(1).take(3).join(', ') : display;

      return PlaceSearchCandidate(
        displayName: display.isNotEmpty ? display : shortName,
        shortName: shortName,
        areaSummary: area.isNotEmpty ? area : 'Dropped map pin',
        latitude: latitude,
        longitude: longitude,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
