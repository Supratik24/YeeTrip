import 'package:flutter/material.dart';
import '../../../../core/widgets/motion.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/money.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/trip_booking_model.dart';
import '../widgets/booking_card.dart';
import '../widgets/booking_form_sheet.dart';

/// Reservations, tickets & PNR vault screen for a trip.
class TripBookingsScreen extends ConsumerStatefulWidget {
  final String tripId;
  final bool embedded;

  const TripBookingsScreen({
    super.key,
    required this.tripId,
    this.embedded = false,
  });

  @override
  ConsumerState<TripBookingsScreen> createState() => _TripBookingsScreenState();
}

class _TripBookingsScreenState extends ConsumerState<TripBookingsScreen> {
  String _filterType = 'all';

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    final bookingsAsync = ref.watch(tripBookingsProvider(widget.tripId));
    final cs = Theme.of(context).colorScheme;

    return tripAsync.when(
      loading: () => Scaffold(
        appBar: widget.embedded ? null : AppBar(title: const Text('Bookings')),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: widget.embedded ? null : AppBar(title: const Text('Bookings')),
        body: Center(child: Text('Error loading trip: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return Scaffold(
            appBar: widget.embedded ? null : AppBar(title: const Text('Bookings')),
            body: const Center(child: Text('Trip not found')),
          );
        }

        return Scaffold(
          appBar: widget.embedded
              ? null
              : AppBar(
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Bookings & PNRs'),
                      Text(
                        trip.name,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('add_booking_fab'),
            onPressed: () => BookingFormSheet.show(context, ref, trip: trip),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add Booking'),
          ),
          body: bookingsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) =>
                Center(child: Text('Error loading bookings: $err')),
            data: (bookings) {
              final filtered = _filterType == 'all'
                  ? bookings
                  : bookings
                      .where((b) => b.bookingType == _filterType)
                      .toList();

              return ResponsiveCenter(
                maxWidth: 760,
                child: Column(
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: Text('All (${bookings.length})'),
                            selected: _filterType == 'all',
                            onSelected: (_) =>
                                setState(() => _filterType = 'all'),
                          ),
                          const SizedBox(width: 8),
                          ...BookingType.values.map(
                            (t) => Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                avatar: Icon(t.icon, size: 16),
                                label: Text(t.label),
                                selected: _filterType == t.key,
                                onSelected: (_) =>
                                    setState(() => _filterType = t.key),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? _EmptyBookingsView(
                              isFiltered: bookings.isNotEmpty,
                              onResetFilter: () =>
                                  setState(() => _filterType = 'all'),
                              onAdd: () => BookingFormSheet.show(
                                context,
                                ref,
                                trip: trip,
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: staggered((ctx, idx) {
                                final b = filtered[idx];
                                return BookingCard(
                                  trip: trip,
                                  booking: b,
                                  onEdit: () => BookingFormSheet.show(
                                    context,
                                    ref,
                                    trip: trip,
                                    existing: b,
                                  ),
                                  onDelete: () => ref
                                      .read(bookingRepositoryProvider)
                                      .deleteBooking(b.id),
                                  onLogAsExpense: () =>
                                      _logAsExpense(context, trip, b),
                                  onAddToItinerary: () =>
                                      _addToItinerary(context, trip, b),
                                );
                              }),
                            ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _logAsExpense(
    BuildContext context,
    TripWithDetails trip,
    TripBookingModel booking,
  ) {
    final notesParts = <String>[
      if (booking.confirmationCode != null) 'PNR: ${booking.confirmationCode}',
      if (booking.providerName != null) booking.providerName!,
      if (booking.notes != null) booking.notes!,
    ];
    final uri = Uri(
      path: '/trips/${trip.id}/expenses/new',
      queryParameters: {
        'desc': booking.title,
        'cat': booking.resolvedType.defaultExpenseCategory,
        if (booking.amountPaise > 0)
          'amt': Money.paiseToDecimalString(booking.amountPaise),
        if (notesParts.isNotEmpty) 'notes': notesParts.join(' • '),
      },
    );
    context.push(uri.toString());
  }

  Future<void> _addToItinerary(
    BuildContext context,
    TripWithDetails trip,
    TripBookingModel booking,
  ) async {
    final startMin = booking.startAt != null
        ? booking.startAt!.hour * 60 + booking.startAt!.minute
        : null;
    final notesParts = <String>[
      if (booking.confirmationCode != null) 'PNR: ${booking.confirmationCode}',
      if (booking.notes != null) booking.notes!,
    ];
    await ref.read(itineraryRepositoryProvider).addItem(
          tripId: trip.id,
          dayNumber: booking.dayNumber.clamp(1, trip.days),
          title: booking.title,
          location: booking.location ?? booking.providerName,
          startTimeMinutes: startMin,
          category: booking.resolvedType.defaultExpenseCategory,
          estimatedCostPaise: booking.amountPaise,
          notes: notesParts.isNotEmpty ? notesParts.join(' • ') : null,
        );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Added "${booking.title}" to Day ${booking.dayNumber}'),
        action: SnackBarAction(
          label: 'View',
          onPressed: () => context.push('/trips/${trip.id}/itinerary'),
        ),
      ),
    );
  }
}

class _EmptyBookingsView extends StatelessWidget {
  final bool isFiltered;
  final VoidCallback onResetFilter;
  final VoidCallback onAdd;

  const _EmptyBookingsView({
    required this.isFiltered,
    required this.onResetFilter,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.confirmation_number_outlined, size: 52),
            const SizedBox(height: 12),
            Text(
              isFiltered
                  ? 'No bookings match this filter'
                  : 'Keep every PNR & ticket in one vault',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              isFiltered
                  ? 'Switch filters to view your saved bookings.'
                  : 'Store flights, IRCTC PNRs, hotels, cabs, cancellation deadlines, and PDF/photo tickets offline.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            if (isFiltered)
              OutlinedButton(
                onPressed: onResetFilter,
                child: const Text('Show All Bookings'),
              )
            else
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add First Booking'),
              ),
          ],
        ),
      ),
    );
  }
}
