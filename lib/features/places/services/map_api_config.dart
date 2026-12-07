import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds Geoapify API configuration with `--dart-define=GEOAPIFY_API_KEY=...`
/// support and optional runtime override persisted in [SharedPreferences].
class MapApiConfig {
  MapApiConfig._();

  /// Override at build time with `--dart-define=GEOAPIFY_API_KEY=<key>`.
  static const String envGeoapifyApiKey = String.fromEnvironment(
    'GEOAPIFY_API_KEY',
    defaultValue: '7b1ab7de70e54c12ac0c3961e08194cf',
  );

  static String? _runtimeOverride;

  /// Active Geoapify API key (`null` if cleared or disabled).
  static String? get geoapifyApiKey {
    final runtime = _runtimeOverride?.trim();
    if (runtime != null && runtime.isNotEmpty) return runtime;
    final env = envGeoapifyApiKey.trim();
    return env.isNotEmpty ? env : null;
  }

  static void setRuntimeOverride(String? key) {
    final trimmed = key?.trim();
    _runtimeOverride = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }
}

/// Persistent Riverpod notifier for user-editable Geoapify API key.
class MapApiKeyNotifier extends Notifier<String?> {
  static const String prefsKey = 'yeetrip_geoapify_api_key';
  bool _loaded = false;

  @override
  String? build() {
    if (!_loaded) {
      _loaded = true;
      _loadAsync();
    }
    return MapApiConfig.geoapifyApiKey;
  }

  Future<void> _loadAsync() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(prefsKey)?.trim();
      if (!ref.mounted) return;
      if (saved != null && saved.isNotEmpty) {
        MapApiConfig.setRuntimeOverride(saved);
        state = saved;
      }
    } catch (_) {}
  }

  Future<void> setKey(String? key) async {
    final normalized = key?.trim();
    MapApiConfig.setRuntimeOverride(normalized);
    state = MapApiConfig.geoapifyApiKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (normalized == null || normalized.isEmpty) {
        await prefs.remove(prefsKey);
      } else {
        await prefs.setString(prefsKey, normalized);
      }
    } catch (_) {}
  }
}

/// Riverpod provider exposing the active Geoapify API key.
final geoapifyApiKeyProvider = NotifierProvider<MapApiKeyNotifier, String?>(
  MapApiKeyNotifier.new,
);
