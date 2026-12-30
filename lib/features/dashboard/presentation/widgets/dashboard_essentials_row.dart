import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/widgets/motion.dart';
import '../../../trips/domain/trip_model.dart';
import '../../../trips/presentation/widgets/emergency_contacts_sheet.dart';

/// Quick access row on Dashboard linking Bookings & PNRs, Packing List, and Plan Hub.
class DashboardEssentialsRow extends StatelessWidget {
  final TripWithDetails trip;

  const DashboardEssentialsRow({
    super.key,
    required this.trip,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final checklistSubtitle = trip.checklistTotalCount == 0
        ? 'Starter lists & gear'
        : '${trip.checklistDoneCount}/${trip.checklistTotalCount} packed';
    final bookingsSubtitle = trip.bookingCount == 0
        ? 'Flights, PNRs & stays'
        : '${trip.bookingCount} saved';

    final hasEmergencyNotes = trip.emergencyNotes != null &&
        trip.emergencyNotes!.trim().isNotEmpty;
    final phoneCount = trip.travelers
        .where((t) => t.phone != null && t.phone!.trim().isNotEmpty)
        .length;

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: PressScale(
                child: Card(
                  key: const Key('dashboard_bookings_card'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => context.push('/trips/${trip.id}/bookings'),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 15,
                            backgroundColor: cs.secondaryContainer,
                            child: Icon(
                              Icons.confirmation_number_outlined,
                              size: 16,
                              color: cs.onSecondaryContainer,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Bookings',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  bookingsSubtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PressScale(
                child: Card(
                  key: const Key('dashboard_checklist_card'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => context.push('/trips/${trip.id}/checklists'),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 15,
                            backgroundColor: cs.tertiaryContainer,
                            child: Icon(
                              Icons.checklist_rounded,
                              size: 16,
                              color: cs.onTertiaryContainer,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Packing',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  checklistSubtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        PressScale(
          child: Card(
            key: const Key('dashboard_contacts_sos_card'),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => EmergencyContactsSheet.show(context, trip: trip),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 15,
                      backgroundColor: cs.errorContainer.withValues(alpha: 0.7),
                      child: Icon(
                        Icons.contact_phone_outlined,
                        size: 16,
                        color: cs.onErrorContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Group Contacts & Emergency Card',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            phoneCount > 0 || hasEmergencyNotes
                                ? '$phoneCount member phone(s) • SOS 112 & stay notes'
                                : 'Call/WhatsApp members, SOS 112 & cab/stay notes',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
