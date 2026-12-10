import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/money.dart';
import '../../../../core/services/home_widget_service.dart';
import '../../../../core/services/payment_listener_provider.dart';
import '../../../trips/domain/trip_model.dart';

class SettingsHomeWidgetCard extends ConsumerWidget {
  final TripWithDetails trip;

  const SettingsHomeWidgetCard({
    super.key,
    required this.trip,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final snapshot = HomeWidgetSnapshot.fromTrip(trip);

    return Card(
      key: const Key('home_widget_settings_card'),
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
                Icon(Icons.widgets_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Android Home Screen Widget',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Pin a live trip card on your Android home screen showing burn progress and days left.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Pinned: ${snapshot.tripName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(snapshot.daysLeftLabel),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${snapshot.spentFormatted} / ${snapshot.budgetFormatted} • ${snapshot.statusLabel}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (snapshot.percentUsed / 100.0).clamp(0.0, 1.0),
                      minHeight: 7,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: const Key('pin_home_widget_btn'),
                onPressed: () async {
                  final client = ref.read(homeWidgetClientProvider);
                  await client.updateWidget(snapshot);
                  final pinned = await client.requestPinWidget();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          pinned
                              ? 'Home widget updated! Confirm pin on your Android launcher.'
                              : 'Synced widget data! Long-press home screen → Widgets → YeeTrip on Android.',
                        ),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.push_pin_outlined, size: 18),
                label: const Text('Sync & Pin Home Widget'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsPaymentAutoLogCard extends ConsumerWidget {
  const SettingsPaymentAutoLogCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final pendingCount = ref.watch(detectedPaymentsProvider).length;

    return Card(
      key: const Key('payment_autolog_settings_card'),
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
                Icon(
                  Icons.notifications_paused_outlined,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'GPay / UPI / Apple Pay Auto-Log',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (pendingCount > 0)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('$pendingCount ready'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Detects outgoing GPay, PhonePe, Paytm, or Wallet payment notifications/SMS and suggests 1-tap expense entries.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('open_notif_listener_settings_btn'),
                    onPressed: () => ref
                        .read(paymentListenerServiceProvider)
                        .openNotificationListenerSettings(),
                    icon: const Icon(
                      Icons.admin_panel_settings_outlined,
                      size: 18,
                    ),
                    label: const Text('Notification Access'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const Key('simulate_payment_alert_btn'),
                    onPressed: () async {
                      final ev = await ref
                          .read(detectedPaymentsProvider.notifier)
                          .ingestNotificationText(
                            title: 'Google Pay',
                            body:
                                'Paid ₹450.00 to Curlies Beach Shack using HDFC Bank',
                            packageName:
                                'com.google.android.apps.nbu.paisa.user',
                          );
                      if (context.mounted && ev != null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Detected ${ev.appName}: ${Money.formatAmount(ev.amountPaise, currencyCode: ev.currencyCode)} to ${ev.merchant} — check Expenses tab!',
                            ),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.bolt, size: 18),
                    label: const Text('Test Alert'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
