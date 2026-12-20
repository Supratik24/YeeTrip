import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../app_logger.dart';
import '../auth/auth_providers.dart';
import 'local_share_server.dart';
import 'remote_sync_repository.dart';
import 'rest_remote_sync_repository.dart';
import 'sync_engine.dart';
import 'sync_models.dart';
import 'sync_room_storage.dart';

/// Persistent room metadata and cached snapshot storage.
final syncRoomStorageProvider = Provider<SyncRoomStorage>((ref) {
  return SharedPrefsSyncRoomStorage();
});

/// Reactive cloud backend URL & token configuration stored via [SyncRoomStorage].
class CloudBackendConfigNotifier extends Notifier<CloudBackendConfig> {
  bool _loaded = false;

  @override
  CloudBackendConfig build() {
    final storage = ref.read(syncRoomStorageProvider);
    if (!_loaded) {
      _loaded = true;
      _loadAsync();
    }
    return storage is SharedPrefsSyncRoomStorage
        ? SharedPrefsSyncRoomStorage.defaultCloudConfig
        : const CloudBackendConfig();
  }

  Future<void> _loadAsync() async {
    try {
      final storage = ref.read(syncRoomStorageProvider);
      final loaded = await storage.loadCloudConfig();
      if (!ref.mounted) return;
      state = loaded;
    } catch (e, st) {
      AppLogger.logError('Failed to load cloud backend config', e, st);
    }
  }

  Future<void> saveConfig(CloudBackendConfig config) async {
    state = config;
    final storage = ref.read(syncRoomStorageProvider);
    await storage.saveCloudConfig(config);
    final remote = ref.read(remoteSyncRepositoryProvider);
    if (remote is HybridRemoteSyncRepository) {
      await remote.updateConfig(config);
    }
  }
}

final cloudBackendConfigProvider =
    NotifierProvider<CloudBackendConfigNotifier, CloudBackendConfig>(
      CloudBackendConfigNotifier.new,
    );

/// Provider for remote cloud sync server (local persistent cache + Firebase RTDB REST).
final remoteSyncRepositoryProvider = Provider<RemoteSyncRepository>((ref) {
  final storage = ref.watch(syncRoomStorageProvider);
  final authService = ref.watch(authServiceProvider);
  return HybridRemoteSyncRepository(
    storage: storage,
    authTokenProvider: ({bool forceRefresh = false}) =>
        authService.getIdToken(forceRefresh: forceRefresh),
    currentUidProvider: () => authService.currentState.user?.uid,
  );
});

/// Provider for YeeTrip sync engine.
final syncEngineProvider = Provider<SyncEngine>((ref) {
  final db = ref.watch(databaseProvider);
  final remote = ref.watch(remoteSyncRepositoryProvider);
  final roomStorage = ref.watch(syncRoomStorageProvider);
  final engine = SyncEngine(
    db: db,
    remoteSync: remote,
    roomStorage: roomStorage,
  );
  final wifiServer = ref.read(localShareServerProvider);
  engine.onLiveSnapshotUpdated = wifiServer.updateLiveSnapshot;
  engine.onRoomLeft = (tripId) {
    if (wifiServer.activeTripId == tripId) {
      unawaited(wifiServer.stop());
    }
  };
  return engine;
});

/// Reactive stream of sync room metadata for a trip.
final tripSyncRoomProvider = StreamProvider.family<TripSyncRoom?, String>((
  ref,
  tripId,
) {
  final engine = ref.watch(syncEngineProvider);
  return engine.watchSyncRoom(tripId);
});

/// Reactive stream of sync status for a trip.
final tripSyncStatusProvider = StreamProvider.family<SyncStatus, String>((
  ref,
  tripId,
) {
  final engine = ref.watch(syncEngineProvider);
  return engine.watchSyncStatus(tripId);
});

/// Singleton local Wi-Fi/Hotspot share HTTP server kept alive while sharing.
final localShareServerProvider = Provider<LocalShareServer>((ref) {
  final server = LocalShareServer();
  ref.onDispose(server.stop);
  return server;
});
