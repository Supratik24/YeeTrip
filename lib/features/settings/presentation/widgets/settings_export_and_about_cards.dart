import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../dashboard/presentation/widgets/trip_share_card_sheet.dart';
import '../../../expenses/domain/expense_model.dart';
import '../../../trips/domain/trip_model.dart';
import 'privacy_policy_dialog.dart';

class SettingsDataExportCard extends StatelessWidget {
  final TripWithDetails trip;
  final List<ExpenseWithSplits> expenses;
  final bool isExporting;
  final bool isBackingUp;
  final VoidCallback onExportCsv;
  final VoidCallback onBackupJson;
  final VoidCallback onRestoreJson;
  final VoidCallback? onExportPdf;

  const SettingsDataExportCard({
    super.key,
    required this.trip,
    required this.expenses,
    required this.isExporting,
    required this.isBackingUp,
    required this.onExportCsv,
    required this.onBackupJson,
    required this.onRestoreJson,
    this.onExportPdf,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);

    return Card(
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
                Icon(Icons.file_download_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n?.dataExport ?? 'Data export',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              l10n?.dataExportDesc(trip.name) ??
                  'Export all logged expenses for "${trip.name}" as an RFC 4180 compliant CSV file.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: isExporting ? null : onExportCsv,
                icon: isExporting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.share_outlined),
                label: Text(
                  isExporting
                      ? (l10n?.exporting ?? 'Exporting...')
                      : (l10n?.exportAndShareCsv ?? 'Export & share CSV'),
                ),
              ),
            ),
            if (onExportPdf != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  key: const Key('export_pdf_report_btn'),
                  onPressed: isExporting ? null : onExportPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('Share PDF trip report'),
                ),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('backup_trip_json_btn'),
                onPressed: isBackingUp ? null : onBackupJson,
                icon: isBackingUp
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.archive_outlined),
                label: Text(
                  isBackingUp ? 'Creating backup...' : 'Backup trip (.json)',
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: const Key('settings_share_card_btn'),
                onPressed: () => TripShareCardSheet.show(
                  context,
                  trip: trip,
                  expenses: expenses,
                ),
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Share Trip Summary Card'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('restore_trip_from_settings_btn'),
                onPressed: onRestoreJson,
                icon: const Icon(Icons.unarchive_outlined),
                label: const Text('Restore trip from backup'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsAboutCard extends StatelessWidget {
  const SettingsAboutCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);

    return Card(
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
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.asset(
                    'assets/images/logo_transparent.png',
                    width: 32,
                    height: 32,
                    errorBuilder: (_, _, _) =>
                        Icon(Icons.wallet, color: colorScheme.primary, size: 28),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  l10n?.aboutYeeTrip ?? 'About YeeTrip',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              l10n?.aboutYeeTripDesc ??
                  'YeeTrip is an offline-first group trip budget and expense-splitting app crafted specifically for Indian travelers.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            _FeaturePoint(
              icon: Icons.offline_pin_outlined,
              title: l10n?.offlinePrivate ?? '100% Offline & Private',
              description: l10n?.offlinePrivateDesc ??
                  'All trip data and expenses remain strictly on this phone. No accounts or internet required.',
            ),
            const SizedBox(height: 8),
            _FeaturePoint(
              icon: Icons.currency_rupee,
              title: l10n?.precisionTitle ?? 'Exact Integer Paise Precision',
              description: l10n?.precisionDesc ??
                  'Calculated in exact integer paise to prevent floating-point rounding errors. Formatted in standard Indian numbering (₹1,00,000).',
            ),
            const SizedBox(height: 8),
            _FeaturePoint(
              icon: Icons.handshake_outlined,
              title:
                  l10n?.settlementTitle ?? 'Minimum Transactions Settlement',
              description: l10n?.settlementDesc ??
                  'Greedy balance netting algorithm calculates the fewest peer-to-peer transfers to settle all trip debts.',
            ),
            const SizedBox(height: 16),
            Divider(color: colorScheme.outlineVariant),
            const SizedBox(height: 8),
            Center(
              child: Column(
                children: [
                  Text(
                    'YeeTrip Core v1.0.0 • Offline Edition',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    children: [
                      TextButton.icon(
                        key: const Key('replay_splash_animation_btn'),
                        onPressed: () => context.push('/splash'),
                        icon: const Icon(Icons.play_circle_outline, size: 16),
                        label: const Text('Replay intro animation'),
                      ),
                      TextButton.icon(
                        key: const Key('open_privacy_policy_btn'),
                        onPressed: () => PrivacyPolicyDialog.show(context),
                        icon: const Icon(Icons.privacy_tip_outlined, size: 16),
                        label: const Text('Privacy Policy'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeaturePoint extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;

  const _FeaturePoint({
    required this.icon,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
