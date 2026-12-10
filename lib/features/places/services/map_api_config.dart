import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_logger.dart';

/// Holds Geoapify API configuration via `--dart-define-from-file=env.json`
/// (`--dart-define=GEOAPIFY_API_KEY=...`) and optional runtime override persisted
/// in [SharedPreferences].
class MapApiConfig {
  MapApiConfig._();

  /// Override at build/run time with `--dart-define-from-file=env.json`
  /// or `--dart-define=GEOAPIFY_API_KEY=<key>`.
  static const String envGeoapifyApiKey = String.fromEnvironment(
    'GEOAPIFY_API_KEY',
    defaultValue: '',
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
    } catch (e, st) {
      AppLogger.logError('Failed to load Geoapify API key override', e, st);
    }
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
    } catch (e, st) {
      AppLogger.logError('Failed to save Geoapify API key override', e, st);
    }
  }
}

/// Riverpod provider exposing the active Geoapify API key.
final geoapifyApiKeyProvider = NotifierProvider<MapApiKeyNotifier, String?>(
  MapApiKeyNotifier.new,
);
