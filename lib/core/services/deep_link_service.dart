import 'package:flutter/services.dart';

/// Bridges Android initial/warm file-open intents (`.yeetrip` / `.json`) and
/// custom `yeetrip://` URIs into the Flutter router.
class DeepLinkService {
  DeepLinkService._();

  static const MethodChannel _channel = MethodChannel(
    'com.yeetrip.yeetrip/deep_link',
  );

  static void listen({
    required void Function(String invitePayload) onInvite,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onInviteReceived') {
        final raw = call.arguments as String?;
        if (raw != null && raw.trim().isNotEmpty) {
          onInvite(raw.trim());
        }
      }
    });

    consumeInitialInvite().then((initial) {
      if (initial != null && initial.trim().isNotEmpty) {
        onInvite(initial.trim());
      }
    });
  }

  static Future<String?> consumeInitialInvite() async {
    try {
      return await _channel.invokeMethod<String>('consumeInitialInvite');
    } catch (_) {
      return null;
    }
  }
}
