import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../../core/money.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/trip_booking_model.dart';

/// Card displaying a reservation, copyable PNR, attachment viewer, and shortcuts.
class BookingCard extends StatelessWidget {
  final TripWithDetails trip;
  final TripBookingModel booking;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onLogAsExpense;
  final VoidCallback onAddToItinerary;

  const BookingCard({
    super.key,
    required this.trip,
    required this.booking,
    required this.onEdit,
    required this.onDelete,
    required this.onLogAsExpense,
    required this.onAddToItinerary,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final type = booking.resolvedType;
    final dtFmt = DateFormat('EEE, dd MMM • hh:mm a');
    final dFmt = DateFormat('dd MMM');
    final hasDeadlineSoon = booking.cancellationDeadline != null &&
        booking.cancellationDeadline!
                .difference(DateTime.now())
                .inHours
                .abs() <=
            72;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: cs.primaryContainer,
                  child: Icon(type.icon, size: 18, color: cs.onPrimaryContainer),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        booking.title,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        [
                          type.label,
                          'Day ${booking.dayNumber}',
                          if (booking.providerName != null)
                            booking.providerName!,
                        ].join(' • '),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
                if (booking.amountPaise > 0)
                  Text(
                    Money.formatAmount(
                      booking.amountPaise,
                      currencyCode: trip.currency,
                    ),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'edit') onEdit();
                    if (value == 'delete') onDelete();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit booking')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
            if (booking.confirmationCode != null) ...[
              const SizedBox(height: 10),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  await Clipboard.setData(
                    ClipboardData(text: booking.confirmationCode!),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text('Copied code: ${booking.confirmationCode}'),
                      ),
                    );
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: cs.secondaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.confirmation_number_outlined,
                        size: 16,
                        color: cs.onSecondaryContainer,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'PNR / Ref: ${booking.confirmationCode}',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: cs.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.copy_rounded,
                        size: 14,
                        color: cs.onSecondaryContainer,
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (booking.startAt != null || booking.location != null) ...[
              const SizedBox(height: 8),
              if (booking.startAt != null)
                Text(
                  booking.endAt != null
                      ? '${dtFmt.format(booking.startAt!)} → ${dtFmt.format(booking.endAt!)}'
                      : dtFmt.format(booking.startAt!),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (booking.location != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    children: [
                      Icon(
                        Icons.place_outlined,
                        size: 14,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          booking.location!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            if (booking.cancellationDeadline != null) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: hasDeadlineSoon
                      ? cs.errorContainer
                      : cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Free cancel by ${dFmt.format(booking.cancellationDeadline!)}',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: hasDeadlineSoon
                            ? cs.onErrorContainer
                            : cs.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ],
            if (booking.notes != null) ...[
              const SizedBox(height: 6),
              Text(
                booking.notes!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (booking.attachmentPath != null)
                  ActionChip(
                    avatar: const Icon(Icons.attachment_rounded, size: 16),
                    label: Text(p.basename(booking.attachmentPath!)),
                    onPressed: () => _openAttachment(
                      context,
                      booking.attachmentPath!,
                    ),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.receipt_long_outlined, size: 16),
                  label: const Text('Log as Expense'),
                  onPressed: onLogAsExpense,
                ),
                ActionChip(
                  avatar: const Icon(Icons.event_note_outlined, size: 16),
                  label: const Text('Add to Itinerary'),
                  onPressed: onAddToItinerary,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openAttachment(BuildContext context, String filePath) async {
    final ext = p.extension(filePath).toLowerCase();
    final isImage = const ['.png', '.jpg', '.jpeg', '.webp'].contains(ext);
    final file = File(filePath);
    if (!await file.exists()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Attachment file not found on this device'),
          ),
        );
      }
      return;
    }

    if (isImage && context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppBar(
                title: Text(p.basename(filePath)),
                automaticallyImplyLeading: false,
                actions: [
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              InteractiveViewer(
                child: Image.file(file, fit: BoxFit.contain),
              ),
            ],
          ),
        ),
      );
      return;
    }

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(filePath)],
        text: 'Ticket for ${booking.title}',
      ),
    );
  }
}
