import 'dart:io';

import '../../../../core/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/labs_provider.dart';
import '../../../../core/notifications/notification_providers.dart';
import '../../../../core/notifications/notifications_sheet.dart';
import '../../../../core/services/home_widget_service.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../expenses/domain/expense_model.dart';
import '../../../sync/presentation/widgets/cloud_sync_sheet.dart';
import '../../../trips/domain/trip_model.dart';
import '../../../trips/presentation/widgets/trip_cover_picker.dart';
import '../widgets/category_pie_chart.dart';
import '../widgets/cooked_meter.dart';
import '../widgets/daily_spending_chart.dart';
import '../widgets/dashboard_essentials_row.dart';
import '../widgets/metric_cards.dart';
import '../widgets/planned_vs_actual_bars.dart';
import '../widgets/spending_streak_card.dart';
import '../widgets/spending_velocity_card.dart';
import '../widgets/trip_share_card_sheet.dart';

/// Dashboard screen showing spending overview, cooked meter, and planned vs actual.
class DashboardScreen extends ConsumerWidget {
  final TripWithDetails trip;

  const DashboardScreen({
    super.key,
    required this.trip,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expensesAsync = ref.watch(tripExpensesProvider(trip.id));
    final tripNotifications = ref.watch(tripNotificationsProvider(trip));
    final labsEnabled = ref.watch(labsEnabledProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(trip.name),
        actions: [
          IconButton(
            key: const Key('dashboard_plan_hub_btn'),
            icon: const Icon(Icons.explore_outlined),
            tooltip: 'Trip Plan Hub (Itinerary, Bookings, Packing, Map)',
            onPressed: () => context.push('/trips/${trip.id}/plan'),
          ),
          IconButton(
            key: const Key('dashboard_itinerary_btn'),
            icon: const Icon(Icons.event_note_outlined),
            tooltip: 'Day-by-Day Itinerary',
            onPressed: () => context.push('/trips/${trip.id}/itinerary'),
          ),
          IconButton(
            key: const Key('dashboard_notifications_btn'),
            tooltip: 'Trip Reminders',
            icon: Badge.count(
              count: tripNotifications.length,
              isLabelVisible: tripNotifications.isNotEmpty,
              child: const Icon(Icons.notifications_outlined),
            ),
            onPressed: () => NotificationsSheet.show(
              context,
              notifications: tripNotifications,
              activeTripId: trip.id,
            ),
          ),
          IconButton(
            key: const Key('dashboard_cloud_sync_btn'),
            icon: const Icon(Icons.cloud_sync_outlined),
            tooltip: 'Cloud Sync & Share',
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              builder: (_) => CloudSyncSheet(trip: trip),
            ),
          ),
        ],
      ),
      body: expensesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error loading expenses: $err')),
        data: (expenses) {
          final totalSpent = expenses
              .where((e) => e.confirmed && e.source != 'settlement')
              .fold<int>(
                0,
                (sum, e) => sum + e.amountPaise,
              );

          final effectiveTrip = trip.copyWith(totalSpentPaise: totalSpent);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            ref
                .read(homeWidgetClientProvider)
                .updateWidget(HomeWidgetSnapshot.fromTrip(effectiveTrip));
          });
          final hasCover = effectiveTrip.coverPhotoPath != null &&
              effectiveTrip.coverPhotoPath!.isNotEmpty &&
              File(effectiveTrip.coverPhotoPath!).existsSync();
          final dateSpan =
              formatTripDateSpan(effectiveTrip.startDate, effectiveTrip.endDate);
          final hasDest = effectiveTrip.destination != null &&
              effectiveTrip.destination!.trim().isNotEmpty;

          return ResponsiveCenter(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: staggerChildren([
                if (hasCover || hasDest || dateSpan != null || effectiveTrip.isCompleted) ...[
                  _DashboardTripHeader(
                    trip: effectiveTrip,
                    hasCover: hasCover,
                    dateSpan: dateSpan,
                  ),
                  const SizedBox(height: 12),
                ],
                // 1. Metric Cards
                DashboardMetricCards(trip: effectiveTrip),
                const SizedBox(height: 16),

                // 1b. Day-by-Day Itinerary Planner Card
                _DashboardItineraryCard(trip: effectiveTrip),
                const SizedBox(height: 10),

                // 1b-2. Bookings & Packing Quick Essentials Row
                DashboardEssentialsRow(trip: effectiveTrip),
                const SizedBox(height: 12),

                // 1c. Photo Gallery & Share Summary Card quick row
                _DashboardGalleryShareRow(
                  trip: effectiveTrip,
                  expenses: expenses,
                  showGallery: labsEnabled,
                ),
                const SizedBox(height: 12),

                // 1d. Offline Places & Map Pins card
                _DashboardPlacesCard(trip: effectiveTrip),
                const SizedBox(height: 16),

                // 2. Cooked Meter
                CookedMeterWidget(
                  totalSpentPaise: totalSpent,
                  totalBudgetPaise: effectiveTrip.totalBudgetPaise,
                  currencyCode: effectiveTrip.currency,
                ),
                const SizedBox(height: 16),

                if (labsEnabled) ...[
                  // 2b. Spending Streak & Gamification (Labs)
                  SpendingStreakCard(
                    trip: effectiveTrip,
                    expenses: expenses,
                  ),
                  const SizedBox(height: 16),

                  // 3. Spending Velocity & Forecast (Labs)
                  SpendingVelocityCard(
                    trip: effectiveTrip,
                    expenses: expenses,
                  ),
                  const SizedBox(height: 16),
                ],

                // 3b. Daily Spending Chart
                DailySpendingChart(
                  trip: effectiveTrip,
                  expenses: expenses,
                ),
                const SizedBox(height: 16),

                // 4. Planned vs Actual Bars (Turns error color when over plan)
                PlannedVsActualBars(
                  trip: effectiveTrip,
                  expenses: expenses,
                ),
                const SizedBox(height: 16),

                // 5. Pie Chart of Planned Category Split
                CategoryPieChart(trip: effectiveTrip),
              ]),
            ),
          );
        },
      ),
    );
  }
}

class _DashboardPlacesCard extends StatelessWidget {
  final TripWithDetails trip;

  const _DashboardPlacesCard({required this.trip});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = trip.placeCount;

    return Card(
      key: const Key('dashboard_places_card'),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/trips/${trip.id}/places'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: theme.colorScheme.tertiaryContainer,
                child: Icon(
                  Icons.location_on_outlined,
                  color: theme.colorScheme.onTertiaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Places We Visited & Pins',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      count == 0
                          ? 'Save trip spots by name & get instant Maps routes'
                          : '$count trip stop${count == 1 ? "" : "s"} • Tap to open',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardItineraryCard extends StatelessWidget {
  final TripWithDetails trip;

  const _DashboardItineraryCard({required this.trip});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = trip.itineraryTotalCount;
    final done = trip.itineraryCompletedCount;
    final subtitle = total == 0
        ? 'Plan Day 1–${trip.days} spots, stays & reservations'
        : (trip.nextItineraryTitle != null
            ? '$done of $total done • Next: ${trip.nextItineraryTitle}'
            : 'All $total planned activities completed!');

    return Card(
      key: const Key('dashboard_itinerary_card'),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/trips/${trip.id}/itinerary'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: theme.colorScheme.primaryContainer,
                child: Icon(
                  Icons.event_note_rounded,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Day-by-Day Itinerary',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: () => context.push('/trips/${trip.id}/itinerary'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Plan'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashboardGalleryShareRow extends StatelessWidget {
  final TripWithDetails trip;
  final List<ExpenseWithSplits> expenses;
  final bool showGallery;

  const _DashboardGalleryShareRow({
    required this.trip,
    required this.expenses,
    required this.showGallery,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final receiptPhotosCount = expenses
        .where(
          (e) => e.receiptImagePath != null && e.receiptImagePath!.isNotEmpty,
        )
        .length;
    final totalPhotos = trip.photoCount + receiptPhotosCount;

    return Row(
      children: [
        if (showGallery) ...[
          Expanded(
            child: Card(
              key: const Key('dashboard_gallery_card'),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => context.push('/trips/${trip.id}/gallery'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: theme.colorScheme.secondaryContainer,
                        child: Icon(
                          Icons.photo_library_outlined,
                          size: 18,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Photo Gallery',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              totalPhotos == 0
                                  ? 'Add memories'
                                  : '$totalPhotos photo${totalPhotos == 1 ? "" : "s"}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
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
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Card(
            key: const Key('dashboard_share_card_btn'),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => TripShareCardSheet.show(
                context,
                trip: trip,
                expenses: expenses,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Icon(
                        Icons.ios_share_rounded,
                        size: 18,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Share Card',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'WhatsApp / Chat',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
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
      ],
    );
  }
}

class _DashboardTripHeader extends StatelessWidget {
  final TripWithDetails trip;
  final bool hasCover;
  final String? dateSpan;

  const _DashboardTripHeader({
    required this.trip,
    required this.hasCover,
    this.dateSpan,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasDest =
        trip.destination != null && trip.destination!.trim().isNotEmpty;

    final chips = Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        if (hasDest)
          Chip(
            avatar: Icon(
              Icons.location_on,
              size: 16,
              color: hasCover ? Colors.white : theme.colorScheme.primary,
            ),
            label: Text(trip.destination!.trim()),
            backgroundColor: hasCover
                ? Colors.black.withValues(alpha: 0.55)
                : theme.colorScheme.primaryContainer.withValues(alpha: 0.6),
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: hasCover
                  ? Colors.white
                  : theme.colorScheme.onPrimaryContainer,
            ),
            side: BorderSide.none,
            visualDensity: VisualDensity.compact,
          ),
        if (dateSpan != null)
          Chip(
            avatar: Icon(
              Icons.date_range,
              size: 15,
              color: hasCover ? Colors.white : theme.colorScheme.primary,
            ),
            label: Text(dateSpan!),
            backgroundColor: hasCover
                ? Colors.black.withValues(alpha: 0.55)
                : theme.colorScheme.surfaceContainerHighest,
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: hasCover ? Colors.white : theme.colorScheme.onSurface,
            ),
            side: BorderSide.none,
            visualDensity: VisualDensity.compact,
          ),
        if (trip.isCompleted)
          Chip(
            avatar: Icon(
              Icons.check_circle,
              size: 15,
              color: hasCover ? Colors.white : const Color(0xFF059669),
            ),
            label: const Text('Completed'),
            backgroundColor: hasCover
                ? const Color(0xFF059669).withValues(alpha: 0.85)
                : const Color(0xFF10B981).withValues(alpha: 0.15),
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: hasCover ? Colors.white : const Color(0xFF059669),
            ),
            side: BorderSide.none,
            visualDensity: VisualDensity.compact,
          ),
      ],
    );

    if (!hasCover) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: chips,
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: SizedBox(
        height: 136,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              File(trip.coverPhotoPath!),
              fit: BoxFit.cover,
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.1),
                    Colors.black.withValues(alpha: 0.55),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: chips,
            ),
          ],
        ),
      ),
    );
  }
}
