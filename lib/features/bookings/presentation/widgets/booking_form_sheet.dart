import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../../../../core/money.dart';
import '../../../../core/services/local_image_store.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/trip_booking_model.dart';

/// Modal bottom sheet to create or edit a booking/PNR vault entry.
abstract final class BookingFormSheet {
  static Future<void> show(
    BuildContext context,
    WidgetRef ref, {
    required TripWithDetails trip,
    TripBookingModel? existing,
  }) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final pnrCtrl = TextEditingController(text: existing?.confirmationCode ?? '');
    final providerCtrl = TextEditingController(text: existing?.providerName ?? '');
    final locationCtrl = TextEditingController(text: existing?.location ?? '');
    final costCtrl = TextEditingController(
      text: (existing?.amountPaise ?? 0) > 0
          ? Money.paiseToDecimalString(existing!.amountPaise)
          : '',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');

    var bookingType = existing?.bookingType ?? BookingType.flight.key;
    var dayNumber = (existing?.dayNumber ?? 1).clamp(1, trip.days);
    var startAt = existing?.startAt;
    var endAt = existing?.endAt;
    var cancelDeadline = existing?.cancellationDeadline;
    var attachmentPath = existing?.attachmentPath;
    var clearAttachment = false;

    Future<DateTime?> pickDateTime(
      BuildContext ctx,
      DateTime? initial, {
      bool includeTime = true,
    }) async {
      final base = initial ?? trip.startDate ?? DateTime.now();
      final date = await showDatePicker(
        context: ctx,
        initialDate: base,
        firstDate: DateTime(2020),
        lastDate: DateTime(2035),
      );
      if (date == null || !ctx.mounted) return null;
      if (!includeTime) return date;
      final time = await showTimePicker(
        context: ctx,
        initialTime: TimeOfDay.fromDateTime(base),
      );
      if (time == null) {
        return DateTime(date.year, date.month, date.day);
      }
      return DateTime(date.year, date.month, date.day, time.hour, time.minute);
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom;
          final dtFmt = DateFormat('dd MMM, hh:mm a');
          final dFmt = DateFormat('dd MMM yyyy');
          final currSymbol = Money.symbolFor(trip.currency).trim();

          return Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    existing == null ? 'Add Booking / PNR' : 'Edit Booking',
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: BookingType.values
                        .map(
                          (type) => ChoiceChip(
                            avatar: Icon(type.icon, size: 16),
                            label: Text(type.label),
                            selected: bookingType == type.key,
                            onSelected: (_) =>
                                setModalState(() => bookingType = type.key),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('booking_title_field'),
                    controller: titleCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Title *',
                      hintText: 'e.g. IndiGo 6E-214 BLR → GOI',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('booking_pnr_field'),
                          controller: pnrCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'PNR / Ref Code',
                            hintText: 'e.g. X7K92P',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 112,
                        child: DropdownButtonFormField<int>(
                          initialValue: dayNumber,
                          decoration: const InputDecoration(labelText: 'Day'),
                          items: List.generate(
                            trip.days,
                            (i) => DropdownMenuItem(
                              value: i + 1,
                              child: Text('Day ${i + 1}'),
                            ),
                          ),
                          onChanged: (v) {
                            if (v != null) setModalState(() => dayNumber = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: providerCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Provider / Hotel',
                            hintText: 'IndiGo / Taj / IRCTC',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: costCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Cost ($currSymbol)',
                            hintText: '0',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: locationCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Terminal / Gate / Address',
                      hintText: 'T2 Gate 14 or Baga Beach Rd',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.schedule_outlined, size: 16),
                        label: Text(
                          startAt == null
                              ? 'Start time'
                              : 'Start: ${dtFmt.format(startAt!)}',
                        ),
                        onPressed: () async {
                          final picked = await pickDateTime(ctx, startAt);
                          if (picked != null) {
                            setModalState(() => startAt = picked);
                          }
                        },
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.event_available_outlined, size: 16),
                        label: Text(
                          endAt == null
                              ? 'End time'
                              : 'End: ${dtFmt.format(endAt!)}',
                        ),
                        onPressed: () async {
                          final picked = await pickDateTime(
                            ctx,
                            endAt ?? startAt,
                          );
                          if (picked != null) {
                            setModalState(() => endAt = picked);
                          }
                        },
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.event_busy_outlined, size: 16),
                        label: Text(
                          cancelDeadline == null
                              ? 'Free cancel by'
                              : 'Cancel by: ${dFmt.format(cancelDeadline!)}',
                        ),
                        onPressed: () async {
                          final picked = await pickDateTime(
                            ctx,
                            cancelDeadline,
                            includeTime: false,
                          );
                          if (picked != null) {
                            setModalState(() => cancelDeadline = picked);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes (Seat, Baggage, Check-in)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final file = await ImagePicker().pickImage(
                            source: ImageSource.gallery,
                            maxWidth: 2048,
                            maxHeight: 2048,
                            imageQuality: 88,
                          );
                          if (file == null) return;
                          final saved = await LocalImageStore.persistImage(
                            file.path,
                            folder: 'bookings',
                          );
                          setModalState(() {
                            attachmentPath = saved;
                            clearAttachment = false;
                          });
                        },
                        icon: const Icon(Icons.image_outlined, size: 18),
                        label: const Text('Attach Photo'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final res = await FilePicker.pickFiles(
                            type: FileType.custom,
                            allowedExtensions: const ['pdf', 'png', 'jpg', 'jpeg'],
                          );
                          if (res.isEmpty) return;
                          final path = res.first.path;
                          if (path == null) return;
                          final saved = await LocalImageStore.persistImage(
                            path,
                            folder: 'bookings',
                          );
                          setModalState(() {
                            attachmentPath = saved;
                            clearAttachment = false;
                          });
                        },
                        icon: const Icon(Icons.attach_file_rounded, size: 18),
                        label: const Text('Attach PDF'),
                      ),
                      if (attachmentPath != null)
                        InputChip(
                          avatar: const Icon(Icons.insert_drive_file_outlined, size: 16),
                          label: Text(
                            p.basename(attachmentPath!),
                            overflow: TextOverflow.ellipsis,
                          ),
                          onDeleted: () => setModalState(() {
                            attachmentPath = null;
                            clearAttachment = true;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('booking_save_btn'),
                    onPressed: () async {
                      final title = titleCtrl.text.trim();
                      if (title.isEmpty) return;
                      final amountPaise = costCtrl.text.trim().isNotEmpty
                          ? Money.decimalStringToPaise(costCtrl.text.trim())
                          : 0;
                      final repo = ref.read(bookingRepositoryProvider);
                      if (existing == null) {
                        await repo.addBooking(
                          tripId: trip.id,
                          title: title,
                          bookingType: bookingType,
                          confirmationCode: pnrCtrl.text,
                          providerName: providerCtrl.text,
                          location: locationCtrl.text,
                          startAt: startAt,
                          endAt: endAt,
                          cancellationDeadline: cancelDeadline,
                          amountPaise: amountPaise,
                          attachmentPath: attachmentPath,
                          notes: notesCtrl.text,
                          dayNumber: dayNumber,
                        );
                      } else {
                        await repo.updateBooking(
                          bookingId: existing.id,
                          title: title,
                          bookingType: bookingType,
                          confirmationCode: pnrCtrl.text,
                          providerName: providerCtrl.text,
                          location: locationCtrl.text,
                          startAt: startAt,
                          endAt: endAt,
                          cancellationDeadline: cancelDeadline,
                          amountPaise: amountPaise,
                          attachmentPath: attachmentPath,
                          clearAttachment: clearAttachment,
                          notes: notesCtrl.text,
                          dayNumber: dayNumber,
                        );
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                    child: Text(
                      existing == null ? 'Save Booking' : 'Save Changes',
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    titleCtrl.dispose();
    pnrCtrl.dispose();
    providerCtrl.dispose();
    locationCtrl.dispose();
    costCtrl.dispose();
    notesCtrl.dispose();
  }
}
