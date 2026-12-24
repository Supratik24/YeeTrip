import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_logger.dart';
import '../../../data/providers.dart';
import '../../../data/repositories/booking_repository.dart';
import '../../../data/repositories/checklist_repository.dart';
import '../../../data/repositories/expense_comment_repository.dart';
import '../../../data/repositories/expense_repository.dart';
import '../../../data/repositories/itinerary_repository.dart';
import '../../../data/repositories/recurring_expense_repository.dart';
import '../../../data/repositories/trip_photo_repository.dart';
import '../../../data/repositories/trip_place_repository.dart';
import '../../../data/repositories/trip_repository.dart';
import '../../bookings/domain/trip_booking_model.dart';
import '../../checklists/domain/checklist_item_model.dart';
import '../../expenses/domain/expense_comment_model.dart';
import '../../expenses/domain/recurring_expense_model.dart';
import '../../gallery/domain/trip_photo_model.dart';
import '../../places/domain/trip_place_model.dart';
import '../../trips/domain/trip_model.dart';
import 'trip_backup_service.dart';

/// Backup frequency for automated local/cloud snapshots.
enum BackupCadence {
  daily('Daily', Duration(hours: 24)),
  every3Days('Every 3 days', Duration(days: 3)),
  weekly('Weekly', Duration(days: 7));

  final String label;
  final Duration interval;

  const BackupCadence(this.label, this.interval);

  static BackupCadence fromName(String? raw) {
    return BackupCadence.values.firstWhere(
      (c) => c.name == raw,
      orElse: () => BackupCadence.daily,
    );
  }
}

/// Destination label for scheduled backups.
enum BackupCloudTarget {
  googleDrive('Google Drive / Files'),
  icloudDrive('iCloud / Files'),
  localArchive('On-device rolling vault');

  final String label;
  const BackupCloudTarget(this.label);

  static BackupCloudTarget fromName(String? raw) {
    return BackupCloudTarget.values.firstWhere(
      (t) => t.name == raw,
      orElse: () => BackupCloudTarget.googleDrive,
    );
  }
}

/// Persistent user configuration & status for scheduled cloud/archive backups.
class ScheduledBackupPreferences {
  final bool enabled;
  final BackupCadence cadence;
  final BackupCloudTarget target;
  final DateTime? lastBackupAt;
  final String? lastSnapshotPath;
  final String? lastStatus;

  const ScheduledBackupPreferences({
    this.enabled = false,
    this.cadence = BackupCadence.daily,
    this.target = BackupCloudTarget.googleDrive,
    this.lastBackupAt,
    this.lastSnapshotPath,
    this.lastStatus,
  });

  bool isDue({DateTime? now}) {
    if (!enabled) return false;
    final last = lastBackupAt;
    if (last == null) return true;
    return (now ?? DateTime.now()).difference(last) >= cadence.interval;
  }

  ScheduledBackupPreferences copyWith({
    bool? enabled,
    BackupCadence? cadence,
    BackupCloudTarget? target,
    DateTime? lastBackupAt,
    String? lastSnapshotPath,
    String? lastStatus,
  }) {
    return ScheduledBackupPreferences(
      enabled: enabled ?? this.enabled,
      cadence: cadence ?? this.cadence,
      target: target ?? this.target,
      lastBackupAt: lastBackupAt ?? this.lastBackupAt,
      lastSnapshotPath: lastSnapshotPath ?? this.lastSnapshotPath,
      lastStatus: lastStatus ?? this.lastStatus,
    );
  }
}

/// Pluggable transport for writing or uploading scheduled backup payloads.
abstract class CloudBackupStorage {
  Future<String> writeSnapshot({
    required String fileName,
    required String jsonContent,
    BackupCloudTarget target,
  });
}

/// Writes rolling portable `.yeetrip.json` snapshots inside `<appDocs>/yeetrip_backups/`.
class LocalVaultBackupStorage implements CloudBackupStorage {
  const LocalVaultBackupStorage();

  @override
  Future<String> writeSnapshot({
    required String fileName,
    required String jsonContent,
    BackupCloudTarget target = BackupCloudTarget.googleDrive,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError('File backups unavailable on web');
    }
    final docsDir = await getApplicationDocumentsDirectory();
    final backupDir = Directory(p.join(docsDir.path, 'yeetrip_backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final filePath = p.join(backupDir.path, fileName);
    await File(filePath).writeAsString(jsonContent);

    // Keep only the 5 most recent snapshots
    final existing = backupDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    if (existing.length > 5) {
      for (final old in existing.skip(5)) {
        try {
          await old.delete();
        } catch (e, st) {
          AppLogger.logError('Failed to prune old backup snapshot', e, st);
        }
      }
    }
    return filePath;
  }
}

/// Coordinates scheduled automatic snapshots + export bundle serialization.
class ScheduledBackupService {
  static const _prefEnabled = 'sched_backup_enabled';
  static const _prefCadence = 'sched_backup_cadence';
  static const _prefTarget = 'sched_backup_target';
  static const _prefLastAt = 'sched_backup_last_at';
  static const _prefLastPath = 'sched_backup_last_path';
  static const _prefLastStatus = 'sched_backup_last_status';

  final CloudBackupStorage _storage;

  const ScheduledBackupService({CloudBackupStorage? storage})
      : _storage = storage ?? const LocalVaultBackupStorage();

  Future<ScheduledBackupPreferences> loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final lastAtRaw = prefs.getString(_prefLastAt);
    return ScheduledBackupPreferences(
      enabled: prefs.getBool(_prefEnabled) ?? false,
      cadence: BackupCadence.fromName(prefs.getString(_prefCadence)),
      target: BackupCloudTarget.fromName(prefs.getString(_prefTarget)),
      lastBackupAt: lastAtRaw != null ? DateTime.tryParse(lastAtRaw) : null,
      lastSnapshotPath: prefs.getString(_prefLastPath),
      lastStatus: prefs.getString(_prefLastStatus),
    );
  }

  Future<void> savePreferences(ScheduledBackupPreferences next) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefEnabled, next.enabled);
    await prefs.setString(_prefCadence, next.cadence.name);
    await prefs.setString(_prefTarget, next.target.name);
    if (next.lastBackupAt != null) {
      await prefs.setString(
        _prefLastAt,
        next.lastBackupAt!.toUtc().toIso8601String(),
      );
    }
    if (next.lastSnapshotPath != null) {
      await prefs.setString(_prefLastPath, next.lastSnapshotPath!);
    }
    if (next.lastStatus != null) {
      await prefs.setString(_prefLastStatus, next.lastStatus!);
    }
  }

  /// Creates a portable trip JSON archive snapshot via [_storage].
  Future<ScheduledBackupPreferences> runBackupNow({
    required TripWithDetails trip,
    required ExpenseRepository expenseRepo,
    required ItineraryRepository itineraryRepo,
    TripPhotoRepository? photoRepo,
    TripPlaceRepository? placeRepo,
    ExpenseCommentRepository? commentRepo,
    RecurringExpenseRepository? recurringRepo,
    ChecklistRepository? checklistRepo,
    BookingRepository? bookingRepo,
    required ScheduledBackupPreferences currentPrefs,
    DateTime? now,
  }) async {
    final expenses = await expenseRepo.getExpenses(trip.id);
    final itinerary = await itineraryRepo.getItinerary(trip.id);
    final photos = photoRepo != null
        ? await photoRepo.getPhotos(trip.id)
        : const <TripPhotoModel>[];
    final places = placeRepo != null
        ? await placeRepo.getPlaces(trip.id)
        : const <TripPlaceModel>[];
    final recurring = recurringRepo != null
        ? await recurringRepo.getRules(trip.id)
        : const <RecurringExpenseModel>[];
    final checklistItems = checklistRepo != null
        ? await checklistRepo.getItems(trip.id)
        : const <ChecklistItemModel>[];
    final bookings = bookingRepo != null
        ? await bookingRepo.getBookings(trip.id)
        : const <TripBookingModel>[];
    final comments = <ExpenseCommentModel>[];
    if (commentRepo != null) {
      for (final exp in expenses) {
        comments.addAll(await commentRepo.getCommentsForExpense(exp.id));
      }
    }

    final payload = TripBackupService.exportTripToJson(
      trip: trip,
      expenses: expenses,
      itinerary: itinerary,
      photos: photos,
      places: places,
      comments: comments,
      recurringExpenses: recurring,
      checklistItems: checklistItems,
      bookings: bookings,
    );

    final refNow = now ?? DateTime.now();
    final safeName = trip.name
        .replaceAll(RegExp(r'[^\w]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .toLowerCase();
    final fileName =
        'yeetrip_${safeName}_${refNow.year}${refNow.month.toString().padLeft(2, '0')}${refNow.day.toString().padLeft(2, '0')}.yeetrip.json';

    final savedPath = await _storage.writeSnapshot(
      fileName: fileName,
      jsonContent: payload,
      target: currentPrefs.target,
    );

    final updated = currentPrefs.copyWith(
      lastBackupAt: refNow,
      lastSnapshotPath: savedPath,
      lastStatus: 'Backed up (${expenses.length} expenses)',
    );
    await savePreferences(updated);
    return updated;
  }

  /// Runs [runBackupNow] automatically across local trips if [currentPrefs.isDue] is true.
  Future<ScheduledBackupPreferences> runIfDue({
    required TripRepository tripRepo,
    required ExpenseRepository expenseRepo,
    required ItineraryRepository itineraryRepo,
    TripPhotoRepository? photoRepo,
    TripPlaceRepository? placeRepo,
    ExpenseCommentRepository? commentRepo,
    RecurringExpenseRepository? recurringRepo,
    ChecklistRepository? checklistRepo,
    BookingRepository? bookingRepo,
    required ScheduledBackupPreferences currentPrefs,
    DateTime? now,
  }) async {
    if (!currentPrefs.isDue(now: now)) return currentPrefs;
    final trips = await tripRepo.getTrips();
    if (trips.isEmpty) return currentPrefs;
    var nextPrefs = currentPrefs;
    for (final trip in trips.take(5)) {
      nextPrefs = await runBackupNow(
        trip: trip,
        expenseRepo: expenseRepo,
        itineraryRepo: itineraryRepo,
        photoRepo: photoRepo,
        placeRepo: placeRepo,
        commentRepo: commentRepo,
        recurringRepo: recurringRepo,
        checklistRepo: checklistRepo,
        bookingRepo: bookingRepo,
        currentPrefs: nextPrefs,
        now: now,
      );
    }
    return nextPrefs;
  }
}

class ScheduledBackupNotifier extends Notifier<ScheduledBackupPreferences> {
  bool _loaded = false;

  @override
  ScheduledBackupPreferences build() {
    if (!_loaded) {
      _loaded = true;
      _loadAsync();
    }
    return const ScheduledBackupPreferences();
  }

  Future<void> _loadAsync() async {
    try {
      final prefs =
          await ref.read(scheduledBackupServiceProvider).loadPreferences();
      if (!ref.mounted) return;
      state = prefs;
    } catch (e, st) {
      AppLogger.logError('Failed to load scheduled backup preferences', e, st);
    }
  }

  Future<void> updatePreferences(ScheduledBackupPreferences next) async {
    state = next;
    try {
      await ref.read(scheduledBackupServiceProvider).savePreferences(next);
    } catch (e, st) {
      AppLogger.logError('Failed to save scheduled backup preferences', e, st);
    }
  }

  Future<void> backupTripNow(TripWithDetails trip) async {
    final updated =
        await ref.read(scheduledBackupServiceProvider).runBackupNow(
              trip: trip,
              expenseRepo: ref.read(expenseRepositoryProvider),
              itineraryRepo: ref.read(itineraryRepositoryProvider),
              photoRepo: ref.read(tripPhotoRepositoryProvider),
              placeRepo: ref.read(tripPlaceRepositoryProvider),
              commentRepo: ref.read(expenseCommentRepositoryProvider),
              recurringRepo: ref.read(recurringExpenseRepositoryProvider),
              checklistRepo: ref.read(checklistRepositoryProvider),
              bookingRepo: ref.read(bookingRepositoryProvider),
              currentPrefs: state,
            );
    if (ref.mounted) {
      state = updated;
    }
  }

  /// Runs a due scheduled snapshot silently if enabled and past its cadence window.
  Future<void> runIfDue() async {
    final service = ref.read(scheduledBackupServiceProvider);
    final prefs = state.enabled ? state : await service.loadPreferences();
    if (!ref.mounted || !prefs.isDue()) return;
    final updated = await service.runIfDue(
      tripRepo: ref.read(tripRepositoryProvider),
      expenseRepo: ref.read(expenseRepositoryProvider),
      itineraryRepo: ref.read(itineraryRepositoryProvider),
      photoRepo: ref.read(tripPhotoRepositoryProvider),
      placeRepo: ref.read(tripPlaceRepositoryProvider),
      commentRepo: ref.read(expenseCommentRepositoryProvider),
      recurringRepo: ref.read(recurringExpenseRepositoryProvider),
      currentPrefs: prefs,
    );
    if (ref.mounted) {
      state = updated;
    }
  }
}

final scheduledBackupServiceProvider = Provider<ScheduledBackupService>((ref) {
  return const ScheduledBackupService();
});

final scheduledBackupProvider =
    NotifierProvider<ScheduledBackupNotifier, ScheduledBackupPreferences>(
  ScheduledBackupNotifier.new,
);
