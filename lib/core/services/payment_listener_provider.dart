import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_logger.dart';
import '../labs_provider.dart';
import 'payment_notification_parser.dart';

/// Native Android bridge & persistent inbox for auto-detected payment notifications.
class PaymentListenerService {
  static const _channel = MethodChannel('com.yeetrip.yeetrip/payment_listener');
  static const _prefsKey = 'yeetrip_detected_payments';
  static const _enabledKey = 'yeetrip_payment_autolog_enabled';

  Future<bool> isListenerPermissionGranted() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final granted =
          await _channel.invokeMethod<bool>('isNotificationListenerEnabled');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openNotificationListenerSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('openNotificationListenerSettings');
    } catch (e, st) {
      AppLogger.logError('Failed to open notification listener settings', e, st);
    }
  }

  Future<void> setNativeListeningEnabled(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledKey, enabled);
    } catch (e, st) {
      AppLogger.logError('Failed to persist payment auto-log setting', e, st);
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _channel.invokeMethod<void>('setAutoLogEnabled', enabled);
      } catch (e, st) {
        AppLogger.logError('Failed to update native auto-log setting', e, st);
      }
    }
  }

  Future<bool> isAutoLogEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_enabledKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<List<DetectedPaymentEvent>> pullNativePendingEvents() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const [];
    }
    try {
      final rawList =
          await _channel.invokeMethod<List<dynamic>>('consumePendingPayments');
      if (rawList == null || rawList.isEmpty) return const [];
      final parsed = <DetectedPaymentEvent>[];
      for (final entry in rawList) {
        if (entry is Map) {
          final event = PaymentNotificationParser.parse(
            title: (entry['title'] ?? '').toString(),
            body: (entry['text'] ?? '').toString(),
            packageName: entry['packageName']?.toString(),
          );
          if (event != null) parsed.add(event);
        }
      }
      return parsed;
    } catch (_) {
      return const [];
    }
  }

  Future<List<DetectedPaymentEvent>> loadSavedEvents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => DetectedPaymentEvent.fromJson(Map<String, dynamic>.from(m)))
          .where((e) => e.amountPaise > 0)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveEvents(List<DetectedPaymentEvent> events) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(events.take(20).map((e) => e.toJson()).toList()),
      );
    } catch (e, st) {
      AppLogger.logError('Failed to save detected payment events', e, st);
    }
  }
}

class DetectedPaymentsNotifier extends Notifier<List<DetectedPaymentEvent>> {
  bool _loaded = false;

  @override
  List<DetectedPaymentEvent> build() {
    ref.listen<bool>(labsEnabledProvider, (prev, next) {
      if (next && prev == false) {
        unawaited(syncFromNative());
      }
    });
    if (!_loaded) {
      _loaded = true;
      unawaited(_loadAsync());
    }
    return const [];
  }

  Future<bool> _isLabsActive() async {
    if (ref.read(labsEnabledProvider)) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(LabsEnabledNotifier.prefsKey) ?? false;
    } catch (e, st) {
      AppLogger.logError(
        'Failed to read Labs flag for payment listener',
        e,
        st,
      );
      return false;
    }
  }

  Future<void> _loadAsync() async {
    final service = ref.read(paymentListenerServiceProvider);
    final saved = await service.loadSavedEvents();
    final labsActive = await _isLabsActive();
    final native = labsActive
        ? await service.pullNativePendingEvents()
        : const <DetectedPaymentEvent>[];
    if (!ref.mounted) return;
    if (native.isNotEmpty) {
      final merged = [...native, ...saved];
      state = merged;
      await service.saveEvents(merged);
    } else if (saved.isNotEmpty) {
      state = saved;
    }
  }

  /// Syncs any newly queued Android payment notifications into state when Labs is active.
  Future<int> syncFromNative() async {
    if (!await _isLabsActive()) return 0;
    final service = ref.read(paymentListenerServiceProvider);
    final native = await service.pullNativePendingEvents();
    if (!ref.mounted || native.isEmpty) return 0;
    final merged = [...native, ...state];
    state = merged;
    await service.saveEvents(merged);
    return native.length;
  }

  /// Parses notification or SMS text and queues a suggestion if a valid payment is found.
  Future<DetectedPaymentEvent?> ingestNotificationText({
    String title = 'Google Pay',
    required String body,
    String? packageName,
  }) async {
    final event = PaymentNotificationParser.parse(
      title: title,
      body: body,
      packageName: packageName,
    );
    if (event == null) return null;
    final next = [event, ...state];
    state = next;
    await ref.read(paymentListenerServiceProvider).saveEvents(next);
    return event;
  }

  Future<void> dismiss(String id) async {
    final next = state.where((e) => e.id != id).toList();
    state = next;
    await ref.read(paymentListenerServiceProvider).saveEvents(next);
  }

  Future<void> clearAll() async {
    state = const [];
    await ref.read(paymentListenerServiceProvider).saveEvents(const []);
  }
}

final paymentListenerServiceProvider = Provider<PaymentListenerService>((ref) {
  return PaymentListenerService();
});

final detectedPaymentsProvider =
    NotifierProvider<DetectedPaymentsNotifier, List<DetectedPaymentEvent>>(
  DetectedPaymentsNotifier.new,
);
