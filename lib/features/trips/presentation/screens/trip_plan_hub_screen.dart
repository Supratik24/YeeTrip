import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../data/providers.dart';
import '../../../bookings/presentation/screens/trip_bookings_screen.dart';
import '../../../checklists/presentation/screens/trip_checklist_screen.dart';
import '../../../itinerary/presentation/screens/itinerary_screen.dart';
import '../../../places/presentation/screens/trip_places_screen.dart';
import '../widgets/emergency_contacts_sheet.dart';

/// Unified planning hub with tabs for Itinerary, Bookings & PNRs, Packing, and Map.
class TripPlanHubScreen extends ConsumerWidget {
  final String tripId;
  final int initialTabIndex;

  const TripPlanHubScreen({
    super.key,
    required this.tripId,
    this.initialTabIndex = 0,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tripAsync = ref.watch(tripDetailsProvider(tripId));
    final trip = tripAsync.value;
    final tripName = trip?.name ?? 'Trip Plan';

    return DefaultTabController(
      length: 4,
      initialIndex: initialTabIndex.clamp(0, 3),
      child: Scaffold(
        appBar: AppBar(
          actions: [
            if (trip != null)
              IconButton(
                key: const Key('plan_hub_contacts_sos_btn'),
                tooltip: 'Group Contacts & Emergency Card',
                icon: const Icon(Icons.contact_phone_outlined),
                onPressed: () =>
                    EmergencyContactsSheet.show(context, trip: trip),
              ),
          ],
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Trip Plan Hub'),
              Text(
                tripName,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(
                key: Key('plan_tab_itinerary'),
                icon: Icon(Icons.event_note_outlined),
                text: 'Itinerary',
              ),
              Tab(
                key: Key('plan_tab_bookings'),
                icon: Icon(Icons.confirmation_number_outlined),
                text: 'Bookings',
              ),
              Tab(
                key: Key('plan_tab_packing'),
                icon: Icon(Icons.checklist_rounded),
                text: 'Packing',
              ),
              Tab(
                key: Key('plan_tab_places'),
                icon: Icon(Icons.map_outlined),
                text: 'Map & Places',
              ),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            ItineraryScreen(tripId: tripId, embedded: true),
            TripBookingsScreen(tripId: tripId, embedded: true),
            TripChecklistScreen(tripId: tripId, embedded: true),
            TripPlacesScreen(tripId: tripId, embedded: true),
          ],
        ),
      ),
    );
  }
}
