import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Available real-world map tile styles (zero API key required).
enum MapTileStyle {
  voyager(
    'Street',
    'https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
    ['a', 'b', 'c', 'd'],
  ),
  esriStreet(
    'Classic',
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}',
    <String>[],
  ),
  satellite(
    'Satellite',
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
    <String>[],
  ),
  osm(
    'OpenStreetMap',
    'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    <String>[],
  ),
  dark(
    'Dark',
    'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png',
    ['a', 'b', 'c', 'd'],
  );

  final String label;
  final String urlTemplate;
  final List<String> subdomains;

  const MapTileStyle(this.label, this.urlTemplate, this.subdomains);
}

/// 1x1 transparent PNG fallback so offline tiles or headless widget tests never
/// throw unhandled [NetworkImageLoadException]s.
final Uint8List _transparentPngBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// Disk-cached + network [TileProvider] sending compliant headers and caching
/// valid PNG/JPEG tile images locally for smooth offline panning.
class CachedMapTileProvider extends TileProvider {
  final MapTileStyle style;

  CachedMapTileProvider({
    required this.style,
    super.headers,
  });

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final url = getTileUrl(coordinates, options);
    return _CachedTileImageProvider(
      url: url,
      cacheKey:
          '${style.name}/${coordinates.z}_${coordinates.x}_${coordinates.y}.tile',
      userAgent:
          headers['User-Agent'] ?? 'YeeTripApp/1.0 (https://yeetrip.local)',
    );
  }
}

class _CachedTileImageProvider extends ImageProvider<_CachedTileImageProvider> {
  final String url;
  final String cacheKey;
  final String userAgent;

  const _CachedTileImageProvider({
    required this.url,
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
      cacheFile = File(p.join(docsDir.path, 'yeetrip_map_tiles', key.cacheKey));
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

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(key.url));
      req.headers.set('User-Agent', key.userAgent);
      req.headers.set('Accept', 'image/png,image/jpeg,image/*;q=0.9');
      final res = await req.close();
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in res) {
          builder.add(chunk);
        }
        final bytes = builder.takeBytes();
        if (bytes.length > 100 && _looksLikeImage(bytes)) {
          if (cacheFile != null) {
            try {
              await cacheFile.parent.create(recursive: true);
              await cacheFile.writeAsBytes(bytes, flush: false);
            } catch (_) {}
          }
          final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
          return await decode(buffer);
        }
      }
    } catch (_) {
      // Offline or test environment: fall through cleanly to transparent tile
    } finally {
      client.close();
    }

    final fallback =
        await ui.ImmutableBuffer.fromUint8List(_transparentPngBytes);
    return decode(fallback);
  }

  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // PNG magic or JPEG magic or WebP magic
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
        other.cacheKey == cacheKey;
  }

  @override
  int get hashCode => Object.hash(url, cacheKey);
}
