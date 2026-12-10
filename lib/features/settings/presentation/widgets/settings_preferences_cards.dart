import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/locale_provider.dart';
import '../../../../core/money.dart';
import '../../../../core/notifications/notification_providers.dart';
import '../../../../core/theme_provider.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../trips/domain/trip_model.dart';

class SettingsNotificationsCard extends ConsumerWidget {
  final TripWithDetails trip;

  const SettingsNotificationsCard({
    super.key,
    required this.trip,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final prefs = ref.watch(notificationPreferencesProvider);
    final notifier = ref.read(notificationPreferencesProvider.notifier);

    return Card(
      key: const Key('notifications_settings_card'),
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
                  Icons.notifications_active_outlined,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Notifications & Reminders',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Local offline alerts for trip starts, budget limits, and unsettled debts.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Trip start reminders'),
              subtitle: const Text('1 day before departure'),
              value: prefs.tripStartReminders,
              onChanged: (v) => notifier.updatePreferences(
                prefs.copyWith(tripStartReminders: v),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Budget burn alerts'),
              subtitle: const Text('Alert at 80% and 100% spend'),
              value: prefs.budgetBurnAlerts,
              onChanged: (v) => notifier.updatePreferences(
                prefs.copyWith(budgetBurnAlerts: v),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Settlement reminders'),
              subtitle: const Text('Remind about unsettled balances'),
              value: prefs.settlementReminders,
              onChanged: (v) => notifier.updatePreferences(
                prefs.copyWith(settlementReminders: v),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('test_notification_btn'),
                onPressed: () async {
                  await ref
                      .read(tripNotificationServiceProvider)
                      .sendInstantAlert(
                        title: 'YeeTrip Reminder • ${trip.name}',
                        body:
                            'Budget ${Money.formatAmount(trip.remainingBudgetPaise.abs(), currencyCode: trip.currency)} ${trip.remainingBudgetPaise < 0 ? "over" : "left"} • ${trip.days} days',
                      );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Notification reminder triggered!'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.notifications_outlined, size: 18),
                label: const Text('Send test notification'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsLanguageCard extends ConsumerWidget {
  const SettingsLanguageCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final activeLocale = ref.watch(appLocaleProvider);

    return Card(
      key: const Key('language_card'),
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
                Icon(Icons.language, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n?.language ?? 'Language',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              l10n?.languageSubtitle ??
                  'Select your preferred display language',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                key: const Key('language_segmented_button'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment<String>(
                    value: 'en',
                    label: Text(l10n?.english ?? 'English'),
                  ),
                  ButtonSegment<String>(
                    value: 'hi',
                    label: Text(l10n?.hindi ?? 'हिन्दी (Hindi)'),
                  ),
                ],
                selected: {
                  activeLocale?.languageCode == 'hi' ? 'hi' : 'en',
                },
                onSelectionChanged: (selectedSet) {
                  final selectedCode = selectedSet.first;
                  ref.read(appLocaleProvider.notifier).setLanguage(
                        selectedCode == 'hi'
                            ? AppLanguage.hindi
                            : AppLanguage.english,
                      );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsAppearanceCard extends ConsumerWidget {
  const SettingsAppearanceCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final themeMode = ref.watch(appThemeModeProvider);

    return Card(
      key: const Key('appearance_settings_card'),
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
                Icon(Icons.dark_mode_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Appearance',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Choose System, Light, or Dark mode independently of your phone settings.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                key: const Key('theme_mode_segmented_button'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto_outlined, size: 16),
                    label: Text('System'),
                  ),
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined, size: 16),
                    label: Text('Light'),
                  ),
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined, size: 16),
                    label: Text('Dark'),
                  ),
                ],
                selected: {themeMode},
                onSelectionChanged: (selectedSet) {
                  ref
                      .read(appThemeModeProvider.notifier)
                      .setThemeMode(selectedSet.first);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
