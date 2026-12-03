import 'dart:convert';
import 'dart:io';

/// Single place suggestion resolved from OpenStreetMap Nominatim (no API key).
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

/// Optional online place-by-name search via OpenStreetMap Nominatim so travelers
/// never need to manually know latitude or longitude coordinates.
class PlaceLookupService {
  PlaceLookupService._();

  static Future<List<PlaceSearchCandidate>> searchPlaces(
    String query, {
    String? nearCity,
    int limit = 5,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];

    final fullQuery = (nearCity != null &&
            nearCity.trim().isNotEmpty &&
            !cleanQuery.toLowerCase().contains(nearCity.trim().toLowerCase()))
        ? '$cleanQuery, ${nearCity.trim()}'
        : cleanQuery;

    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': fullQuery,
      'format': 'jsonv2',
      'limit': '$limit',
      'addressdetails': '1',
    });

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', 'YeeTripApp/1.0');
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
                : (parts.isNotEmpty ? parts.first : cleanQuery);
        final area = parts.length > 1
            ? parts.skip(1).take(3).join(', ')
            : display;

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
}
