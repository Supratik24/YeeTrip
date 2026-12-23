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

/// Modal bottom sheet for viewing and managing a trip's collaboration room:
/// compact QR code, clickable Wi-Fi/Hotspot link, clean `.json` invite file
/// sharing, and optional live cloud server sync.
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
  bool _includeExpensesInQr = false;
  bool _wifiBusy = false;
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

  Future<void> _handleLeaveRoom() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave sync room?'),
        content: const Text(
          'Your local trip and expenses stay on this device, but automatic cloud and Wi-Fi syncing for this trip will stop.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final wifiServer = ref.read(localShareServerProvider);
    if (wifiServer.isRunning && wifiServer.activeTripId == widget.trip.id) {
      await wifiServer.stop();
    }
    await ref.read(syncEngineProvider).leaveRoom(widget.trip.id);
    if (mounted) {
      setState(() {
        _syncMessage = 'Disconnected from sync room.';
      });
    }
  }

  Future<void> _toggleWifiShare(
    bool enable,
    RemoteTripSnapshot snapshot,
  ) async {
    setState(() => _wifiBusy = true);
    try {
      final wifiServer = ref.read(localShareServerProvider);
      final engine = ref.read(syncEngineProvider);
      if (enable) {
        final room = ref.read(tripSyncRoomProvider(widget.trip.id)).value;
        final url = await wifiServer.start(
          snapshot,
          onSnapshotRequested: (tId) => engine.buildTripSnapshot(
            tId,
            inviteCode: room?.inviteCode,
          ),
          onPushItems: engine.receiveLanPush,
        );
        if (url == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Connect to Wi-Fi or turn on mobile Hotspot first.',
                ),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } else {
          await engine.setWifiServerEnabled(widget.trip.id, true);
        }
      } else {
        await wifiServer.stop();
        await engine.setWifiServerEnabled(widget.trip.id, false);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not start Wi-Fi share: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _wifiBusy = false);
    }
  }

  void _copyText(String text, String message) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _shareInvite(String code, RemoteTripSnapshot snapshot) async {
    final wifiServer = ref.read(localShareServerProvider);
    final wifiUrl =
        (wifiServer.isRunning && wifiServer.activeTripId == widget.trip.id)
            ? wifiServer.clickableJoinUrl
            : null;

    if (wifiUrl != null) {
      await SharePlus.instance.share(
        ShareParams(
          subject: 'Join "${widget.trip.name}" on YeeTrip',
          text: 'Join our trip "${widget.trip.name}" on YeeTrip!\n'
              'Tap on same Wi-Fi/Hotspot: $wifiUrl\n'
              'Invite Code: $code',
        ),
      );
      return;
    }

    final cloudConfig = ref.read(cloudBackendConfigProvider);
    if (cloudConfig.isConfigured) {
      await SharePlus.instance.share(
        ShareParams(
          subject: 'Join "${widget.trip.name}" on YeeTrip',
          text: 'Join our trip "${widget.trip.name}" on YeeTrip!\n\n'
              'Invite Code: $code\n'
              'Open YeeTrip → Join Trip → Enter code "$code"\n'
              'Direct link: yeetrip://join?code=$code',
        ),
      );
      return;
    }

    await _shareInviteFile(code, snapshot);
  }

  Future<void> _shareInviteFile(
    String code,
    RemoteTripSnapshot snapshot,
  ) async {
    final token = TripInviteCodec.encodeToken(snapshot);
    final bytes = Uint8List.fromList(utf8.encode(token));
    final sanitized =
        code.replaceAll(RegExp(r'[^A-Za-z0-9\-]'), '_').toUpperCase();
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            mimeType: 'application/json',
            name: 'YeeTrip_$sanitized.json',
          ),
        ],
        subject: 'Join "${widget.trip.name}" on YeeTrip',
        text: 'Join our trip "${widget.trip.name}" on YeeTrip!\n'
            'Invite Code: $code\n\n'
            'Download the attached file and pick it in YeeTrip -> Join Trip -> Import File.',
      ),
    );
  }

  Future<void> _showCloudServerDialog() async {
    final currentConfig = ref.read(cloudBackendConfigProvider);
    final urlCtrl = TextEditingController(text: currentConfig.serverUrl);
    final tokenCtrl = TextEditingController(text: currentConfig.authToken ?? '');
    var setOffline = false;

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
                'Connected to Firebase Realtime Database so private invite codes (like GOA-7K2M-9XQ4-HT3P) sync live on any 4G/5G mobile network.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('cloud_server_url_input'),
                controller: urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Firebase RTDB / REST URL',
                  hintText: 'https://yeetrip-sync-default-rtdb.firebaseio.com',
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
              urlCtrl.text =
                  SharedPrefsSyncRoomStorage.defaultCloudConfig.serverUrl;
              tokenCtrl.clear();
            },
            child: const Text('Default Cloud'),
          ),
          TextButton(
            onPressed: () {
              setOffline = true;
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
      final newUrl = urlCtrl.text.trim();
      final newConfig = (setOffline || newUrl.isEmpty)
          ? const CloudBackendConfig(disabledExplicitly: true)
          : CloudBackendConfig(
              serverUrl: newUrl,
              authToken: tokenCtrl.text.trim().isEmpty
                  ? null
                  : tokenCtrl.text.trim(),
            );
      await ref.read(cloudBackendConfigProvider.notifier).saveConfig(newConfig);
      final room = ref.read(tripSyncRoomProvider(widget.trip.id)).value;
      if (room != null && newConfig.isConfigured) {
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
    final wifiServer = ref.watch(localShareServerProvider);
    final room = roomAsync.value;

    if (room != null) {
      _ensureFullSnapshotHydrated(room.inviteCode);
    }

    final isWifiActiveForThisTrip =
        wifiServer.isRunning && wifiServer.activeTripId == widget.trip.id;
    final wifiUrl = isWifiActiveForThisTrip ? wifiServer.clickableJoinUrl : null;
    final snapshot = room != null ? _activeSnapshot(room.inviteCode) : null;
    final qrResult = snapshot != null
        ? TripInviteCodec.encodeQrUri(
            snapshot,
            includeExpenses: _includeExpensesInQr,
            lanHost: isWifiActiveForThisTrip ? wifiServer.hostAddress : null,
          )
        : null;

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
                      'Enable collaboration to generate a compact QR Code, clickable Same-Wi-Fi Link, and shareable invite file.',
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
              // Invite Code & Compact QR Card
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
                          onPressed: () => _copyText(
                            room.inviteCode,
                            'Invite code "${room.inviteCode}" copied!',
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton.filled(
                          key: const Key('share_invite_code_btn'),
                          icon: const Icon(Icons.share, size: 20),
                          tooltip: 'Share Invite',
                          onPressed: () =>
                              _shareInvite(room.inviteCode, snapshot!),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          key: const Key('share_invite_file_btn'),
                          avatar: const Icon(Icons.attach_file, size: 16),
                          label: const Text('Send Invite File'),
                          onPressed: () =>
                              _shareInviteFile(room.inviteCode, snapshot!),
                        ),
                        ActionChip(
                          key: const Key('copy_invite_link_btn'),
                          avatar: const Icon(Icons.content_copy, size: 16),
                          label: const Text('Copy Token'),
                          onPressed: () => _copyText(
                            TripInviteCodec.encodeToken(snapshot!),
                            'Offline token copied! Friend taps Join Trip -> Paste Link.',
                          ),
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
                          size: 164,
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
                        _includeExpensesInQr
                            ? 'Friends scan this QR in YeeTrip -> Join Trip (${qrResult.includedExpenseCount} expenses)'
                            : 'Friends scan this compact QR in YeeTrip -> Join Trip',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (snapshot!.expenses.isNotEmpty)
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text(
                          'Include expenses inside QR',
                          style: TextStyle(fontSize: 12),
                        ),
                        subtitle: const Text(
                          'Off keeps QR crisp & fast to scan',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: _includeExpensesInQr,
                        onChanged: (v) =>
                            setState(() => _includeExpensesInQr = v),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Same Wi-Fi / Hotspot Short Clickable Link Card
              Material(
                key: const Key('wifi_share_card'),
                color: theme.colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.45),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
                child: Column(
                  children: [
                    SwitchListTile.adaptive(
                      key: const Key('toggle_wifi_share_btn'),
                      secondary: Icon(
                        Icons.wifi_tethering,
                        color: isWifiActiveForThisTrip
                            ? Colors.green.shade600
                            : theme.colorScheme.primary,
                      ),
                      title: const Text(
                        'Short Clickable Wi-Fi / Hotspot Link',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        wifiUrl ??
                            'Creates a ~30-char clickable http:// link for friends on the same Wi-Fi/Hotspot',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      value: isWifiActiveForThisTrip,
                      onChanged: _wifiBusy
                          ? null
                          : (enable) => _toggleWifiShare(enable, snapshot),
                    ),
                    if (wifiUrl != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                wifiUrl,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.bold,
                                  color: theme.colorScheme.primary,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => _copyText(
                                wifiUrl,
                                'Short clickable Wi-Fi link copied!',
                              ),
                              icon: const Icon(Icons.copy, size: 16),
                              label: const Text('Copy'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Sync Status Indicator
              _buildSyncStatusBadge(
                context,
                room,
                isWifiHostActive: isWifiActiveForThisTrip,
                hasCloudBackend: cloudConfig.isConfigured,
              ),
              const SizedBox(height: 14),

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
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  key: const Key('leave_sync_room_btn'),
                  onPressed: _isSyncing ? null : _handleLeaveRoom,
                  icon: Icon(
                    Icons.link_off_rounded,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  label: Text(
                    'Leave / Disconnect Sync',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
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

  Widget _buildSyncStatusBadge(
    BuildContext context,
    TripSyncRoom room, {
    required bool isWifiHostActive,
    required bool hasCloudBackend,
  }) {
    final engine = ref.read(syncEngineProvider);
    final isMockOrCloud = engine.remoteSync is! HybridRemoteSyncRepository ||
        hasCloudBackend;
    final isWifiPeer = room.hasLanPeer || isWifiHostActive;
    final hasAnyLiveSync = isMockOrCloud || isWifiPeer;

    final (badgeColor, textColor, iconData, statusLabel) =
        switch (room.status) {
      SyncStatus.synced => !hasAnyLiveSync
          ? (
              Colors.amber.shade50,
              Colors.amber.shade900,
              Icons.portable_wifi_off_rounded,
              'Invite joined locally • Turn on Wi-Fi Live Sync above or Connect Cloud Server below to sync expenses',
            )
          : (isWifiPeer && !hasCloudBackend)
              ? (
                  Colors.teal.shade50,
                  Colors.teal.shade800,
                  Icons.wifi_tethering,
                  'Live Same-Wi-Fi expense sync active',
                )
              : (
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
