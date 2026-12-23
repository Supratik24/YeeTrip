import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/money.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../sync/presentation/widgets/cloud_sync_sheet.dart';
import '../../../trips/domain/trip_model.dart';
import '../../../trips/presentation/widgets/emergency_contacts_sheet.dart';

class SettingsTripSummaryCard extends StatelessWidget {
  final TripWithDetails trip;
  final int expenseCount;

  const SettingsTripSummaryCard({
    super.key,
    required this.trip,
    required this.expenseCount,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.flight_takeoff, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    trip.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  key: const Key('edit_trip_summary_btn'),
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  tooltip: l10n?.editTripDetails ?? 'Edit trip details',
                  onPressed: () => context.push('/trips/${trip.id}/edit'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _DetailRow(
              label: l10n?.totalBudget ?? 'Total budget',
              value:
                  '${Money.formatAmount(trip.totalBudgetPaise, currencyCode: trip.currency)} (${trip.currency})',
            ),
            const SizedBox(height: 6),
            _DetailRow(
              label: l10n?.duration ?? 'Duration',
              value:
                  '${trip.days} ${trip.days == 1 ? (l10n?.day ?? "day") : (l10n?.days ?? "days")}',
            ),
            const SizedBox(height: 6),
            _DetailRow(
              label: l10n?.travelers ?? 'Travelers',
              value:
                  '${trip.travelers.length} (${trip.travelers.map((t) => t.name).join(", ")})',
            ),
            const SizedBox(height: 6),
            _DetailRow(
              label: l10n?.loggedExpenses ?? 'Logged expenses',
              value: '$expenseCount ${l10n?.recorded ?? "recorded"}',
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('edit_trip_and_travelers_btn'),
                onPressed: () => context.push('/trips/${trip.id}/edit'),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(l10n?.editTripAndTravelers ?? 'Edit trip & travelers'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('settings_emergency_contacts_btn'),
                onPressed: () => EmergencyContactsSheet.show(context, trip: trip),
                icon: const Icon(Icons.contact_phone_outlined, size: 18),
                label: const Text('Group Contacts & Emergency Card'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class SettingsCloudSyncCard extends StatelessWidget {
  final TripWithDetails trip;

  const SettingsCloudSyncCard({
    super.key,
    required this.trip,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
      key: const Key('cloud_sync_card'),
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
                Icon(Icons.cloud_sync, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Cloud Sync & Collaboration',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Collaborate with group members via a 6-character Invite Code. Works offline with deterministic sync.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('open_cloud_sync_sheet_btn'),
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => CloudSyncSheet(trip: trip),
                ),
                icon: const Icon(Icons.share, size: 18),
                label: const Text('Manage Cloud Sync & Code'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
