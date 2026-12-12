import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/labs_provider.dart';
import '../../../../core/services/payment_listener_provider.dart';

class SettingsLabsCard extends ConsumerWidget {
  const SettingsLabsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final labsEnabled = ref.watch(labsEnabledProvider);

    return Card(
      key: const Key('labs_settings_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.science_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Labs',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Try experimental features (hidden by default): Spending Streaks, Spending Velocity Predictor, Payment Notification Listener, and Photo Gallery.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            SwitchListTile.adaptive(
              key: const Key('labs_toggle_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable experimental features'),
              subtitle: Text(
                labsEnabled
                    ? 'Experimental tools are visible across your trip'
                    : 'Off by default for a focused experience',
              ),
              value: labsEnabled,
              onChanged: (v) {
                unawaited(ref.read(labsEnabledProvider.notifier).setEnabled(v));
                if (!v) {
                  unawaited(
                    ref
                        .read(paymentListenerServiceProvider)
                        .setNativeListeningEnabled(false),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}
