import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/sync/remote_sync_repository.dart';
import '../../../../core/sync/rest_remote_sync_repository.dart';
import '../../../../core/sync/sync_models.dart';
import '../../../../core/sync/sync_providers.dart';
import '../../../../core/sync/sync_room_storage.dart';
import '../../../../core/sync/trip_invite_codec.dart';
import '../../../trips/domain/trip_model.dart';

/// Modal bottom sheet for viewing and managing a trip's cloud sync room,
/// portable QR / invite link sharing, and instant sync.
class CloudSyncSheet extends ConsumerStatefulWidget {
  final TripWithDetails trip;

  const CloudSyncSheet({
    super.key,
    required this.trip,
  });

  @override
  ConsumerState<CloudSyncSheet> createState() => _CloudSyncSheetState();
}

class _CloudSyncSheetState extends ConsumerState<CloudSyncSheet> {
  bool _isEnabling = false;
  bool _isSyncing = false;
  String? _syncMessage;
  RemoteTripSnapshot? _hydratedSnapshot;
  String? _hydratedCode;

  RemoteTripSnapshot _snapshotFromTrip(String inviteCode) {
    final t = widget.trip;
    return RemoteTripSnapshot(
      inviteCode: inviteCode,
      trip: SyncEntityRecord(
        entityId: t.id,
        entityType: SyncEntityType.trip,
        tripId: t.id,
        version: 1,
        updatedAt: DateTime.now().toUtc(),
        data: {
          'name': t.name,
          'totalBudgetPaise': t.totalBudgetPaise,
          'days': t.days,
          'currency': t.currency,
          'createdAt': t.createdAt.toUtc().toIso8601String(),
          if (t.destination != null) 'destination': t.destination,
          'status': t.status,
          if (t.startDate != null)
            'startDate': t.startDate!.toUtc().toIso8601String(),
          if (t.endDate != null)
            'endDate': t.endDate!.toUtc().toIso8601String(),
          'categoryAllocations': t.categoryAllocations,
        },
      ),
      travelers: t.travelers
          .map(
            (tr) => SyncEntityRecord(
              entityId: tr.id,
              entityType: SyncEntityType.traveler,
              tripId: t.id,
              version: 1,
              updatedAt: DateTime.now().toUtc(),
              data: {
                'name': tr.name,
                'upiVpa': tr.upiVpa,
                if (tr.phone != null) 'phone': tr.phone,
              },
            ),
          )
          .toList(),
      expenses: const [],
    );
  }

  void _ensureFullSnapshotHydrated(String inviteCode) {
    if (_hydratedCode == inviteCode) return;
    _hydratedCode = inviteCode;
    final engine = ref.read(syncEngineProvider);
    if (engine.remoteSync is! HybridRemoteSyncRepository) return;

    engine.buildTripSnapshot(widget.trip.id, inviteCode: inviteCode).then(
      (snap) {
        if (mounted && _hydratedCode == inviteCode) {
          setState(() => _hydratedSnapshot = snap);
        }
      },
      onError: (_) {},
    );
  }

  RemoteTripSnapshot _activeSnapshot(String inviteCode) {
    if (_hydratedSnapshot != null && _hydratedCode == inviteCode) {
      return _hydratedSnapshot!;
    }
    return _snapshotFromTrip(inviteCode);
  }

  Future<void> _handleEnableShare() async {
    setState(() {
      _isEnabling = true;
      _syncMessage = null;
    });
    try {
      final engine = ref.read(syncEngineProvider);
      final room = await engine.shareTrip(widget.trip.id);
      _ensureFullSnapshotHydrated(room.inviteCode);
      if (mounted) {
        setState(() => _isEnabling = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isEnabling = false;
          _syncMessage = 'Failed to enable cloud sync: $e';
        });
      }
    }
  }

  Future<void> _handleSyncNow() async {
    setState(() {
      _isSyncing = true;
      _syncMessage = null;
    });

    try {
      final engine = ref.read(syncEngineProvider);
      final report = await engine.syncTrip(widget.trip.id);
      if (mounted) {
        setState(() {
          _isSyncing = false;
          _syncMessage = report.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSyncing = false;
          _syncMessage = 'Sync error: $e';
        });
      }
    }
  }

  void _copyInviteCode(String code) {
    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Invite code "$code" copied to clipboard!'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _copyInviteLink(RemoteTripSnapshot snapshot) {
    final token = TripInviteCodec.encodeToken(snapshot);
    Clipboard.setData(ClipboardData(text: token));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Offline invite token copied! Friends can tap Join Trip -> Paste Link.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _shareInviteCode(String code, RemoteTripSnapshot snapshot) async {
    await _shareInviteFile(code, snapshot);
  }

  Future<void> _shareInviteFile(String code, RemoteTripSnapshot snapshot) async {
    final token = TripInviteCodec.encodeToken(snapshot);
    final bytes = Uint8List.fromList(utf8.encode(token));
    final sanitized =
        code.replaceAll(RegExp(r'[^A-Za-z0-9\-]'), '_').toUpperCase();
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            mimeType: 'application/x-yeetrip',
            name: 'YeeTrip_$sanitized.yeetrip',
          ),
        ],
        subject: 'Join "${widget.trip.name}" on YeeTrip',
        text: 'Join our trip "${widget.trip.name}" on YeeTrip!\n'
            'Invite Code: $code\n\n'
            'Tap the attached .yeetrip file (or open YeeTrip -> Join Trip -> Import File).',
      ),
    );
  }

  Future<void> _showCloudServerDialog() async {
    final currentConfig = ref.read(cloudBackendConfigProvider);
    final urlCtrl = TextEditingController(text: currentConfig.serverUrl);
    final tokenCtrl = TextEditingController(text: currentConfig.authToken ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Live Cloud Sync Server'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Optional: connect a Firebase Realtime Database URL so short 6-character codes (like GOA-782) sync live over the internet.\n\nLeave blank to use offline QR codes & Invite Links.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('cloud_server_url_input'),
                controller: urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Firebase RTDB / REST URL',
                  hintText: 'https://your-project-default-rtdb.firebaseio.com',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('cloud_server_token_input'),
                controller: tokenCtrl,
                decoration: const InputDecoration(
                  labelText: 'Database Secret / Auth Token (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              urlCtrl.clear();
              tokenCtrl.clear();
              Navigator.of(ctx).pop(true);
            },
            child: const Text('Use Offline Mode'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved == true && mounted) {
      await ref.read(cloudBackendConfigProvider.notifier).saveConfig(
            CloudBackendConfig(
              serverUrl: urlCtrl.text.trim(),
              authToken: tokenCtrl.text.trim().isEmpty
                  ? null
                  : tokenCtrl.text.trim(),
            ),
          );
      final room = ref.read(tripSyncRoomProvider(widget.trip.id)).value;
      if (room != null && urlCtrl.text.trim().isNotEmpty) {
        await _handleEnableShare();
      }
    }

    urlCtrl.dispose();
    tokenCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roomAsync = ref.watch(tripSyncRoomProvider(widget.trip.id));
    final cloudConfig = ref.watch(cloudBackendConfigProvider);
    final room = roomAsync.value;

    if (room != null) {
      _ensureFullSnapshotHydrated(room.inviteCode);
    }

    final snapshot = room != null ? _activeSnapshot(room.inviteCode) : null;
    final qrResult =
        snapshot != null ? TripInviteCodec.encodeQrUri(snapshot) : null;

    return Container(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color:
                      theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.cloud_sync,
                    color: theme.colorScheme.onPrimaryContainer,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cloud Sync & Collaboration',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        widget.trip.name,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 20),

            if (room == null) ...[
              // Not shared yet state
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color:
                        theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.wifi_off,
                          size: 20,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Currently Local Only',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'This trip is saved on this device. Enable collaboration to get a scannable QR Code, shareable Invite Link, and 6-character Invite Code that friends can join instantly.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  key: const Key('enable_cloud_sync_btn'),
                  onPressed: _isEnabling ? null : _handleEnableShare,
                  icon: _isEnabling
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.cloud_upload),
                  label: const Text('Enable Cloud Collaboration'),
                ),
              ),
            ] else ...[
              // Already shared: Invite Code & Portable QR Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color:
                      theme.colorScheme.primaryContainer.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: theme.colorScheme.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TRIP INVITE CODE',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            room.inviteCode,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w900,
                              letterSpacing: 3.0,
                              fontFamily: 'monospace',
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                        IconButton.filledTonal(
                          key: const Key('copy_invite_code_btn'),
                          icon: const Icon(Icons.copy, size: 20),
                          tooltip: 'Copy Code',
                          onPressed: () => _copyInviteCode(room.inviteCode),
                        ),
                        const SizedBox(width: 6),
                        IconButton.filled(
                          key: const Key('share_invite_code_btn'),
                          icon: const Icon(Icons.share, size: 20),
                          tooltip: 'Share Invite Link',
                          onPressed: () =>
                              _shareInviteCode(room.inviteCode, snapshot!),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      cloudConfig.isConfigured
                          ? 'Cloud Server connected: friends can enter the 6-character code OR scan the QR below.'
                          : 'Share the .yeetrip file or scan the QR below — works on any phone even offline without unclickable chat links.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          key: const Key('share_invite_file_btn'),
                          avatar: const Icon(Icons.attach_file, size: 16),
                          label: const Text('Send .yeetrip File'),
                          onPressed: () =>
                              _shareInviteFile(room.inviteCode, snapshot!),
                        ),
                        ActionChip(
                          key: const Key('copy_invite_link_btn'),
                          avatar: const Icon(Icons.content_copy, size: 16),
                          label: const Text('Copy Invite Token'),
                          onPressed: () => _copyInviteLink(snapshot!),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Center(
                      child: Container(
                        key: const Key('trip_share_qr_code'),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant,
                          ),
                        ),
                        child: QrImageView(
                          data: qrResult!.uri,
                          version: QrVersions.auto,
                          size: 168,
                          backgroundColor: Colors.white,
                          eyeStyle: const QrEyeStyle(
                            eyeShape: QrEyeShape.square,
                            color: Color(0xFF0F172A),
                          ),
                          dataModuleStyle: const QrDataModuleStyle(
                            dataModuleShape: QrDataModuleShape.square,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Center(
                      child: Text(
                        qrResult.includesAllExpenses
                            ? 'Friends can scan this QR from Join Trip'
                            : 'QR includes trip + latest ${qrResult.includedExpenseCount}/${qrResult.totalExpenseCount} expenses (use Link/File for all)',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Sync Status Indicator
              _buildSyncStatusBadge(context, room),
              const SizedBox(height: 16),

              // Sync Now Button
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.tonalIcon(
                  key: const Key('sync_now_btn'),
                  onPressed: _isSyncing ? null : _handleSyncNow,
                  icon: _isSyncing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  label: const Text('Sync Now'),
                ),
              ),
            ],

            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('configure_cloud_server_btn'),
                onPressed: _showCloudServerDialog,
                icon: Icon(
                  cloudConfig.isConfigured
                      ? Icons.cloud_done_outlined
                      : Icons.settings_ethernet,
                  size: 16,
                ),
                label: Text(
                  cloudConfig.isConfigured
                      ? 'Cloud Server Connected'
                      : 'Connect Live Cloud Server (Optional)',
                ),
              ),
            ),

            if (_syncMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _syncMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSyncStatusBadge(BuildContext context, TripSyncRoom room) {
    final (badgeColor, textColor, iconData, statusLabel) = switch (room.status) {
      SyncStatus.synced => (
          Colors.green.shade50,
          Colors.green.shade800,
          Icons.cloud_done,
          'All changes synced to cloud',
        ),
      SyncStatus.syncing => (
          Colors.blue.shade50,
          Colors.blue.shade800,
          Icons.sync,
          'Syncing in progress...',
        ),
      SyncStatus.offline => (
          Colors.amber.shade50,
          Colors.amber.shade900,
          Icons.cloud_off,
          'Offline: ${room.pendingChangesCount} pending changes queued',
        ),
      SyncStatus.error => (
          Colors.red.shade50,
          Colors.red.shade800,
          Icons.error_outline,
          'Sync encountered an error. Retry above.',
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: badgeColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(iconData, color: textColor, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              statusLabel,
              style: TextStyle(
                color: textColor,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
