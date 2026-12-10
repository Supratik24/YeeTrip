import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/app_logger.dart';

/// Available real-world map tile styles backed primarily by Geoapify high-speed
/// CDN tiles (for Street, Classic, Dark) and ArcGIS/OSM with automatic fallback.
enum MapTileStyle {
  voyager('Street'),
  esriStreet('Classic'),
  satellite('Satellite'),
  osm('OpenStreetMap'),
  dark('Dark');

  final String label;

  const MapTileStyle(this.label);

  bool isRetinaCapable(String? apiKey) {
    final hasKey = apiKey != null && apiKey.trim().isNotEmpty;
    if (!hasKey) return false;
    return this == MapTileStyle.voyager ||
        this == MapTileStyle.esriStreet ||
        this == MapTileStyle.dark;
  }

  String primaryUrlTemplate(String? apiKey) {
    final key = apiKey?.trim();
    final hasKey = key != null && key.isNotEmpty;
    switch (this) {
      case MapTileStyle.voyager:
        return hasKey
            ? 'https://maps.geoapify.com/v1/tile/osm-bright/{z}/{x}/{y}{r}.png?apiKey=$key'
            : 'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';
      case MapTileStyle.esriStreet:
        return hasKey
            ? 'https://maps.geoapify.com/v1/tile/osm-liberty/{z}/{x}/{y}{r}.png?apiKey=$key'
            : 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}';
      case MapTileStyle.satellite:
        return 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
      case MapTileStyle.osm:
        return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
      case MapTileStyle.dark:
        return hasKey
            ? 'https://maps.geoapify.com/v1/tile/dark-matter-purple-roads/{z}/{x}/{y}{r}.png?apiKey=$key'
            : 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png';
    }
  }

  String? fallbackUrlTemplate(String? apiKey) {
    final key = apiKey?.trim();
    final hasKey = key != null && key.isNotEmpty;
    switch (this) {
      case MapTileStyle.voyager:
        return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
      case MapTileStyle.esriStreet:
        return hasKey
            ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}'
            : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
      case MapTileStyle.satellite:
        return hasKey
            ? 'https://maps.geoapify.com/v1/tile/osm-bright/{z}/{x}/{y}.png?apiKey=$key'
            : null;
      case MapTileStyle.osm:
        return hasKey
            ? 'https://maps.geoapify.com/v1/tile/klokantech-basic/{z}/{x}/{y}.png?apiKey=$key'
            : null;
      case MapTileStyle.dark:
        return 'https://a.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png';
    }
  }

  List<String> subdomainsFor(String? apiKey) {
    final template = primaryUrlTemplate(apiKey);
    return template.contains('{s}')
        ? const ['a', 'b', 'c', 'd']
        : const <String>[];
  }
}

/// 1x1 transparent PNG fallback used ONLY inside headless `flutter_test`
/// so test bindings without network never throw uncaught load errors.
final Uint8List _transparentPngBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// Disk-cached + dual-fallback [TileProvider] that avoids poisoning Flutter's
/// [ImageCache] with blank fallback squares when a transient network error occurs.
class CachedMapTileProvider extends TileProvider {
  final MapTileStyle style;
  final String? geoapifyApiKey;

  CachedMapTileProvider({
    required this.style,
    this.geoapifyApiKey,
    super.headers,
  });

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final primaryUrl = getTileUrl(coordinates, options);
    final fallbackUrl = getTileFallbackUrl(coordinates, options);
    final isRetina = options.resolvedRetinaMode == RetinaMode.server;
    final hasKey =
        geoapifyApiKey != null && geoapifyApiKey!.trim().isNotEmpty;
    final sourceTag = hasKey ? 'geo' : 'free';
    final dpiTag = isRetina ? '2x' : '1x';

    return _CachedTileImageProvider(
      url: primaryUrl,
      fallbackUrl: fallbackUrl,
      cacheKey:
          '${style.name}_${sourceTag}_$dpiTag/${coordinates.z}_${coordinates.x}_${coordinates.y}.tile',
      userAgent:
          headers['User-Agent'] ?? 'YeeTripApp/1.0 (https://yeetrip.local)',
    );
  }
}

class _CachedTileImageProvider extends ImageProvider<_CachedTileImageProvider> {
  final String url;
  final String? fallbackUrl;
  final String cacheKey;
  final String userAgent;

  const _CachedTileImageProvider({
    required this.url,
    required this.fallbackUrl,
    required this.cacheKey,
    required this.userAgent,
  });

  @override
  Future<_CachedTileImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_CachedTileImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _CachedTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1.0,
    );
  }

  Future<ui.Codec> _loadAsync(
    _CachedTileImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    File? cacheFile;
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      cacheFile = File(p.join(docsDir.path, 'yeetrip_map_tiles_v2', key.cacheKey));
      if (await cacheFile.exists()) {
        final bytes = await cacheFile.readAsBytes();
        if (bytes.length > 100 && _looksLikeImage(bytes)) {
          final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
          return await decode(buffer);
        }
      }
    } catch (_) {
      cacheFile = null;
    }

    final candidates = <String>[
      key.url,
      if (key.fallbackUrl != null && key.fallbackUrl!.isNotEmpty)
        key.fallbackUrl!,
    ];

    Object? lastError;
    for (final targetUrl in candidates) {
      final bytes = await _fetchBytes(targetUrl, key.userAgent);
      if (bytes != null && bytes.length > 100 && _looksLikeImage(bytes)) {
        if (cacheFile != null) {
          try {
            await cacheFile.parent.create(recursive: true);
            await cacheFile.writeAsBytes(bytes, flush: false);
          } catch (e, st) {
            AppLogger.logError('Failed to write map tile cache file', e, st);
          }
        }
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        return await decode(buffer);
      }
      lastError ??= HttpException('Tile failed to load: $targetUrl');
    }

    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      final fallback =
          await ui.ImmutableBuffer.fromUint8List(_transparentPngBytes);
      return decode(fallback);
    }

    throw lastError ?? HttpException('Unable to load map tile: ${key.url}');
  }

  static Future<Uint8List?> _fetchBytes(String url, String userAgent) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', userAgent);
      req.headers.set('Accept', 'image/png,image/jpeg,image/webp,image/*;q=0.9');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in res) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 4) return false;
    final isPng = bytes[0] == 0x89 && bytes[1] == 0x50;
    final isJpg = bytes[0] == 0xFF && bytes[1] == 0xD8;
    final isWebP = bytes[0] == 0x52 && bytes[1] == 0x49;
    return isPng || isJpg || isWebP;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is _CachedTileImageProvider &&
        other.url == url &&
        other.fallbackUrl == fallbackUrl &&
        other.cacheKey == cacheKey;
  }

  @override
  int get hashCode => Object.hash(url, fallbackUrl, cacheKey);
}
