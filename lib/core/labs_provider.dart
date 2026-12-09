import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';

/// Persists whether experimental "Labs" features are visible in the UI.
/// Defaults to `false` for release/production users.
class LabsEnabledNotifier extends Notifier<bool> {
  static const String prefsKey = 'yeetrip_labs_enabled';
  bool _loaded = false;

  @override
  bool build() {
    if (!_loaded) {
      _loaded = true;
      _loadAsync();
    }
    return false;
  }

  Future<void> _loadAsync() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(prefsKey);
      if (!ref.mounted) return;
      if (saved != null) {
        state = saved;
      }
    } catch (e, st) {
      // Safe fallback in isolated tests without SharedPreferences channel
      AppLogger.logError('Failed to load Labs setting', e, st);
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, enabled);
    } catch (e, st) {
      AppLogger.logError('Failed to save Labs setting', e, st);
    }
  }
}

/// Global provider controlling visibility of experimental Labs features.
final labsEnabledProvider = NotifierProvider<LabsEnabledNotifier, bool>(
  LabsEnabledNotifier.new,
);
