import 'dart:convert';
import 'dart:io';

import 'package:latlong2/latlong.dart';

import 'map_api_config.dart';

/// Single place suggestion resolved from Geoapify (primary) or OpenStreetMap
/// (Photon + Nominatim fallback).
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

/// Real street/highway route result from Geoapify Routing API (or OSRM fallback).
class RoadRouteResult {
  final List<LatLng> points;
  final double totalDistanceKm;
  final int durationMinutes;
  final List<double> legDistancesKm;
  final List<int> legDurationsMinutes;

  const RoadRouteResult({
    required this.points,
    required this.totalDistanceKm,
    required this.durationMinutes,
    this.legDistancesKm = const [],
    this.legDurationsMinutes = const [],
  });
}

/// Geocoding, autocomplete, reverse-geocoding, and turn-by-turn road routing
/// service powered by Geoapify (with zero-key Photon/Nominatim/OSRM fallback).
class PlaceLookupService {
  PlaceLookupService._();

  static const String _userAgent = 'YeeTripApp/1.0 (https://yeetrip.local)';

  static String? _resolveKey(String? overrideKey) {
    final override = overrideKey?.trim();
    if (override != null && override.isNotEmpty) return override;
    return MapApiConfig.geoapifyApiKey;
  }

  /// Strips generic trip title words ("Goa Trip 2026" -> "Goa") so geocoders
  /// scope searches to the actual city/region without noisy false misses.
  static String? sanitizeCityHint(String? raw) {
    if (raw == null) return null;
    final cleaned = raw
        .replaceAll(
          RegExp(
            r'\b(trip|tour|vacation|holiday|circuit|getaway|diaries|plan|itinerary|20\d{2})\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'[\s•\-_|]+'), ' ')
        .trim();
    return cleaned.length >= 2 ? cleaned : null;
  }

  /// Searches places matching [query], scoped with [nearCity] and biased
  /// around ([biasLat], [biasLon]) when available.
  static Future<List<PlaceSearchCandidate>> searchPlaces(
    String query, {
    String? nearCity,
    double? biasLat,
    double? biasLon,
    int limit = 6,
    bool autocomplete = true,
    String? apiKey,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];

    final cleanCity = sanitizeCityHint(nearCity);
    final hasNear = cleanCity != null &&
        !cleanQuery.toLowerCase().contains(cleanCity.toLowerCase());
    final scopedQuery = hasNear ? '$cleanQuery, $cleanCity' : cleanQuery;

    final geoKey = _resolveKey(apiKey);
    if (geoKey != null) {
      var geoResults = await _geoapifySearch(
        scopedQuery,
        apiKey: geoKey,
        autocomplete: autocomplete,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: limit,
      );
      if (geoResults.isEmpty && hasNear) {
        geoResults = await _geoapifySearch(
          cleanQuery,
          apiKey: geoKey,
          autocomplete: autocomplete,
          biasLat: biasLat,
          biasLon: biasLon,
          limit: limit,
        );
      }
      if (geoResults.isNotEmpty) return geoResults;
    }

    // Fallback 1: Komoot Photon
    var photonResults = await _photonSearch(
      scopedQuery,
      biasLat: biasLat,
      biasLon: biasLon,
      limit: limit,
    );
    if (photonResults.isEmpty && hasNear) {
      photonResults = await _photonSearch(
        cleanQuery,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: limit,
      );
    }
    if (photonResults.isNotEmpty) return photonResults;

    // Fallback 2: OpenStreetMap Nominatim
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

  /// Resolves the best real-world coordinate match quickly without redundant
  /// duplicate hint calls.
  static Future<PlaceSearchCandidate?> geocodeBestMatch(
    String name, {
    String? areaHint,
    String? destinationHint,
    double? biasLat,
    double? biasLon,
    String? apiKey,
  }) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return null;

    final cleanArea = sanitizeCityHint(areaHint);
    final cleanDest = sanitizeCityHint(destinationHint);

    // Choose single best city/area hint (avoid querying the exact same hint twice)
    final primaryHint = (cleanArea != null &&
            cleanArea.toLowerCase() != cleanDest?.toLowerCase())
        ? cleanArea
        : cleanDest;

    if (primaryHint != null) {
      final matches = await searchPlaces(
        cleanName,
        nearCity: primaryHint,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: 1,
        autocomplete: false,
        apiKey: apiKey,
      );
      if (matches.isNotEmpty) return matches.first;
    }

    // Try destinationHint only if it differs meaningfully from areaHint
    if (cleanDest != null &&
        primaryHint != null &&
        cleanDest.toLowerCase() != primaryHint.toLowerCase()) {
      final destMatches = await searchPlaces(
        cleanName,
        nearCity: cleanDest,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: 1,
        autocomplete: false,
        apiKey: apiKey,
      );
      if (destMatches.isNotEmpty) return destMatches.first;
    }

    if (primaryHint == null) {
      final direct = await searchPlaces(
        cleanName,
        biasLat: biasLat,
        biasLon: biasLon,
        limit: 1,
        autocomplete: false,
        apiKey: apiKey,
      );
      if (direct.isNotEmpty) return direct.first;
    }

    return null;
  }

  /// Reverse-geocodes tapped map coordinates into a place name & area.
  static Future<PlaceSearchCandidate?> reverseGeocode(
    double latitude,
    double longitude, {
    String? apiKey,
  }) async {
    final geoKey = _resolveKey(apiKey);
    if (geoKey != null) {
      final geo = await _geoapifyReverse(latitude, longitude, apiKey: geoKey);
      if (geo != null) return geo;
    }
    final photon = await _photonReverse(latitude, longitude);
    if (photon != null) return photon;
    return _nominatimReverse(latitude, longitude);
  }

  /// Fetches real street/highway routing geometry, per-leg distance & ETA
  /// via Geoapify Routing API (primary) or OSRM (fallback).
  static Future<RoadRouteResult?> fetchRoadRoute(
    List<LatLng> waypoints, {
    String? apiKey,
  }) async {
    if (waypoints.length < 2) return null;
    final geoKey = _resolveKey(apiKey);
    if (geoKey != null) {
      final geoRoute = await _geoapifyRoute(waypoints, apiKey: geoKey);
      if (geoRoute != null) return geoRoute;
    }
    return _osrmRoute(waypoints);
  }

  // ---------------------------------------------------------------------------
  // Geoapify Endpoints
  // ---------------------------------------------------------------------------

  static Future<List<PlaceSearchCandidate>> _geoapifySearch(
    String query, {
    required String apiKey,
    required bool autocomplete,
    double? biasLat,
    double? biasLon,
    required int limit,
  }) async {
    final params = <String, String>{
      'text': query,
      'limit': '$limit',
      'lang': 'en',
      'apiKey': apiKey,
      if (biasLat != null && biasLon != null)
        'bias':
            'proximity:${biasLon.toStringAsFixed(5)},${biasLat.toStringAsFixed(5)}',
    };
    final path =
        autocomplete ? '/v1/geocode/autocomplete' : '/v1/geocode/search';
    final uri = Uri.https('api.geoapify.com', path, params);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 7));
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return const [];
      final features = decoded['features'];
      if (features is! List) return const [];

      final results = <PlaceSearchCandidate>[];
      for (final f in features) {
        final cand = _candidateFromGeoapifyFeature(f, fallbackName: query);
        if (cand != null) results.add(cand);
      }
      return results;
    } catch (_) {
      return const [];
    } finally {
      client.close();
    }
  }

  static Future<PlaceSearchCandidate?> _geoapifyReverse(
    double lat,
    double lon, {
    required String apiKey,
  }) async {
    final uri = Uri.https('api.geoapify.com', '/v1/geocode/reverse', {
      'lat': lat.toStringAsFixed(6),
      'lon': lon.toStringAsFixed(6),
      'lang': 'en',
      'apiKey': apiKey,
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final features = decoded['features'];
      if (features is! List || features.isEmpty) return null;
      return _candidateFromGeoapifyFeature(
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

  static PlaceSearchCandidate? _candidateFromGeoapifyFeature(
    dynamic feature, {
    String fallbackName = 'Pinned Stop',
    double? overrideLat,
    double? overrideLon,
  }) {
    if (feature is! Map) return null;
    final props = feature['properties'];
    final geom = feature['geometry'];
    if (props is! Map) return null;

    double? lat = overrideLat ?? (props['lat'] as num?)?.toDouble();
    double? lon = overrideLon ?? (props['lon'] as num?)?.toDouble();
    if ((lat == null || lon == null) && geom is Map) {
      final coords = geom['coordinates'];
      if (coords is List && coords.length >= 2) {
        lon ??= (coords[0] as num?)?.toDouble();
        lat ??= (coords[1] as num?)?.toDouble();
      }
    }
    if (lat == null || lon == null) return null;

    final name = (props['name'] as String?)?.trim();
    final line1 = (props['address_line1'] as String?)?.trim();
    final line2 = (props['address_line2'] as String?)?.trim();
    final formatted = (props['formatted'] as String?)?.trim();
    final suburb = (props['suburb'] as String?)?.trim();
    final city = (props['city'] as String?)?.trim() ??
        (props['town'] as String?)?.trim() ??
        (props['village'] as String?)?.trim();

    final shortName = (name != null && name.isNotEmpty)
        ? name
        : (line1 != null && line1.isNotEmpty)
            ? line1
            : (suburb ?? city ?? fallbackName);

    final summaryParts = <String>[
      if (line1 != null &&
          line1.isNotEmpty &&
          line1.toLowerCase() != shortName.toLowerCase())
        line1,
      if (line2 != null &&
          line2.isNotEmpty &&
          line2.toLowerCase() != shortName.toLowerCase())
        line2,
    ];
    final area = summaryParts.isNotEmpty
        ? summaryParts.join(', ')
        : (formatted ?? shortName);

    return PlaceSearchCandidate(
      displayName: (formatted != null && formatted.isNotEmpty)
          ? formatted
          : '$shortName, $area',
      shortName: shortName,
      areaSummary: area,
      latitude: lat,
      longitude: lon,
    );
  }

  static Future<RoadRouteResult?> _geoapifyRoute(
    List<LatLng> waypoints, {
    required String apiKey,
  }) async {
    final capped = waypoints.take(20).toList();
    final waypointsStr = capped
        .map(
          (p) =>
              '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}',
        )
        .join('|');

    final uri = Uri.https('api.geoapify.com', '/v1/routing', {
      'waypoints': waypointsStr,
      'mode': 'drive',
      'apiKey': apiKey,
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 8));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = await utf8.decodeStream(res);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final features = decoded['features'];
      if (features is! List || features.isEmpty) return null;
      final primary = features.first as Map;
      final props = primary['properties'] as Map? ?? const {};
      final geom = primary['geometry'] as Map?;
      if (geom == null) return null;

      final distanceMeters = (props['distance'] as num?)?.toDouble() ?? 0.0;
      final durationSeconds = (props['time'] as num?)?.toDouble() ?? 0.0;
      final legsRaw = props['legs'];
      final legDistancesKm = <double>[];
      final legDurationsMinutes = <int>[];
      if (legsRaw is List) {
        for (final leg in legsRaw) {
          if (leg is Map) {
            final d = (leg['distance'] as num?)?.toDouble() ?? 0.0;
            final t = (leg['time'] as num?)?.toDouble() ?? 0.0;
            legDistancesKm.add(d / 1000.0);
            legDurationsMinutes.add((t / 60.0).round());
          }
        }
      }

      final geomType = geom['type'] as String?;
      final rawCoords = geom['coordinates'];
      final points = <LatLng>[];
      if (geomType == 'MultiLineString' && rawCoords is List) {
        for (final segment in rawCoords) {
          if (segment is List) {
            for (final c in segment) {
              if (c is List && c.length >= 2) {
                points.add(
                  LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
                );
              }
            }
          }
        }
      } else if (geomType == 'LineString' && rawCoords is List) {
        for (final c in rawCoords) {
          if (c is List && c.length >= 2) {
            points.add(
              LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
            );
          }
        }
      }

      if (points.length < 2) return null;

      return RoadRouteResult(
        points: points,
        totalDistanceKm: distanceMeters / 1000.0,
        durationMinutes: (durationSeconds / 60.0).round(),
        legDistancesKm: legDistancesKm,
        legDurationsMinutes: legDurationsMinutes,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  // ---------------------------------------------------------------------------
  // Zero-Key OpenStreetMap / OSRM Fallbacks
  // ---------------------------------------------------------------------------

  static Future<RoadRouteResult?> _osrmRoute(List<LatLng> waypoints) async {
    final capped = waypoints.take(25).toList();
    final coordsStr = capped
        .map(
          (p) =>
              '${p.longitude.toStringAsFixed(5)},${p.latitude.toStringAsFixed(5)}',
        )
        .join(';');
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
      final res = await req.close().timeout(const Duration(seconds: 9));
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

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', _userAgent);
      req.headers.set('Accept', 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 6));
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
      final res = await req.close().timeout(const Duration(seconds: 6));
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
      final res = await req.close().timeout(const Duration(seconds: 7));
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
      final res = await req.close().timeout(const Duration(seconds: 7));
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
