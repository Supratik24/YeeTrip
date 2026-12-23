import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../data/providers.dart';
import '../../expenses/domain/expense_comment_model.dart';
import '../../expenses/domain/expense_model.dart';
import '../../trips/domain/trip_model.dart';
import '../../trips/services/trip_backup_service.dart';
import 'csv_exporter.dart';

/// Export, JSON backup, and JSON restore actions for Settings.
abstract final class SettingsBackupService {
  static Future<void> exportCsv(
    BuildContext context, {
    required TripWithDetails trip,
    required List<ExpenseWithSplits> expenses,
  }) async {
    try {
      await CsvExporter.exportAndShare(
        trip: trip,
        expenses: expenses,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to export CSV: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  static Future<void> backupJson(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    required List<ExpenseWithSplits> expenses,
  }) async {
    try {
      final itinerary =
          await ref.read(itineraryRepositoryProvider).getItinerary(trip.id);
      final photos =
          await ref.read(tripPhotoRepositoryProvider).getPhotos(trip.id);
      final places =
          await ref.read(tripPlaceRepositoryProvider).getPlaces(trip.id);
      final recurringExpenses =
          await ref.read(recurringExpenseRepositoryProvider).getRules(trip.id);
      final checklistItems =
          await ref.read(checklistRepositoryProvider).getItems(trip.id);
      final bookings =
          await ref.read(bookingRepositoryProvider).getBookings(trip.id);
      final commentRepo = ref.read(expenseCommentRepositoryProvider);
      final comments = <ExpenseCommentModel>[];
      for (final exp in expenses) {
        comments.addAll(await commentRepo.getCommentsForExpense(exp.id));
      }
      await TripBackupService.exportAndShareBackup(
        trip: trip,
        expenses: expenses,
        itinerary: itinerary,
        photos: photos,
        places: places,
        comments: comments,
        recurringExpenses: recurringExpenses,
        checklistItems: checklistItems,
        bookings: bookings,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to backup trip: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  static Future<void> showRestoreJsonDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final textController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore trip from backup'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  key: const Key('pick_backup_file_btn'),
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Choose .json backup file'),
                  onPressed: () async {
                    try {
                      final picked = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const ['json'],
                      );
                      if (picked.isEmpty) return;
                      final file = picked.first;
                      final jsonContent = await file.xFile.readAsString();
                      if (jsonContent.trim().isNotEmpty) {
                        textController.text = jsonContent;
                        if (ctx.mounted) {
                          Navigator.of(ctx).pop(true);
                        }
                      }
                    } catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('Could not read file: $e')),
                        );
                      }
                    }
                  },
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Or paste the contents of a .yeetrip.json backup below:',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('restore_trip_json_field'),
                controller: textController,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: '{\n  "version": 1,\n  "trip": { ... }\n}',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_restore_btn'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );

    final rawJson = textController.text;
    textController.dispose();

    if (confirmed == true && rawJson.trim().isNotEmpty) {
      try {
        final backupService = ref.read(tripBackupServiceProvider);
        final newTripId = await backupService.restoreTripFromJson(rawJson);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Trip restored successfully!'),
              behavior: SnackBarBehavior.floating,
            ),
          );
          unawaited(context.push('/trips/$newTripId'));
        }
      } catch (e) {
        if (context.mounted) {
          unawaited(
            showDialog<void>(
              context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Restore Failed'),
              content: Text('Could not restore trip: $e'),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('OK'),
                ),
              ],
            ),
          ),
        );
        }
      }
    }
  }
}
