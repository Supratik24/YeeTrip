import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/app_logger.dart';
import '../../../../core/widgets/traveler_avatar.dart';
import '../../../../data/providers.dart';
import '../../domain/trip_model.dart';

/// Quick group call / WhatsApp directory, India SOS numbers, and editable stay/cab notes.
class EmergencyContactsSheet extends ConsumerStatefulWidget {
  final TripWithDetails trip;

  const EmergencyContactsSheet({
    super.key,
    required this.trip,
  });

  static Future<void> show(
    BuildContext context, {
    required TripWithDetails trip,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => EmergencyContactsSheet(trip: trip),
    );
  }

  @override
  ConsumerState<EmergencyContactsSheet> createState() =>
      _EmergencyContactsSheetState();
}

class _EmergencyContactsSheetState
    extends ConsumerState<EmergencyContactsSheet> {
  late final TextEditingController _notesController;
  bool _savingNotes = false;

  @override
  void initState() {
    super.initState();
    _notesController =
        TextEditingController(text: widget.trip.emergencyNotes ?? '');
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _launchPhone(String number) async {
    final cleaned = number.replaceAll(RegExp(r'[^\d+]'), '');
    if (cleaned.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: cleaned);
    await _tryLaunch(uri, 'Could not place call to $number');
  }

  Future<void> _launchWhatsApp(String number) async {
    var digits = number.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10) {
      digits = '91$digits';
    }
    if (digits.isEmpty) return;
    final uri = Uri.parse('https://wa.me/$digits');
    await _tryLaunch(uri, 'Could not open WhatsApp for $number');
  }

  Future<void> _tryLaunch(Uri uri, String errorMessage) async {
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(behavior: SnackBarBehavior.floating, content: Text(errorMessage)),
        );
      }
    } catch (e, st) {
      AppLogger.logError('Failed launching $uri', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(behavior: SnackBarBehavior.floating, content: Text(errorMessage)),
        );
      }
    }
  }

  Future<void> _editTravelerPhone(Traveler traveler) async {
    final ctrl = TextEditingController(text: traveler.phone ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Phone for ${traveler.name}'),
        content: TextField(
          key: const Key('traveler_phone_dialog_field'),
          controller: ctrl,
          keyboardType: TextInputType.phone,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Phone / WhatsApp number',
            hintText: '+91 98765 43210',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final nextPhone = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true) return;
    await ref.read(tripRepositoryProvider).updateTraveler(
          travelerId: traveler.id,
          name: traveler.name,
          upiVpa: traveler.upiVpa,
          phone: nextPhone.isNotEmpty ? nextPhone : null,
        );
  }

  Future<void> _saveNotes(TripWithDetails liveTrip) async {
    setState(() => _savingNotes = true);
    try {
      final text = _notesController.text.trim();
      await ref.read(tripRepositoryProvider).updateTripDetails(
            tripId: liveTrip.id,
            name: liveTrip.name,
            totalBudgetPaise: liveTrip.totalBudgetPaise,
            days: liveTrip.days,
            emergencyNotes: text,
            clearEmergencyNotes: text.isEmpty,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Saved trip emergency & stay info'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _savingNotes = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final liveTrip =
        ref.watch(tripDetailsProvider(widget.trip.id)).value ?? widget.trip;
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Group Contacts & Emergency Card',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            Text(
              'Emergency Helplines (India)',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final item in const [
                  ('112 SOS', '112'),
                  ('100 Police', '100'),
                  ('108 Ambulance', '108'),
                  ('1363 Tourist', '1363'),
                ])
                  ActionChip(
                    key: Key('sos_call_${item.$2}'),
                    avatar: Icon(Icons.phone_in_talk, size: 16, color: cs.error),
                    label: Text(item.$1),
                    onPressed: () => _launchPhone(item.$2),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Group Members',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            ...liveTrip.travelers.map((t) {
              final hasPhone = t.phone != null && t.phone!.trim().isNotEmpty;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: TravelerAvatar(name: t.name, radius: 18, fontSize: 12),
                title: Text(
                  t.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  hasPhone ? t.phone! : 'No phone number added',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    if (hasPhone) ...[
                      IconButton(
                        tooltip: 'Call ${t.name}',
                        icon: const Icon(Icons.call_outlined, size: 20),
                        onPressed: () => _launchPhone(t.phone!),
                      ),
                      IconButton(
                        tooltip: 'WhatsApp ${t.name}',
                        icon: const Icon(Icons.chat_outlined, size: 20),
                        onPressed: () => _launchWhatsApp(t.phone!),
                      ),
                    ],
                    IconButton(
                      tooltip: hasPhone ? 'Edit number' : 'Add phone number',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _editTravelerPhone(t),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 14),
            Text(
              'Hotel Address, Cab Driver & Backup Contacts',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('emergency_notes_field'),
              controller: _notesController,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText:
                    'Hotel front desk number, driver contact, insurance/policy ID, pickup address...',
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              key: const Key('save_emergency_notes_btn'),
              onPressed: _savingNotes ? null : () => _saveNotes(liveTrip),
              icon: _savingNotes
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined, size: 18),
              label: const Text('Save Emergency Info'),
            ),
          ],
        ),
      ),
    );
  }
}
