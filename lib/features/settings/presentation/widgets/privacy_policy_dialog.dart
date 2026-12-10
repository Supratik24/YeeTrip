import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/app_logger.dart';

/// Displays the bundled [PRIVACY.md] document inside Settings.
class PrivacyPolicyDialog extends StatelessWidget {
  const PrivacyPolicyDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const PrivacyPolicyDialog(),
    );
  }

  static const String _fallbackPolicySummary =
      'YeeTrip stores trips locally on-device by default.\n\n'
      '• Contacts: Read only when you open the contact picker to add travelers.\n'
      '• Camera: Used only for receipt scans, trip covers/gallery, and QR sync.\n'
      '• Notifications: Used strictly for local trip and budget reminders.\n'
      '• Notification Listener (Labs): Off by default; parses payment alerts locally on-device only when enabled.\n'
      '• Gemini Receipt Scanning: On-Device OCR is offline; Gemini Vision AI sends a receipt image via Firebase AI only when selected.\n'
      '• Cloud Sync: Optional Firebase Auth & Realtime Database sync when you choose to sync a trip.';

  Future<String> _loadPolicyText() async {
    try {
      return await rootBundle.loadString('PRIVACY.md');
    } catch (e, st) {
      AppLogger.logError('Falling back to embedded privacy summary', e, st);
      return _fallbackPolicySummary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('privacy_policy_dialog'),
      title: const Text('Privacy Policy'),
      content: SizedBox(
        width: 440,
        child: FutureBuilder<String>(
          future: _loadPolicyText(),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            return SingleChildScrollView(
              child: SelectableText(
                snapshot.data!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            );
          },
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
