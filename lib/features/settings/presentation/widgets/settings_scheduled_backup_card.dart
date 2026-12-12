import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../trips/domain/trip_model.dart';
import '../../../trips/services/scheduled_backup_service.dart';

class SettingsScheduledBackupCard extends ConsumerWidget {
  final TripWithDetails trip;

  const SettingsScheduledBackupCard({
    super.key,
    required this.trip,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final backupPrefs = ref.watch(scheduledBackupProvider);
    final backupNotifier = ref.read(scheduledBackupProvider.notifier);

    return Card(
      key: const Key('scheduled_backup_card'),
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
                Icon(Icons.backup_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Scheduled Cloud / Drive Backup',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Auto-saves rolling .yeetrip.json archives to your local vault when due; tap Send to Drive to share to Google Drive or iCloud Files.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            SwitchListTile.adaptive(
              key: const Key('scheduled_backup_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable scheduled snapshots'),
              subtitle: Text(
                backupPrefs.lastStatus ??
                    (backupPrefs.lastBackupAt != null
                        ? 'Last saved ${backupPrefs.lastBackupAt}'
                        : 'No scheduled snapshot yet'),
              ),
              value: backupPrefs.enabled,
              onChanged: (v) => backupNotifier.updatePreferences(
                backupPrefs.copyWith(enabled: v),
              ),
            ),
            const SizedBox(height: 8),
            SegmentedButton<BackupCadence>(
              key: const Key('backup_cadence_segmented'),
              showSelectedIcon: false,
              segments: BackupCadence.values
                  .map(
                    (c) => ButtonSegment<BackupCadence>(
                      value: c,
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(c.label),
                      ),
                    ),
                  )
                  .toList(),
              selected: {backupPrefs.cadence},
              onSelectionChanged: (s) => backupNotifier.updatePreferences(
                backupPrefs.copyWith(cadence: s.first),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<BackupCloudTarget>(
              initialValue: backupPrefs.target,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Destination target',
                isDense: true,
              ),
              items: BackupCloudTarget.values
                  .map(
                    (t) => DropdownMenuItem(
                      value: t,
                      child: Text(t.label),
                    ),
                  )
                  .toList(),
              onChanged: (t) {
                if (t != null) {
                  backupNotifier.updatePreferences(
                    backupPrefs.copyWith(target: t),
                  );
                }
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const Key('run_scheduled_backup_now_btn'),
                    onPressed: () async {
                      try {
                        await backupNotifier.backupTripNow(trip);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content:
                                  Text('Scheduled backup snapshot saved!'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Backup snapshot failed: $e'),
                            ),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.save_alt, size: 18),
                    label: const Text('Snapshot now'),
                  ),
                ),
                if (backupPrefs.lastSnapshotPath != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => SharePlus.instance.share(
                      ShareParams(
                        files: [XFile(backupPrefs.lastSnapshotPath!)],
                        subject: '${trip.name} YeeTrip Backup',
                      ),
                    ),
                    icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                    label: const Text('Send to Drive'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
