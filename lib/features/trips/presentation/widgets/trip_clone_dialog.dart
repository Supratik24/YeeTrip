import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../data/providers.dart';
import '../../domain/trip_model.dart';
import '../../services/trip_clone_service.dart';

/// Dialog for duplicating a trip blueprint into a fresh active trip.
abstract final class TripCloneDialog {
  static Future<void> show(
    BuildContext context,
    WidgetRef ref,
    TripWithDetails source,
  ) async {
    final nameCtrl = TextEditingController(text: '${source.name} (Copy)');
    var includeTravelers = true;
    var includeItinerary = true;
    var includePlaces = true;
    var includeChecklist = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Duplicate trip as template'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('clone_trip_name_field'),
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'New trip name',
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Included items (expenses stay clean at 0):',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: includeTravelers,
                  title: const Text('Travelers & UPI contacts'),
                  onChanged: (v) =>
                      setDialogState(() => includeTravelers = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: includeItinerary,
                  title: Text(
                    'Day-by-day itinerary (${source.itineraryTotalCount})',
                  ),
                  onChanged: (v) =>
                      setDialogState(() => includeItinerary = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: includePlaces,
                  title: Text('Saved places (${source.placeCount})'),
                  onChanged: (v) =>
                      setDialogState(() => includePlaces = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: includeChecklist,
                  title: Text(
                    'Packing & prep items (${source.checklistTotalCount}, unchecked)',
                  ),
                  onChanged: (v) =>
                      setDialogState(() => includeChecklist = v ?? true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm_clone_trip_btn'),
              onPressed: () async {
                final newName = nameCtrl.text.trim();
                final newTripId = await TripCloneService.cloneTripAsTemplate(
                  db: ref.read(databaseProvider),
                  source: source,
                  newName: newName,
                  includeTravelers: includeTravelers,
                  includeItinerary: includeItinerary,
                  includePlaces: includePlaces,
                  includeChecklist: includeChecklist,
                );
                if (ctx.mounted) Navigator.of(ctx).pop();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      behavior: SnackBarBehavior.floating,
                      content: Text(
                        'Created "${newName.isEmpty ? '${source.name} (Copy)' : newName}"',
                      ),
                      action: SnackBarAction(
                        label: 'Open',
                        onPressed: () => context.go('/trips/$newTripId'),
                      ),
                    ),
                  );
                }
              },
              child: const Text('Duplicate'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
  }
}
